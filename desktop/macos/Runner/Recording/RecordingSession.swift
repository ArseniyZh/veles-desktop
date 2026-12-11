import AVFoundation
import Cocoa
import CoreAudio

@MainActor
final class RecordingSession {
  private var recorder: SystemAudioRecorder?
  private var devices: AudioDeviceSelection?
  private var root: URL?
  private var directory: URL?
  private var manifest: RecordingManifest?
  private(set) var completed: RecordingManifest?
  private(set) var phase = CapturePhase.idle
  private(set) var systemEnabled = true
  private(set) var microphoneEnabled = true
  private(set) var message: String?
  private var ready = false
  private var started = 0.0
  private var nextDiskCheck = 0.0
  private static let minimumFreeBytes: Int64 = 64 * 1024 * 1024
  private static let diskCheckInterval = 10.0
  var onChange: (() -> Void)?

  var isReady: Bool { ready }
  var canSetSources: Bool {
    ready && completed == nil && (phase == .idle || phase == .recording || phase == .failed)
  }

  func setSourceEnabled(_ source: AudioSource, enabled: Bool) throws {
    guard canSetSources else {
      throw RecordingError.unavailable("Дождитесь завершения подготовки или сохранения записи.")
    }
    recorder?.setSourceEnabled(source, enabled: enabled)
    switch source {
    case .system: systemEnabled = enabled
    case .microphone: microphoneEnabled = enabled
    }
    onChange?()
  }
  var levels: (Double, Double) { recorder?.levels ?? (0, 0) }
  var elapsedMs: Int {
    phase == .recording ? Int((SystemAudioRecorder.hostSeconds - started) * 1000) : 0
  }

  func configure(root: URL) throws {
    guard !ready else { throw RecordingError.unavailable("Каталог записи уже настроен.") }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    self.root = root
  }

  func activate() { ready = true }
  func acknowledge(id: String) { if id == completed?.id { completed = nil } }
  func report(_ error: Error) {
    message = error.localizedDescription
    onChange?()
  }

  func recover(id: String) async throws -> RecordingManifest {
    guard let root, UUID(uuidString: id) != nil else {
      throw RecordingError.invalidSession
    }
    let folder = root.appendingPathComponent(id, isDirectory: true)
    var item = try RecordingManifest.load(from: folder)
    if item.status == .recording || item.status == .finalizing {
      do {
        let mix = try await RecordingMixer.mix(directory: folder)
        item.durationMs = mix.durationMs
        item.audioFileName = RecordingManifest.mixedFile
        item.status = .interrupted
        item.warning = ["Запись восстановлена после незавершённого сеанса.", mix.warning]
          .compactMap { $0 }.joined(separator: " ")
      } catch {
        item.status = .failed
        item.warning = error.localizedDescription
      }
      try item.save(in: folder)
    }
    return item
  }

