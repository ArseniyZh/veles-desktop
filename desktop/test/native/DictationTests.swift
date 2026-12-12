import AVFoundation

@MainActor private final class EventCollector {
  var transcript = DictationTranscript()
  var additions: [String] = []
  func receive(_ event: DictationEvent) throws {
    if let addition = try transcript.receive(event) { additions.append(addition) }
  }
}

@main struct DictationTests {
  static func require(_ value: Bool, _ message: String) throws {
    if !value { throw RecordingError.audio(message) }
  }
  static func rejected(_ operation: () throws -> Void) throws {
    do { try operation() } catch { return }
    throw RecordingError.audio("Некорректное событие принято.")
  }

  static func event(_ kind: String, id: Int = 0, revision: Int = 1, text: String = "") throws
    -> DictationEvent
  {
    let data = try JSONSerialization.data(withJSONObject: [
      "kind": kind, "session_id": "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
      "utterance_id": id, "revision": revision, "segment": ["text": text], "status": "completed",
    ])
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(DictationEvent.self, from: data)
  }

  static func transcriptTests() throws {
    var transcript = DictationTranscript()
    try rejected { _ = try transcript.receive(event("final", text: "Рано")) }
    _ = try transcript.receive(event("started"))
    _ = try transcript.receive(event("partial", text: "Предварительно"))
    try require(
      transcript.preview == "Предварительно" && transcript.text.isEmpty, "Гипотеза напечатана.")
    let first = try event("final", revision: 2, text: "Привет!\nКак дела?")
    try require(
      try transcript.receive(first) == "Привет! Как дела?", "Перевод строки попал в ввод.")
    try require(try transcript.receive(first) == nil, "Повтор финального события дублирует текст.")
    try rejected { _ = try transcript.receive(event("final", id: 2, text: "Пропуск")) }
    try require(
      try transcript.receive(event("final", id: 1, text: "Хорошо.")) == " Хорошо.",
      "Потерян пробел.")
    _ = try transcript.receive(event("ended"))
    try require(
      transcript.ended && transcript.text == "Привет! Как дела? Хорошо.", "Потерян текст сессии.")
    try rejected { _ = try transcript.receive(event("final", id: 2, text: "Поздно")) }
  }

  static func readerTests() throws {
    let line = Data(
      "{\"kind\":\"started\",\"session_id\":\"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa\"}\n".utf8)
    var reader = DictationEventReader()
    try require(try reader.append(line.prefix(13)).isEmpty, "Незавершённое событие прочитано.")
    try require(try reader.append(line.dropFirst(13)).count == 1, "Потерян разрезанный JSON.")
    try reader.finish()
    _ = try reader.append(Data("{".utf8))
    try rejected { try reader.finish() }
    var excessive = DictationEventReader()
    try rejected { _ = try excessive.append(Data(repeating: 65, count: 65_537)) }
  }

