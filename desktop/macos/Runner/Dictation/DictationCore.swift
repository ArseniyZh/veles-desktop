import Darwin
import Foundation

struct DictationEventReader {
  private var pending = Data()
  private var received = 0
  private static let maximumLineBytes = 64 * 1024
  private static let maximumTotalBytes = 4 * 1024 * 1024

  mutating func append(_ data: Data) throws -> [DictationEvent] {
    received += data.count
    guard received <= Self.maximumTotalBytes else { throw DictationFailure.overloaded }
    pending.append(data)
    var events: [DictationEvent] = []
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    while let end = pending.firstIndex(of: 10) {
      let line = pending[..<end]
      guard !line.isEmpty, line.count <= Self.maximumLineBytes else {
        throw DictationFailure.invalidResponse
      }
      let event = try decoder.decode(DictationEvent.self, from: line)
      events.append(event)
      if event.kind == .ended { received = 0 }
      pending.removeSubrange(...end)
    }
    guard pending.count <= Self.maximumLineBytes else { throw DictationFailure.invalidResponse }
    return events
  }

  func finish() throws {
    guard pending.isEmpty else { throw DictationFailure.invalidResponse }
  }
}

/// Worker принадлежит функции голосового ввода, а не отдельной диктовке.
/// Между сессиями модель остаётся в памяти; микрофон при этом выключен.
@MainActor
final class DictationCore {
  private let paths: CorePaths?
  private let queue = DispatchQueue(label: "Veles.dictation.pipe", qos: .userInitiated)
  private var worker: Task<Void, Never>?
  private var input: FileHandle?
  private var events: AsyncThrowingStream<DictationEvent, Error>.Continuation?
  private var ready = false
  private var failure: Error?
  private var running = false
  private static let maximumChunkBytes = 8000
  private static let startupTimeout: TimeInterval = 300

  init(paths: CorePaths? = nil) { self.paths = paths }

  func prepare() {
    guard worker == nil, failure == nil else { return }
    worker = Task { [self] in
      do { try await serve(paths: try paths ?? CorePaths()) } catch {
        if !(error is CancellationError) {
          NSLog("Worker диктовки: %@ (%ld)", (error as NSError).domain, (error as NSError).code)
        }
        failure = error
        events?.finish(throwing: error)
      }
      ready = false
      worker = nil
    }
  }

  func run(
    audio: AsyncThrowingStream<Data, Error>,
    receive: @escaping @Sendable (DictationEvent) async throws -> Void
  ) async throws {
    guard !running else { throw DictationFailure.dictationBusy }
    running = true
    defer { running = false }
    if worker == nil { failure = nil }
    prepare()
    do {
      while !ready {
        try Task.checkCancellation()
        if let failure { throw failure }
        try await Task.sleep(nanoseconds: 20_000_000)
      }
      let stream = AsyncThrowingStream<DictationEvent, Error>.makeStream(
        bufferingPolicy: .bufferingOldest(128))
      events = stream.continuation
      defer { events = nil }
      try await write(header: .max)
      let owner = worker
      try await withTaskCancellationHandler {
        try await withThrowingTaskGroup(of: Void.self) { group in
          group.addTask { [self] in
            do { try await send(audio) } catch {
              owner?.cancel()
              throw error
            }
          }
          group.addTask {
            do {
              var ended = false
              for try await event in stream.stream {
                try Task.checkCancellation()
                try await receive(event)
                if event.kind == .ended { ended = true }
              }
              try Task.checkCancellation()
              guard ended else { throw DictationFailure.invalidResponse }
            } catch {
              owner?.cancel()
              throw error
            }
          }
          defer { group.cancelAll() }
          while try await group.next() != nil {}
        }
      } onCancel: {
        // Модель может перестать читать stdin. Завершение worker освобождает
        // заблокированную запись до ожидания дочерних задач сессии.
        owner?.cancel()
      }
    } catch {
      await close()
      try Task.checkCancellation()
      throw error
    }
  }

