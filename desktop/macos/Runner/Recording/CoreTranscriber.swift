import Foundation

enum CoreTranscriber {
  static let maximumResultBytes = 16 * 1024 * 1024
  static let maximumErrorBytes = 64 * 1024
  static let maximumProgressBytes = 4096
  static let timeout: TimeInterval = 3960
  private static let terminationGrace: TimeInterval = 10
  private static let pollNanoseconds: UInt64 = 100_000_000

  private struct Configuration: Encodable {
    let schemaVersion = 1
    let api = API()
    let logging = Logging()
    let stt = Speech()
    struct API: Encodable {
      let host = "127.0.0.1"
      let port = 8765
      // CLI не запускает HTTP, но общий контракт Core требует валидный токен.
      let authToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
      let shutdownTimeoutSeconds = 5
    }
    struct Logging: Encodable { let level = "WARNING" }
    struct Speech: Encodable {
      let provider = "gigaam"
      let startupTimeoutSeconds = 300
      let recording = Recording()
      struct Recording: Encodable { let chunkSeconds = 10 }
    }
  }
  enum Timing: String, Codable, Sendable { case model, chunk }
  enum Node: String, Decodable, Sendable {
    case inspectAudio = "inspect_audio", diarizeSpeakers = "diarize_speakers"
    case prepareUtterances = "prepare_utterances", transcribeUtterances = "transcribe_utterances"
  }
  private struct Progress: Decodable { let node: Node }
  static func progress(directory: URL) throws -> Node? {
    let url = directory.appendingPathComponent("progress.json")
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let size = attributes[.size] as? NSNumber, size.intValue <= maximumProgressBytes else {
      throw RecordingError.audio("Недопустимый размер события Core.")
    }
    let data = try Data(contentsOf: url)
    guard data.count <= maximumProgressBytes else { throw RecordingError.audio("Недопустимый размер события Core.") }
    return try JSONDecoder().decode(Progress.self, from: data).node
  }
  struct Attribution: Codable, Sendable {
    enum Kind: String, Codable, Sendable { case speaker, overlap }
    let kind: Kind
    let speakerId: Int?
    var valid: Bool {
      switch kind {
      case .speaker: return speakerId.map { $0 > 0 } ?? false
      case .overlap: return speakerId == nil
      }
    }
    var channelValue: [String: Any] {
      var value: [String: Any] = ["kind": kind.rawValue]
      if let speakerId { value["speaker_id"] = speakerId }
      return value
    }
  }
  struct Segment: Codable, Sendable {
    let startSeconds: Double
    let endSeconds: Double
    let text: String
    let timing: Timing
    let attribution: Attribution
    // Словарь существует только на границе FlutterMethodChannel.
    var channelValue: [String: Any] {
      [
        "start_seconds": startSeconds, "end_seconds": endSeconds,
        "text": text, "timing": timing.rawValue, "attribution": attribution.channelValue,
      ]
    }
  }
  struct Transcript: Decodable, Sendable {
    let text: String
    let segments: [Segment]

    func validate() throws {
      var previousStart = 0.0
      for segment in segments {
        guard segment.startSeconds.isFinite, segment.endSeconds.isFinite,
          segment.startSeconds >= previousStart, segment.endSeconds >= segment.startSeconds,
          segment.attribution.valid,
          segment.attribution.kind == .overlap || !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw RecordingError.audio("Core вернул некорректные интервалы расшифровки.") }
        previousStart = segment.startSeconds
      }
      let hasText = segments.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == !hasText else {
        throw RecordingError.audio("Core вернул текст без соответствующих сегментов.")
      }
    }
  }

  static func transcribe(audio: URL, directory: URL, executable: URL, models: URL) async throws
    -> Transcript
  {
    try Task.checkCancellation()
    let config = directory.appendingPathComponent("core.json")
    let output = directory.appendingPathComponent("result.json")
    let errors = directory.appendingPathComponent("core-error.log")
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    try encoder.encode(Configuration()).write(to: config, options: .atomic)
    try Data().write(to: output)
    try Data().write(to: errors)
    let stdout = try FileHandle(forWritingTo: output)
    defer { stdout.closeFile() }
    let stderr = try FileHandle(forWritingTo: errors)
    defer { stderr.closeFile() }
    let process = Process()
    process.executableURL = executable
    process.arguments = [
      "transcribe", audio.path, "--config", config.path, "--output-format", "json",
      "--progress-path", directory.appendingPathComponent("progress.json").path,
    ]
    process.currentDirectoryURL = directory
    process.standardInput = FileHandle.nullDevice
    // Файлы вместо pipe исключают взаимную блокировку при большом результате.
    process.standardOutput = stdout
    process.standardError = stderr
    var environment = ProcessInfo.processInfo.environment
    environment["VELES_MODELS_DIR"] = models.path
    process.environment = environment
    try process.run()
    do {
      let deadline = ProcessInfo.processInfo.systemUptime + timeout
      while process.isRunning {
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.systemUptime < deadline else {
          throw RecordingError.audio("Истекло время ожидания расшифровки. Повторите попытку.")
        }
        _ = try checkOutputSize(output: output, errors: errors)
        try await Task.sleep(nanoseconds: pollNanoseconds)
      }
      try Task.checkCancellation()
    } catch {
      // Очистка имеет собственный lifecycle: отменённая задача всё равно ждёт Core.
      let cleanup = Task.detached {
        if process.isRunning { process.terminate() }
        let deadline = ProcessInfo.processInfo.systemUptime + terminationGrace
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
          try await Task.sleep(nanoseconds: pollNanoseconds)
        }
        if process.isRunning && kill(process.processIdentifier, SIGKILL) != 0 && errno != ESRCH {
          throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        while process.isRunning { try await Task.sleep(nanoseconds: pollNanoseconds) }
      }
      try await cleanup.value
      throw error
    }
    let size = try checkOutputSize(output: output, errors: errors)
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      // stderr может содержать пути и фрагменты пользовательских данных.
      NSLog(
        "Core STT завершился с кодом %d (причина %ld)", process.terminationStatus,
        process.terminationReason.rawValue)
      throw RecordingError.audio(
        "Не удалось получить расшифровку. Проверьте доступ к модели и повторите попытку.")
    }
    guard size > 0, size <= maximumResultBytes else {
      throw RecordingError.audio("Core вернул недопустимый размер расшифровки.")
    }
    do {
      let decoder = JSONDecoder()
      decoder.keyDecodingStrategy = .convertFromSnakeCase
      let transcript = try decoder.decode(Transcript.self, from: Data(contentsOf: output))
      try transcript.validate()
      return transcript
    } catch let error as DecodingError {
      throw NSError(
        domain: "Veles.CoreTranscription", code: 1,
        userInfo: [
          NSLocalizedDescriptionKey: "Core вернул некорректный результат расшифровки.",
          NSUnderlyingErrorKey: error,
        ])
    }
  }

  private static func checkOutputSize(output: URL, errors: URL) throws -> Int {
    // URL.resourceValues кеширует размер; при записи другим процессом нужен свежий stat.
    guard
      let outputSize = try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int,
      let errorSize = try FileManager.default.attributesOfItem(atPath: errors.path)[.size] as? Int
    else { throw RecordingError.audio("Не удалось определить размер ответа Core.") }
    guard outputSize <= maximumResultBytes, errorSize <= maximumErrorBytes else {
      throw RecordingError.audio("Превышен допустимый размер ответа или диагностики Core.")
    }
    return outputSize
  }
}
