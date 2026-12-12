import Foundation

struct CorePaths {
  let executable: URL
  let models: URL

  init(executable: URL, models: URL) {
    self.executable = executable
    self.models = models
  }

  init() throws {
    executable = Bundle.main.bundleURL.appendingPathComponent(
      "Contents/Helpers/VelesCore.app/Contents/MacOS/veles-core")
    guard FileManager.default.isExecutableFile(atPath: executable.path),
      let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    else { throw RecordingError.audio("Встроенный Core не найден. Запустите полную сборку Veles.") }
    models = cache.appendingPathComponent("Veles/models", isDirectory: true)
  }
}

enum CoreProcess {
  enum Failure: LocalizedError {
    case timeout
    var errorDescription: String? { "Истекло время ожидания. Повторите попытку." }
  }
  static let maximumErrorBytes = 64 * 1024
  private static let terminationGrace: TimeInterval = 10
  private static let pollNanoseconds: UInt64 = 100_000_000

  static func run(_ process: Process, timeout: TimeInterval, check: () async throws -> Void) async throws
  {
    try Task.checkCancellation()
    try process.run()
    do {
      let deadline = ProcessInfo.processInfo.systemUptime + timeout
      while process.isRunning {
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.systemUptime < deadline else {
          throw Failure.timeout
        }
        try await check()
        try await Task.sleep(nanoseconds: pollNanoseconds)
      }
      try Task.checkCancellation()
      try await check()
    } catch {
      // Отменённая задача ждёт закрытия только принадлежащего ей процесса.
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
  }
}
