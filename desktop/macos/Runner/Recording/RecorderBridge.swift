import AVFoundation
import Cocoa
import FlutterMacOS

@MainActor
final class RecorderBridge: NSObject {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private let session = RecordingSession()
  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private let recordingMenu = RecordingMenu()
  private let statusIcon = RecordingStatusIcon()
  private var timer: Timer?
  private var configurationObserver: NSObjectProtocol?
  private var sleepObserver: NSObjectProtocol?
  private let playback = AudioPlayback()
  private let waveform = WaveformExtractor()
  private let transcription = TranscriptionService()
  private let audioImport = AudioImportService()
  private let models = ModelPreparationService()
  private let dictation = DictationCoordinator()
  private var quitTask: Task<Void, Never>?
  private var quitting = false
  private(set) var allowsTermination = false

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    channel = FlutterMethodChannel(name: "io.github.velesui/recording", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      Task { @MainActor in
        guard let self else {
          result(FlutterError(code: "closed", message: "Аудиосервис завершён.", details: nil))
          return
        }
        do { result(try await self.handle(call)) } catch is CancellationError {
          result(
            FlutterError(code: "cancelled", message: "Операция отменена.", details: nil))
        } catch let failure as AudioImportFailure {
          result(
            FlutterError(code: "audio_import", message: failure.localizedDescription, details: nil))
        } catch let failure as ModelPreparationFailure {
          result(FlutterError(code: "models_" + failure.rawValue, message: nil, details: nil))
        } catch {
          result(FlutterError(code: "recording", message: error.localizedDescription, details: nil))
        }
      }
    }
    session.onChange = { [weak self] in self?.refresh() }
    dictation.session.availability = { [weak self] in
      guard let self, !self.quitting else { return .unavailable }
      guard self.models.ready, self.session.isReady else { return .modelsRequired }
      guard !self.audioImport.isBusy else { return .importBusy }
      guard !self.transcription.isBusy else { return .transcriptionBusy }
      guard self.session.completed == nil,
        self.session.phase == .idle || self.session.phase == .failed
      else { return .recordingBusy }
      return nil
    }
    dictation.session.willStart = { [weak self] in self?.playback.pause() }
    dictation.onChange = { [weak self] in self?.refresh() }
    dictation.onSettings = { [weak self] in
      self?.showLibrary()
      self?.channel.invokeMethod("showSettings", arguments: nil)
    }
    recordingMenu.onOpen = { [weak self] in self?.refresh() }
    recordingMenu.onToggle = { [weak self] in
      guard let self else { return }
      Task { do { try await self.toggleRecording() } catch { self.session.report(error) } }
    }
    recordingMenu.onDictation = { [weak self] in self?.dictation.toggle() }
    recordingMenu.onLibrary = { [weak self] in self?.showLibrary() }
    recordingMenu.onSourceChange = { [weak self] source, enabled in
      guard let self, !self.quitting else { return }
      do { try self.session.setSourceEnabled(source, enabled: enabled) } catch {
        self.session.report(error)
      }
    }
    recordingMenu.onQuit = { [weak self] in self?.requestQuit() }
    statusItem.menu = recordingMenu.menu
    let refreshTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.session.checkHealth()
        self?.refresh()
      }
    }
    timer = refreshTimer
    RunLoop.main.add(refreshTimer, forMode: .common)
    // Открытое NSMenu отслеживает события отдельно от обычного цикла приложения.
    RunLoop.main.add(refreshTimer, forMode: .eventTracking)
    refresh()
    sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.session.interrupt("Mac переходит в сон. Доступная часть записи сохранена.")
        self?.dictation.session.interrupt("Mac переходит в сон. Диктовка остановлена.")
      }
    }
    configurationObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.session.interrupt("Изменилось аудиоустройство. Доступная часть записи сохранена.")
      }
    }
  }

  deinit {
    timer?.invalidate()
    if let configurationObserver {
      NotificationCenter.default.removeObserver(configurationObserver)
    }
    if let sleepObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
    }
    NSStatusBar.system.removeStatusItem(statusItem)
  }

  private func handle(_ call: FlutterMethodCall) async throws -> Any? {
    let arguments = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "dictationSettings": return dictation.preferences.snapshot
    case "setDictationEnabled":
      guard let enabled = arguments["enabled"] as? Bool else { throw RecordingError.invalidSession }
      await dictation.setEnabled(enabled)
      return dictation.preferences.snapshot
    case "resetDictationShortcut":
      dictation.preferences.resetShortcut()
      return dictation.preferences.snapshot
    case "requestDictationInput":
      try dictation.preferences.requestInput()
      return dictation.preferences.snapshot
    case "requestDictationMicrophone":
      try await dictation.preferences.requestMicrophone()
      return dictation.preferences.snapshot
    case "configure":
      guard let path = arguments["root"] as? String else { throw RecordingError.invalidSession }
      try session.configure(root: URL(fileURLWithPath: path, isDirectory: true))
      try audioImport.configure(
        root: URL(fileURLWithPath: path).deletingLastPathComponent()
          .appendingPathComponent("audio-import", isDirectory: true))
      try transcription.configure(
        root: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(
          "transcription-work", isDirectory: true))
      waveform.configure(
        cache: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(
          "waveform-cache", isDirectory: true))
      return nil
    case "importAudio":
      guard !dictation.session.isBusy else { throw DictationFailure.dictationBusy }
      guard !quitting, models.ready, session.completed == nil,
        session.phase == .idle || session.phase == .failed, let window,
        let extensions = arguments["extensions"] as? [String]
      else { throw RecordingError.invalidSession }
      defer { refresh() }
      return try await audioImport.choose(window: window, extensions: Set(extensions))?.channelValue
    case "finishAudioImport":
      guard let id = arguments["id"] as? String else { throw RecordingError.invalidSession }
      try audioImport.finish(id: id)
      return nil
    case "cancelAudioImport":
      try await audioImport.cancel()
      return nil
    case "activate":
      guard models.ready, !quitting else {
        throw RecordingError.audio("Сначала подготовьте модели.")
      }
      session.activate()
      return nil
    case "checkModels":
      guard !quitting else { throw RecordingError.invalidSession }
      let state: ModelPreparation
      do { state = try await models.run(.check) } catch is CancellationError {
        throw CancellationError()
      } catch { throw ModelPreparationFailure.classify(error) }
      refresh()
      return state.channelValue
    case "prepareModels":
      guard !quitting else { throw RecordingError.invalidSession }
      let state: ModelPreparation
      do { state = try await models.run(.prepare) } catch is CancellationError {
        throw CancellationError()
      } catch { throw ModelPreparationFailure.classify(error) }
      refresh()
      return state.channelValue
    case "modelPreparationProgress":
      do { return try models.progress()?.channelValue } catch {
        throw ModelPreparationFailure.classify(error)
      }
    case "openModelSource":
      guard let text = arguments["url"] as? String, let url = URL(string: text),
        ModelDownload.validSource(url), NSWorkspace.shared.open(url)
      else { throw RecordingError.audio("Не удалось открыть источник модели в браузере.") }
      return nil
    case "cancelModelPreparation":
      await models.cancel()
      return nil
    case "prepareTranscription":
      guard !dictation.session.isBusy else { throw DictationFailure.dictationBusy }
      guard let path = arguments["path"] as? String else { throw RecordingError.invalidSession }
      try await transcription.prepare(audio: URL(fileURLWithPath: path))
      return nil
    case "transcribeRecording":
      let result = try await transcription.transcribe()
      return result.segments.map(\.channelValue)
    case "transcriptionProgress":
      return try transcription.progress()?.rawValue
    case "cleanupTranscription":
      try await transcription.cleanup()
      return nil
    case "revealTranscript":
      guard let path = arguments["path"] as? String else { throw RecordingError.invalidSession }
      try transcription.reveal(path: path)
      return nil
    case "start":
      guard !dictation.session.isBusy else { throw DictationFailure.dictationBusy }
      guard !transcription.isBusy else { throw DictationFailure.transcriptionBusy }
      guard !audioImport.isBusy else { throw RecordingError.audio("Дождитесь добавления аудио.") }
      guard models.ready, !quitting else {
        throw RecordingError.audio("Сначала подготовьте модели.")
      }
      playback.pause()
      try await session.start()
      return nil
    case "stop":
      try await session.stop(reason: nil)
      return nil
    case "status": return snapshot()
    case "setSourceEnabled":
      guard !quitting, let name = arguments["source"] as? String,
        let source = AudioSource(rawValue: name), let enabled = arguments["enabled"] as? Bool
      else { throw RecordingError.invalidSession }
      try session.setSourceEnabled(source, enabled: enabled)
      return snapshot()
    case "acknowledge":
      guard let id = arguments["id"] as? String else { throw RecordingError.invalidSession }
      session.acknowledge(id: id)
      return nil
    case "recover":
      guard let id = arguments["id"] as? String else { throw RecordingError.invalidSession }
      return try await session.recover(id: id).channelValue
    case "waveform":
      guard let id = arguments["id"] as? String, let path = arguments["path"] as? String else {
        throw RecordingError.invalidSession
      }
      return try await waveform.extract(id: id, audio: URL(fileURLWithPath: path)).channelValue
    case "cancelWaveform":
      waveform.cancel()
      return nil
    case "forgetWaveform":
      guard let id = arguments["id"] as? String else { throw RecordingError.invalidSession }
      try await waveform.forget(id: id)
      return nil
    case "loadPlayback":
      guard let id = arguments["id"] as? String, UUID(uuidString: id) != nil,
        let path = arguments["path"] as? String
      else { throw RecordingError.invalidSession }
      return try playback.load(id: id, url: URL(fileURLWithPath: path)).channelValue
    case "play":
      guard !dictation.session.isBusy else { throw DictationFailure.dictationBusy }
      guard session.phase != .recording, session.phase != .preparing,
        let id = arguments["id"] as? String
      else { throw RecordingError.audio("Прослушивание недоступно во время записи.") }
      return try playback.play(id: id).channelValue
    case "pause": return playback.pause().channelValue
    case "closePlayback":
      playback.close()
      return nil
    case "seek":
      guard let id = arguments["id"] as? String, let position = arguments["positionMs"] as? Int
      else {
        throw RecordingError.invalidSession
      }
      return try playback.seek(id: id, positionMs: position).channelValue
    case "playbackOptions":
      guard let volume = arguments["volume"] as? Double,
        let speed = arguments["speed"] as? Double
      else { throw RecordingError.invalidSession }
      return try playback.setOptions(volume: Float(volume), speed: Float(speed)).channelValue
    case "playbackStatus":
      var state = playback.state.channelValue
      state["visible"] =
        window?.isVisible == true && window?.isMiniaturized == false && !NSApp.isHidden
      return state
    case "finishQuit":
      await dictation.close()
      try await audioImport.cancel()
      await models.cancel()
      waveform.cancel()
      playback.close()
      allowsTermination = true
      NSApp.terminate(nil)
      return nil
    default: return FlutterMethodNotImplemented
    }
  }

  private func toggleRecording() async throws {
    guard models.ready, !quitting, !audioImport.isBusy else { return }
    if session.phase == .recording {
      try await session.stop(reason: nil)
    } else {
      guard !dictation.session.isBusy else { throw DictationFailure.dictationBusy }
      guard !transcription.isBusy else { throw DictationFailure.transcriptionBusy }
      playback.pause()
      try await session.start()
    }
  }

  private func snapshot() -> [String: Any] {
    let levels = session.levels
    var value: [String: Any] = [
      "phase": session.phase.rawValue, "elapsedMs": session.elapsedMs,
      "systemLevel": levels.0, "microphoneLevel": levels.1,
      "systemEnabled": session.systemEnabled, "microphoneEnabled": session.microphoneEnabled,
      "dictationBusy": dictation.session.isBusy,

    ]
    if let message = session.message { value["message"] = message }
    if let completed = session.completed { value["completed"] = completed.channelValue }
    return value
  }

  private func refresh() {
    dictation.refresh()
    let levels = session.levels
    let state = RecordingMenuState(
      ready: session.isReady && models.ready && !audioImport.isBusy
        && !dictation.session.isBusy && !transcription.isBusy, phase: session.phase,
      elapsedSeconds: session.elapsedMs / 1000,
      systemLevel: levels.0, microphoneLevel: levels.1, message: session.message,
      hasPendingRecording: session.completed != nil,
      systemEnabled: session.systemEnabled, microphoneEnabled: session.microphoneEnabled,
      dictationEnabled: dictation.preferences.enabled, dictationReady: dictation.canStart,
      dictationActive: dictation.session.isBusy,
      dictationFinishing: dictation.session.phase == .finishing)
    recordingMenu.update(state)
    if let button = statusItem.button {
      statusIcon.update(button: button, state: state)
    }
  }

  func showLibrary() {
    recordingMenu.menu.cancelTracking()
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func registerDictationView(_ registrar: FlutterPluginRegistrar) {
    registrar.register(DictationShortcutFactory { [weak self] in
      self?.dictation.preferences.applyRegistration()
    }, withId: "io.github.velesui/dictation-shortcut")
  }

  func requestQuit() {
    guard !quitting else { return }
    recordingMenu.menu.cancelTracking()
    dictation.session.interrupt("Veles завершает работу. Диктовка остановлена.")
    if !session.isReady {
      quitting = true
      quitTask = Task { [weak self] in
        guard let self else { return }
        await self.dictation.close()
        await self.models.cancel()
        self.allowsTermination = true
        NSApp.terminate(nil)
      }
      return
    }
    guard session.phase != .preparing, session.phase != .finalizing else {
      showLibrary()
      return
    }
    if session.phase == .recording {
      let alert = NSAlert()
      alert.messageText = "Остановить запись и завершить Veles?"
      alert.informativeText = "Доступная часть записи будет сохранена."
      alert.addButton(withTitle: "Сохранить и завершить")
      alert.addButton(withTitle: "Отмена")
      NSApp.activate(ignoringOtherApps: true)
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    quitting = true
    channel.invokeMethod("quitRequested", arguments: nil) { [weak self] result in
      if let error = result as? FlutterError {
        self?.quitting = false
        self?.session.report(RecordingError.audio(error.message ?? "Не удалось завершить Veles."))
        self?.showLibrary()
      }
    }
  }
}
