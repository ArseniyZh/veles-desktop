import AppKit
import UniformTypeIdentifiers

@MainActor
final class AudioImportService {
  private var root: URL?
  private var panel: NSOpenPanel?
  private var job: Task<RecordingManifest, Error>?
  private var prepared: RecordingManifest?
  private var generation = 0
  private var choosing = false
  var isBusy: Bool { choosing || job != nil || prepared != nil }

  func configure(root: URL) throws {
    guard self.root == nil else { throw RecordingError.invalidSession }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isDirectory == true, values.isSymbolicLink != true else {
      throw AudioImportFailure.permission
    }
    for entry in try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil)
    where UUID(uuidString: entry.lastPathComponent) != nil {
      try FileManager.default.removeItem(at: entry)
    }
    self.root = root
  }

  func choose(window: NSWindow, extensions: Set<String>) async throws -> RecordingManifest? {
    guard !choosing, job == nil, prepared == nil, root != nil else {
      throw RecordingError.invalidSession
    }
    choosing = true
    let current = generation
    defer {
      choosing = false
      panel = nil
    }
    let dialog = NSOpenPanel()
    dialog.title = "Добавить аудио"
    dialog.prompt = "Добавить"
    dialog.canChooseDirectories = false
    dialog.canChooseFiles = true
    dialog.allowsMultipleSelection = false
    dialog.allowsOtherFileTypes = false
    dialog.allowedContentTypes = extensions.compactMap {
      UTType(filenameExtension: String($0.dropFirst()))
    }
    guard !dialog.allowedContentTypes.isEmpty else { throw AudioImportFailure.unsupported }
    panel = dialog
    let response: NSApplication.ModalResponse = await withCheckedContinuation { continuation in
      dialog.beginSheetModal(for: window) { continuation.resume(returning: $0) }
    }
    guard current == generation else { throw CancellationError() }
    guard response == .OK, let source = dialog.url else { return nil }
    let scoped = source.startAccessingSecurityScopedResource()
    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
    return try await prepare(source: source, extensions: extensions)
  }

  func prepare(source: URL, extensions: Set<String>) async throws -> RecordingManifest {
    guard let root, job == nil, prepared == nil else { throw RecordingError.invalidSession }
    let current = generation
    let task = Task<RecordingManifest, Error>.detached(priority: .utility) {
      try AudioImportFile.prepare(source: source, root: root, extensions: extensions)
    }
    job = task
    defer { job = nil }
    do {
      let result = try await task.value
      guard current == generation else {
        try removePrepared(result.id)
        throw CancellationError()
      }
      prepared = result
      return result
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw AudioImportFailure.classify(error)
    }
  }

  func finish(id: String) throws {
    if prepared == nil { return }
    guard prepared?.id == id else { throw RecordingError.invalidSession }
    try removePrepared(id)
    prepared = nil
  }

  func cancel() async throws {
    generation += 1
    panel?.cancel(nil)
    if let job {
      job.cancel()
      let completed: RecordingManifest?
      do {
        completed = try await job.value
      } catch is CancellationError {
        // Отмена уже возвращается ожидающему вызову импорта.
        completed = nil
      } catch {
        // Исходный отказ уже получает вызов prepare; здесь завершаем отмену.
        NSLog(
          "Завершение отменённого импорта: %@ (%ld)", (error as NSError).domain,
          (error as NSError).code)
        completed = nil
      }
      if let completed { try removePrepared(completed.id) }
    }
    if let prepared { try removePrepared(prepared.id) }
    prepared = nil
  }

  private func removePrepared(_ id: String) throws {
    guard let root, UUID(uuidString: id) != nil else { throw RecordingError.invalidSession }
    let folder = root.appendingPathComponent(id, isDirectory: true)
    if FileManager.default.fileExists(atPath: folder.path) {
      try FileManager.default.removeItem(at: folder)
    }
  }
}