  func start() async throws {
    guard ready, phase == .idle || phase == .failed, completed == nil, let root else {
      throw RecordingError.unavailable("Дождитесь сохранения предыдущей записи.")
    }
    phase = .preparing
    message = "Проверяем доступ к двум источникам звука…"
    onChange?()
    let folder = root.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
    var item = RecordingManifest(
      id: folder.lastPathComponent,
      createdAt: ISO8601DateFormatter().string(from: Date()), durationMs: 0,
      status: .recording, microphoneName: "Микрофон",
      audioFileName: RecordingManifest.mixedFile)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      directory = folder
      manifest = item
      try item.save(in: folder)
      let capture = SystemAudioRecorder()
      capture.setSourceEnabled(.system, enabled: systemEnabled)
      capture.setSourceEnabled(.microphone, enabled: microphoneEnabled)
      recorder = capture
      capture.onInterruption = { [weak self] reason in self?.interrupt(reason) }
      devices = try AudioDeviceSelection.current()
      item.microphoneName = try await capture.start(directory: folder)
      try item.save(in: folder)
      manifest = item
      started = capture.startedAt
      phase = .recording
      message = item.microphoneName
      onChange?()
    } catch {
      var failure = error.localizedDescription
      if let recorder {
        do { _ = try await recorder.stop() } catch {
          failure += " Завершение захвата: \(error.localizedDescription)"
        }
      }
      recorder = nil
      item.status = .failed
      item.warning = failure
      do {
        let entries = try FileManager.default.contentsOfDirectory(
          at: folder, includingPropertiesForKeys: nil)
        if entries.allSatisfy({ $0.lastPathComponent == RecordingManifest.fileName }) {
          // Отказ в разрешении ещё не создаёт аудиозапись и не засоряет библиотеку.
          try FileManager.default.removeItem(at: folder)
        } else {
          try item.save(in: folder)
          completed = item
        }
      } catch { failure += " Сведения о сеансе не сохранены: \(error.localizedDescription)" }

      phase = .failed
      message = failure
      onChange?()
      throw RecordingError.audio(failure)
    }
  }

  func stop(reason: String?) async throws {
    guard phase == .recording, let recorder, let directory, var item = manifest else { return }
    phase = .finalizing
    message = "Сохраняем запись…"
    onChange?()
    item.status = .finalizing
    var warning = reason
    do { try item.save(in: directory) } catch {
      warning = [warning, "Не удалось обновить сведения о записи: \(error.localizedDescription)"]
        .compactMap { $0 }.joined(separator: " ")
    }
    do { _ = try await recorder.stop() } catch {
      warning = [warning, error.localizedDescription].compactMap { $0 }.joined(separator: " ")
    }
    self.recorder = nil
    do {
      let mix = try await RecordingMixer.mix(directory: directory)
      item.durationMs = mix.durationMs
      warning =
        [warning, mix.warning].compactMap { $0 }.isEmpty
        ? nil
        : [warning, mix.warning].compactMap { $0 }.joined(separator: " ")
      item.status = warning == nil ? .ready : .interrupted
    } catch {
      item.status = .failed
      warning = [warning, error.localizedDescription].compactMap { $0 }.joined(separator: " ")
    }
    item.warning = warning
    do { try item.save(in: directory) } catch {
      phase = .failed
      message =
        "Аудио осталось в рабочем каталоге, но сведения не сохранены: \(error.localizedDescription)"
      onChange?()
      throw error
    }
    completed = item
    manifest = nil
    phase = item.status == .failed ? .failed : .idle
    message = warning
    onChange?()
  }

  func interrupt(_ reason: String) {
    guard phase == .recording else { return }
    Task {
      do { try await stop(reason: reason) } catch {
        message = error.localizedDescription
        phase = .failed
        onChange?()
      }
    }
  }

  func checkHealth() {
    if phase == .recording, let recorder {
      do {
        if try AudioDeviceSelection.current() != devices {
          interrupt("Изменилось устройство ввода или вывода. Доступная часть записи сохранена.")
          return
        }
      } catch {
        interrupt(error.localizedDescription)
        return
      }
      if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
        interrupt("Доступ к микрофону отозван.")
        return
      }
      if !recorder.microphoneIsDelivering {
        interrupt("Микрофон перестал передавать звук. Запись остановлена.")

      } else if SystemAudioRecorder.hostSeconds >= nextDiskCheck, let directory {
        nextDiskCheck = SystemAudioRecorder.hostSeconds + Self.diskCheckInterval
        do {
          let values = try directory.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey
          ])
          if let free = values.volumeAvailableCapacityForImportantUsage,
            free < Self.minimumFreeBytes
          {
            interrupt("На диске заканчивается место. Запись остановлена.")
          }
        } catch {
          interrupt("Не удалось проверить доступность диска: \(error.localizedDescription)")
        }
      }
    }
  }

}

private struct AudioDeviceSelection: Equatable {
  let input: AudioDeviceID
  let output: AudioDeviceID

  static func current() throws -> AudioDeviceSelection {
    try AudioDeviceSelection(
      input: device(kAudioHardwarePropertyDefaultInputDevice),
      output: device(kAudioHardwarePropertyDefaultOutputDevice))
  }

  private static func device(_ selector: AudioObjectPropertySelector) throws -> AudioDeviceID {
    var address = AudioObjectPropertyAddress(
      mSelector: selector,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var identifier = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject),
      &address, 0, nil, &size, &identifier)
    guard status == noErr, identifier != kAudioObjectUnknown else {
      throw RecordingError.unavailable("Аудиоустройство недоступно (CoreAudio: \(status)).")
    }
    return identifier
  }
}
