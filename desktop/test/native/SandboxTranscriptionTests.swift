import AppKit

@MainActor private final class TranscriptionDelegate: NSObject, NSApplicationDelegate {
  private let service = TranscriptionService()
  private let models = ModelPreparationService()
  private var work: Task<Void, Never>?
  private var stopping: Task<Void, Never>?
  private var allowsTermination = false
  private struct Proof: Encodable {
    let passed: Bool
    let detail: String
  }
  private func removeSmallModelFile(in directory: URL) throws {
    guard FileManager.default.fileExists(atPath: directory.path) else { return }
    guard
      let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
    else {
      throw RecordingError.audio("Не удалось прочитать тестовый кеш моделей.")
    }
    for case let file as URL in entries where file.lastPathComponent == "config.json" {
      // Малый файл заставляет подписанный Core пройти реальную сетевую загрузку.
      try FileManager.default.removeItem(at: file)
      return
    }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    if CommandLine.arguments.contains("--init") {
      allowsTermination = true
      NSApp.terminate(nil)
      return
    }
    work = Task {
      let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      let directory = cache.appendingPathComponent("transcription-work", isDirectory: true)
      let proof: Proof
      do {
        try Task.checkCancellation()
        let paths = try CorePaths()
        let empty = cache.appendingPathComponent("empty-models-\(UUID().uuidString)")
        let missing = try await models.run(.check, executable: paths.executable, models: empty)
        guard missing.phase == .required, !FileManager.default.fileExists(atPath: empty.path) else {
          throw RecordingError.audio(
            "Проверка пустого кеша скачивает модели или сообщает готовность.")
        }
        // Тестовый контейнер изолирован от библиотеки и кеша основного приложения.
        try removeSmallModelFile(in: paths.models)
        let prepared = try await models.run(.prepare)
        guard prepared.phase == .ready else { throw RecordingError.invalidSession }
        let checked = try await models.run(.check)
        guard checked.phase == .ready else { throw RecordingError.invalidSession }
        try service.configure(root: directory)
        try await service.prepare(
          audio: Bundle.main.resourceURL!.appendingPathComponent("speech.wav"))
        try Task.checkCancellation()
        let transcript = try await service.transcribe()
        try Task.checkCancellation()
        guard try service.progress() == .transcribeUtterances,
          transcript.segments.allSatisfy({ $0.attribution.valid })
        else { throw RecordingError.audio("Потеряны события нод или спикеры.") }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        try encoder.encode(transcript.segments).write(
          to: cache.appendingPathComponent("segments.json"), options: .atomic)
        try await service.cleanup()
        guard !transcript.segments.isEmpty,
          try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty
        else { throw RecordingError.audio("Пустой результат или незавершённая очистка.") }
        proof = Proof(
          passed: true, detail: "Непустая расшифровка получена; временный каталог пуст.")
      } catch {
        do { try await service.cleanup() } catch {
          NSLog("Ошибка очистки STT-теста: %@", error.localizedDescription)
        }
        proof = Proof(passed: false, detail: String(describing: error))
      }
      do {
        try JSONEncoder().encode(proof).write(
          to: cache.appendingPathComponent("proof.json"), options: .atomic)
      } catch { NSLog("Ошибка сохранения STT-теста: %@", error.localizedDescription) }
      allowsTermination = true
      if stopping == nil { NSApp.terminate(nil) }
    }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if allowsTermination { return .terminateNow }
    if stopping == nil {
      work?.cancel()
      stopping = Task {
        await models.cancel()
        do { try await service.cleanup() } catch {
          NSLog("Ошибка отмены STT-теста: %@", error.localizedDescription)
        }
        await work?.value
        sender.reply(toApplicationShouldTerminate: true)
      }
    }
    return .terminateLater
  }
}

@main struct SandboxTranscriptionTests {
  static func main() {
    let app = NSApplication.shared
    let delegate = TranscriptionDelegate()
    app.delegate = delegate
    app.run()
  }
}
