import Foundation

struct ModelDownload: Decodable, Sendable {
  let id: String
  let bytes: Int
  let sourceUrl: URL
  static func validSource(_ url: URL) -> Bool {
    url.scheme == "https" && ["huggingface.co", "github.com"].contains(url.host ?? "")
      && url.user == nil && url.password == nil && url.port == nil
  }
  var channelValue: [String: Any] {
    ["id": id, "bytes": bytes, "sourceUrl": sourceUrl.absoluteString]
  }
}

enum ModelPreparationFailure: String, Error, Decodable {
  private static let maximumCauseDepth = 8
  case network, timeout
  case diskFull = "disk_full"
  case permissionDenied = "permission_denied"
  case serverUnavailable = "server_unavailable"
  case accessDenied = "access_denied"
  case notFound = "not_found"
  case rateLimited = "rate_limited"
  case integrity, cancelled, unknown
  case invalidResponse = "invalid_response"
  case installation

  static func exitFailure(_ status: Int32) -> Self {
    switch status {
    case 20: return .network
    case 21: return .timeout
    case 22: return .diskFull
    case 23: return .permissionDenied
    case 24: return .serverUnavailable
    case 25: return .accessDenied
    case 26: return .notFound
    case 27: return .rateLimited
    case 28: return .integrity
    case 130: return .cancelled
    default: return .unknown
    }
  }
  static func classify(_ error: Error) -> Self {
    var cause: Error = error
    for _ in 0..<maximumCauseDepth {
      if let failure = cause as? Self { return failure }
      if cause is DecodingError { return .invalidResponse }
      if cause is CoreProcess.Failure { return .timeout }
      let failure = cause as NSError
      if failure.domain == NSPOSIXErrorDomain {
        switch failure.code {
        case Int(ENOSPC), Int(EDQUOT): return .diskFull
        case Int(EACCES), Int(EPERM): return .permissionDenied
        case Int(ETIMEDOUT): return .timeout
        default: break
        }
      }
      if failure.domain == NSCocoaErrorDomain {
        switch failure.code {
        case NSFileWriteOutOfSpaceError: return .diskFull
        case NSFileReadNoPermissionError, NSFileWriteNoPermissionError: return .permissionDenied
        default: break
        }
      }
      guard let underlying = failure.userInfo[NSUnderlyingErrorKey] as? Error else {
        return .unknown
      }
      cause = underlying
    }
    return .unknown
  }
}

struct ModelPreparation: Decodable, Sendable {
  static let maximumResponseBytes = 4096
  private static let maximumModels = 16
  enum Phase: String, Decodable, Sendable { case checking, required, downloading, verifying, ready }
  let phase: Phase
  let completedBytes: Int
  let totalBytes: Int
  let model: String?
  let models: [ModelDownload]

  func validate() throws {
    guard totalBytes > 0, totalBytes <= Int.max / Self.maximumModels, completedBytes >= 0,
      completedBytes <= totalBytes,
      phase != .ready || completedBytes == totalBytes, !models.isEmpty,
      models.count <= Self.maximumModels,
      models.allSatisfy({
        !$0.id.isEmpty && $0.bytes > 0 && $0.bytes <= totalBytes
          && ModelDownload.validSource($0.sourceUrl)
      }),
      Set(models.map(\.id)).count == models.count,
      models.reduce(0, { $0 + $1.bytes }) == totalBytes
    else { throw ModelPreparationFailure.invalidResponse }
  }
  var channelValue: [String: Any] {
    var result: [String: Any] = [
      "phase": phase.rawValue, "completedBytes": completedBytes, "totalBytes": totalBytes,
      "models": models.map(\.channelValue),
    ]
    if let model { result["model"] = model }
    return result
  }
  static func read(_ url: URL) throws -> ModelPreparation {
    guard let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int,
      size > 0, size <= maximumResponseBytes
    else { throw ModelPreparationFailure.invalidResponse }
    let data = try Data(contentsOf: url)
    guard data.count <= maximumResponseBytes else {
      throw ModelPreparationFailure.invalidResponse
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let state = try decoder.decode(Self.self, from: data)
    try state.validate()
    return state
  }
}

@MainActor
final class ModelPreparationService {
  private static let preparationTimeout: TimeInterval = 7200
  enum Action: String {
    case check = "check-models"
    case prepare = "prepare-models"
  }
  private var job: Task<ModelPreparation, Error>?
  private var directory: URL?
  private(set) var ready = false