  private func send(_ audio: AsyncThrowingStream<Data, Error>) async throws {
    for try await data in audio {
      var offset = data.startIndex
      while offset < data.endIndex {
        try Task.checkCancellation()
        let count = min(Self.maximumChunkBytes, data.distance(from: offset, to: data.endIndex))
        guard count % 2 == 0 else { throw DictationFailure.invalidResponse }
        var frame = header(UInt32(count))
        let end = data.index(offset, offsetBy: count)
        frame.append(data[offset..<end])
        try await write(frame)
        offset = end
      }
    }
    try await write(header: 0)
  }

  private func header(_ value: UInt32) -> Data {
    var bigEndian = value.bigEndian
    return withUnsafeBytes(of: &bigEndian) { Data($0) }
  }
  private func write(header value: UInt32) async throws { try await write(header(value)) }
  private func write(_ data: Data) async throws {
    try Task.checkCancellation()
    guard let input else { throw DictationFailure.engine }
    try await withCheckedThrowingContinuation { (completed: CheckedContinuation<Void, Error>) in
      queue.async {
        do {
          try input.write(contentsOf: data)
          completed.resume()
        } catch { completed.resume(throwing: error) }
      }
    }
  }

  func close() async {
    let pending = worker
    pending?.cancel()
    await pending?.value
    failure = nil
  }

  private func serve(paths: CorePaths) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "dictation-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: directory) } catch {
        NSLog("Не удалось удалить временный каталог диктовки: %@", error.localizedDescription)
      }
    }
    let config = directory.appendingPathComponent("core.json")
    let errors = directory.appendingPathComponent("errors.log")
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    try encoder.encode(CoreConfiguration.dictation).write(to: config, options: .atomic)
    try Data().write(to: errors)
    let stderr = try FileHandle(forWritingTo: errors)
    let stdin = Pipe()
    let stdout = Pipe()
    input = stdin.fileHandleForWriting
    defer {
      input = nil
      for handle in [
        stderr, stdin.fileHandleForReading, stdin.fileHandleForWriting,
        stdout.fileHandleForReading, stdout.fileHandleForWriting,
      ] {
        do { try handle.close() } catch {
          NSLog("Ошибка закрытия файла диктовки: %@", error.localizedDescription)
        }
      }
    }
    let fd = stdout.fileHandleForReading.fileDescriptor
    let flags = fcntl(fd, F_GETFL)
    // Отказ/отмена worker возвращает EPIPE, не завершает всё приложение SIGPIPE.
    guard fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) >= 0,
      flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) >= 0
    else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    let process = Process()
    process.executableURL = paths.executable
    process.arguments = [
      "stream-transcribe", "--persistent", "--config", config.path, "--language", "ru",
    ]
    process.currentDirectoryURL = directory
    process.standardInput = stdin
    process.standardOutput = stdout
    process.standardError = stderr
    var environment = ProcessInfo.processInfo.environment
    environment["VELES_MODELS_DIR"] = paths.models.path
    process.environment = environment
    let deadline = ProcessInfo.processInfo.systemUptime + Self.startupTimeout
    var decoder = DictationEventReader()
    var parentsClosed = false
    try await CoreProcess.run(process, timeout: .infinity) { [self] in
      if !parentsClosed {
        try stdin.fileHandleForReading.close()
        try stdout.fileHandleForWriting.close()
        parentsClosed = true
      }
      guard ready || ProcessInfo.processInfo.systemUptime < deadline else {
        throw DictationFailure.timeout
      }
      guard let size = try FileManager.default.attributesOfItem(atPath: errors.path)[.size] as? Int,
        size <= CoreProcess.maximumErrorBytes
      else { throw DictationFailure.invalidResponse }
      var bytes = [UInt8](repeating: 0, count: 16 * 1024)
      while true {
        let count = Darwin.read(fd, &bytes, bytes.count)
        if count == 0 { break }
        if count < 0 {
          if errno == EINTR { continue }
          if errno == EAGAIN || errno == EWOULDBLOCK { break }
          throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        for event in try decoder.append(Data(bytes.prefix(count))) {
          if event.kind == .ready {
            guard !ready, events == nil else { throw DictationFailure.invalidResponse }
            ready = true
          } else {
            guard let events else { throw DictationFailure.invalidResponse }
            if case .dropped = events.yield(event) { throw DictationFailure.overloaded }
            if event.kind == .ended { events.finish() }
          }
        }
      }
    }
    try decoder.finish()
    throw DictationFailure.engine
  }
}
