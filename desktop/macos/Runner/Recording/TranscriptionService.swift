import AppKit

@MainActor
final class TranscriptionService {
  private var root: URL?
  private var directory: URL?
  private var job: Task<CoreTranscriber.Transcript?, Error>?
  private var cleanupJob: Task<Void, Error>?
  private var generation = 0

  func configure(root: URL) throws {
    guard self.root == nil else { throw RecordingError.invalidSession }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // Предыдущий процесс не может владеть этим хранилищем: Desktop удерживает lock.
    for entry in try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil)
    {
      if entry.lastPathComponent.hasPrefix("job-") { try FileManager.default.removeItem(at: entry) }
    }
    self.root = root
  }

  func prepare(audio: URL) async throws {
    guard directory == nil, job == nil, cleanupJob == nil, let root else {
      throw RecordingError.audio("Другая расшифровка ещё не завершена.")
    }
    let work = root.appendingPathComponent("job-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    directory = work
    let current = generation
    let task = Task<CoreTranscriber.Transcript?, Error>.detached(priority: .utility) {
      try TranscriptionAudio.prepare(
        source: audio, destination: work.appendingPathComponent("input.wav"))
      return nil
    }
    job = task
    defer { if current == generation { job = nil } }
    _ = try await task.value
  }

  func transcribe() async throws -> CoreTranscriber.Transcript {
    guard job == nil, cleanupJob == nil, let work = directory,
      let models = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    else { throw RecordingError.invalidSession }
    let executable = Bundle.main.bundleURL.appendingPathComponent(
      "Contents/Helpers/VelesCore.app/Contents/MacOS/veles-core")
    guard FileManager.default.isExecutableFile(atPath: executable.path) else {
      throw RecordingError.audio("Встроенный Core не найден. Запустите полную сборку Veles.")
    }
    let cache = models.appendingPathComponent("Veles/models", isDirectory: true)
    let current = generation
    let task = Task<CoreTranscriber.Transcript?, Error>.detached(priority: .utility) {
      try await CoreTranscriber.transcribe(
        audio: work.appendingPathComponent("input.wav"), directory: work, executable: executable,
        models: cache)
    }
    job = task
    defer { if current == generation { job = nil } }
    guard let result = try await task.value else { throw RecordingError.invalidSession }
    return result
  }

  func cleanup() async throws {
    if let cleanupJob {
      try await cleanupJob.value
      return
    }
    generation += 1
    let pending = job
    let work = directory
    let cleaning = Task.detached(priority: .utility) {
      pending?.cancel()
      _ = await pending?.result
      if let work { try FileManager.default.removeItem(at: work) }
    }
    cleanupJob = cleaning
    defer { cleanupJob = nil }
    try await cleaning.value
    job = nil
    directory = nil
  }
  func progress() throws -> CoreTranscriber.Node? {
    guard let directory else { return nil }
    return try CoreTranscriber.progress(directory: directory)
  }

  func reveal(path: String) throws {
    let url = URL(fileURLWithPath: path)
    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
      throw RecordingError.audio("Файл расшифровки не найден.")
    }
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }
}