  static func pcmTests() throws {
    for rate in [16_000.0, 44_100, 48_000] {
      let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false)!
      let converter = try DictationPCM(source: format)
      var converted = Data()
      var position = 0
      while position < Int(rate) {
        let count = min(733, Int(rate) - position)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for channel in 0..<2 {
          for index in 0..<count {
            buffer.floatChannelData![channel][index] = Float(
              sin(Double(position + index) * 2 * .pi * 440 / rate) * 0.4)
          }
        }
        converted.append(try converter.append(buffer))
        position += count
      }
      converted.append(try converter.finish())
      try require(
        abs(converted.count / 2 - 16_000) <= 1, "Неверная длина непрерывного PCM при \(rate).")
      let energy = converted.withUnsafeBytes { bytes in
        let samples = bytes.bindMemory(to: Int16.self)
        return samples.reduce(0.0) { $0 + pow(Double($1) / 32768, 2) } / Double(samples.count)
      }
      try require(energy > 0.05, "Ресемплер потерял звук.")
    }
  }

  // Отдельный процесс того же тестового бинарника проверяет реальный pipe,
  // framing и повторные сессии, не требуя модели или системного микрофона.
  static func fakeWorker() throws {
    let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["VELES_MODELS_DIR"]!)
    let mode = try String(contentsOf: root.appendingPathComponent("mode"), encoding: .utf8)
    let boot = root.appendingPathComponent("boots")
    let old =
      FileManager.default.fileExists(atPath: boot.path)
      ? try String(contentsOf: boot, encoding: .utf8) : ""
    try (old + "boot\n").write(to: boot, atomically: true, encoding: .utf8)
    if mode == "sleep" {
      Thread.sleep(forTimeInterval: 60)
      return
    }
    if mode == "malformed" {
      try FileHandle.standardOutput.write(contentsOf: Data("invalid\n".utf8))
      Thread.sleep(forTimeInterval: 60)
      return
    }
    Thread.sleep(forTimeInterval: 0.3)
    try FileHandle.standardOutput.write(contentsOf: Data("{\"kind\":\"ready\"}\n".utf8))
    func read(_ count: Int) throws -> Data? {
      var result = Data()
      while result.count < count {
        guard let part = try FileHandle.standardInput.read(upToCount: count - result.count),
          !part.isEmpty
        else { return nil }
        result.append(part)
      }
      return result
    }
    func write(_ value: [String: Any]) throws {
      var data = try JSONSerialization.data(withJSONObject: value)
      data.append(10)
      try FileHandle.standardOutput.write(contentsOf: data)
    }
    while let header = try read(4) {
      try require(header == Data(repeating: 255, count: 4), "Нет границы новой сессии.")
      let id = UUID().uuidString
      try write(["kind": "started", "session_id": id])
      if mode == "blocked" {
        Thread.sleep(forTimeInterval: 60)
        return
      }
      var audioBytes = 0
      while let header = try read(4) {
        let count = header.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        if count == 0 { break }
        try require(count <= 8000, "Пакет превысил ограничение Core.")
        guard let audio = try read(Int(count)) else { throw DictationFailure.invalidResponse }
        audioBytes += audio.count
      }
      try write([
        "kind": "final", "session_id": id, "utterance_id": 0, "revision": 1,
        "segment": ["text": "Получено \(audioBytes) байт."],
      ])
      try write(["kind": "ended", "session_id": id, "status": "completed"])
    }
  }

  @MainActor static func processTests(root: URL) async throws {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0])
    let paths = CorePaths(executable: executable, models: root)
    let mode = root.appendingPathComponent("mode")
    try "normal".write(to: mode, atomically: true, encoding: .utf8)
    let core = DictationCore(paths: paths)
    core.prepare()
    var sessions: [UUID] = []
    for _ in 0..<2 {
      let input = AsyncThrowingStream<Data, Error> { continuation in
        var sliced = Data(repeating: 0, count: 24_002)
        sliced.removeFirst(8000)
        continuation.yield(sliced)
        continuation.finish()
      }
      let collector = EventCollector()
      try await core.run(audio: input) { event in try await collector.receive(event) }
      try require(
        collector.transcript.ended && collector.additions == ["Получено 16002 байт."],
        "Холодный запуск/завершение потеряли звук или последнюю фразу.")
      sessions.append(collector.transcript.session!)
    }
    try require(sessions[0] != sessions[1], "Сессии разделены некорректно.")
    try require(
      try String(contentsOf: root.appendingPathComponent("boots"), encoding: .utf8) == "boot\n",
      "Повторная диктовка заново запустила модель.")
    await core.close()

    try "sleep".write(to: mode, atomically: true, encoding: .utf8)
    let stalled = DictationCore(paths: paths)
    let pending = AsyncThrowingStream<Data, Error>.makeStream()
    let job = Task { try await stalled.run(audio: pending.stream) { _ in } }
    try await Task.sleep(nanoseconds: 200_000_000)
    let duplicate = Task { () -> Bool in
      do {
        try await stalled.run(audio: pending.stream) { _ in }
        return false
      } catch DictationFailure.dictationBusy { return true } catch { return false }
    }
    try await Task.sleep(nanoseconds: 100_000_000)
    duplicate.cancel()
    let rejectedDuplicate = await duplicate.value
    job.cancel()
    do {
      try await job.value
      throw RecordingError.audio("Отмена Core завершилась успехом.")
    } catch is CancellationError {}
    await stalled.close()
    try require(rejectedDuplicate, "Холодная подготовка допустила вторую сессию Core.")

    try "blocked".write(to: mode, atomically: true, encoding: .utf8)
    let blocked = DictationCore(paths: paths)
    let full = AsyncThrowingStream<Data, Error> { continuation in
      continuation.yield(Data(repeating: 0, count: 4 * 1024 * 1024))
      continuation.finish()
    }
    let blockedJob = Task { try await blocked.run(audio: full) { _ in } }
    try await Task.sleep(nanoseconds: 600_000_000)
    let cancelledAt = ProcessInfo.processInfo.systemUptime
    blockedJob.cancel()
    do {
      try await blockedJob.value
      throw RecordingError.audio("Зависший pipe завершился успехом.")
    } catch is CancellationError {}
    try require(
      ProcessInfo.processInfo.systemUptime - cancelledAt < 3,
      "Отмена не освободила заблокированный stdin.")
    await blocked.close()

    try "malformed".write(to: mode, atomically: true, encoding: .utf8)
    let invalid = DictationCore(paths: paths)
    let malformed = AsyncThrowingStream<Data, Error>.makeStream()
    do {
      try await invalid.run(audio: malformed.stream) { _ in }
      throw RecordingError.audio("Некорректный Core завершился успехом.")
    } catch is DecodingError {}
    await invalid.close()
  }

  /// Требует подписанного test bundle и ранее выданного доступа к микрофону.
  @MainActor static func microphoneTests() async throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      throw DictationFailure.microphonePermission
    }
    let engine = AVAudioEngine()
    let microphone = DictationMicrophone(engine: engine)
    let reader = Task { () throws -> Int in
      var bytes = 0
      for try await data in microphone.audio { bytes += data.count }
      return bytes
    }
    do {
      try microphone.start()
      try await Task.sleep(nanoseconds: 1_500_000_000)
      NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
      try await Task.sleep(nanoseconds: 1_500_000_000)
      NotificationCenter.default.post(
        name: .AVAudioEngineConfigurationChange, object: AVAudioEngine())
      try await Task.sleep(nanoseconds: 1_500_000_000)
      let delivering = microphone.isDelivering && !microphone.isRecovering
      await microphone.stop()
      let bytes = try await reader.value
      try require(delivering && bytes > 64_000, "Перестройка остановила захват микрофона.")
    } catch {
      await microphone.stop()
      reader.cancel()
      _ = await reader.result
      throw error
    }
    NSLog("Микрофон продолжает передавать PCM после перестройки I/O; чужой engine игнорируется.")
    let buffered = DictationMicrophone()
    do {
      try buffered.start()
      let deadline = ProcessInfo.processInfo.systemUptime + 40
      while buffered.failure == nil && ProcessInfo.processInfo.systemUptime < deadline {
        try await Task.sleep(nanoseconds: 100_000_000)
      }
      let overloaded: Bool
      if case .overloaded? = buffered.failure { overloaded = true } else { overloaded = false }
      await buffered.stop()
      try require(
        overloaded && buffered.level == 0,
        "Переполнение скрыто до загрузки модели или оставляет старый уровень.")
    } catch {
      await buffered.stop()
      throw error
    }
    NSLog("Переполнение холодного аудиобуфера видно без ожидания модели.")
  }

  @MainActor static func main() async throws {
    if CommandLine.arguments.contains("--persistent") {
      try fakeWorker()
      return
    }
    if CommandLine.arguments.contains("--microphone") {
      try await microphoneTests()
      return
    }
    try transcriptTests()
    try readerTests()
    try pcmTests()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "dictation-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: root) } catch {
        NSLog("Ошибка очистки теста: %@", error.localizedDescription)
      }
    }
    try await processTests(root: root)
    NSLog(
      "Проверки диктовки пройдены: события, повторы, PCM, холодный запуск, повторные сессии, отмена и некорректный Core."
    )
  }
}