  func run(_ action: Action) async throws -> ModelPreparation {
    let paths: CorePaths
    do { paths = try CorePaths() } catch {
      NSLog("Не удалось определить пути Core и моделей: %@", error.localizedDescription)
      throw ModelPreparationFailure.installation
    }
    return try await run(action, executable: paths.executable, models: paths.models)
  }

  func run(_ action: Action, executable: URL, models: URL) async throws -> ModelPreparation {
    guard job == nil else { throw RecordingError.audio("Подготовка моделей уже выполняется.") }
    ready = false
    let work = FileManager.default.temporaryDirectory.appendingPathComponent(
      "model-preparation-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    directory = work
    let task = Task<ModelPreparation, Error>.detached(priority: .utility) {
      try await Self.execute(action, executable: executable, models: models, work: work)
    }
    job = task
    defer {
      job = nil
      directory = nil
    }
    let state = try await task.value
    ready = state.phase == .ready
    return state
  }

  func progress() throws -> ModelPreparation? {
    guard let directory else { return nil }
    let path = directory.appendingPathComponent("progress.json")
    guard FileManager.default.fileExists(atPath: path.path) else { return nil }
    do { return try ModelPreparation.read(path) } catch {
      // Завершившаяся задача может удалить файл между проверкой и чтением.
      let failure = error as NSError
      if (failure.domain == NSCocoaErrorDomain
        && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(failure.code))
        || (failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOENT))
      {
        return nil
      }
      throw error
    }
  }

  func cancel() async {
    guard let job else { return }
    job.cancel()
    // Ошибка остаётся у run; здесь ждём остановки Core и очистки временных файлов.
    _ = await job.result
  }

  nonisolated private static func execute(
    _ action: Action, executable: URL, models: URL, work: URL
  ) async throws -> ModelPreparation {
    // cancel ждёт очистку; её сбой не должен подменять результат подготовки моделей.
    defer {
      do { try FileManager.default.removeItem(at: work) } catch {
        NSLog(
          "Не удалось удалить временные файлы подготовки моделей: %@", error.localizedDescription)
      }
    }
    try Task.checkCancellation()
    let output = work.appendingPathComponent("result.json")
    let errors = work.appendingPathComponent("errors.log")
    try Data().write(to: output)
    try Data().write(to: errors)
    let stdout = try FileHandle(forWritingTo: output)
    defer { stdout.closeFile() }
    let stderr = try FileHandle(forWritingTo: errors)
    defer { stderr.closeFile() }
    let process = Process()
    process.executableURL = executable
    process.arguments = [
      action.rawValue, "--progress-path", work.appendingPathComponent("progress.json").path,
    ]
    if action == .prepare { process.arguments?.append(contentsOf: ["--output-format", "json"]) }
    process.currentDirectoryURL = work
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = stdout
    process.standardError = stderr
    var environment = ProcessInfo.processInfo.environment
    environment["VELES_MODELS_DIR"] = models.path
    process.environment = environment
    // Загрузка имеет собственный срок, независимо от короткой подготовки STT.
    try await CoreProcess.run(process, timeout: preparationTimeout) {
      for (file, limit) in [
        (output, ModelPreparation.maximumResponseBytes),
        (errors, CoreProcess.maximumErrorBytes),
      ] {
        guard let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int,
          size <= limit
        else { throw ModelPreparationFailure.invalidResponse }
      }
    }
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      NSLog("Core: подготовка моделей завершилась с кодом %d", process.terminationStatus)
      // Диагностика не должна заменять исходную причину отказа при ошибке чтения.
      do {
        let diagnostic = String(decoding: try Data(contentsOf: errors), as: UTF8.self)
        if !diagnostic.isEmpty { NSLog("Подготовка моделей Core: %@", diagnostic) }
      } catch { NSLog("Не удалось прочитать диагностику Core: %@", error.localizedDescription) }
      struct FailureResponse: Decodable { let error: ModelPreparationFailure }
      var failure = ModelPreparationFailure.exitFailure(process.terminationStatus)
      do {
        let data = try Data(contentsOf: output)
        if !data.isEmpty {
          failure = try JSONDecoder().decode(FailureResponse.self, from: data).error
        }
      } catch { NSLog("Некорректный ответ отказа Core: %@", error.localizedDescription) }
      throw failure
    }
    let state = try ModelPreparation.read(output)
    guard state.phase == .ready || (action == .check && state.phase == .required) else {
      throw ModelPreparationFailure.invalidResponse
    }
    return state
  }
}
