import AVFoundation
import AppKit

@MainActor
final class DictationSession {
  enum Phase { case idle, preparing, listening, finishing, failed }
  private(set) var phase: Phase = .idle
  private(set) var message: String?
  private(set) var transcript = DictationTranscript()
  var onChange: (() -> Void)?
  var availability: (() -> DictationFailure?)?
  var willStart: (() -> Void)?
  private var job: Task<Void, Never>?
  private var stopping: Task<Void, Never>?
  private var microphone: DictationMicrophone?
  private let typer = DictationTyper()
  private let core: DictationCore
  private var session = UUID()
  private var outputEnabled = false
  private var startedAt = 0.0
  private var finishDeadline = 0.0
  private var activationObserver: NSObjectProtocol?
  private var inactivityObservers: [NSObjectProtocol] = []
  private static let maximumSeconds = 600.0
  private static let finishTimeout = 45.0

  var isBusy: Bool { job != nil || stopping != nil }
  var level: Double { microphone?.level ?? 0 }
  var isRecovering: Bool { microphone?.isRecovering ?? false }
  var recoveryText: String {
    [transcript.text, transcript.preview].filter { !$0.isEmpty }.joined(separator: " ")
  }

  init(core: DictationCore? = nil) {
    self.core = core ?? DictationCore()
    for name in [
      NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification,
    ] {
      inactivityObservers.append(
        NSWorkspace.shared.notificationCenter.addObserver(
          forName: name, object: nil, queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated {
            self?.interrupt("Пользовательская сессия или экран неактивны. Диктовка остановлена.")
          }
        })
    }
    activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.isBusy, self.outputEnabled,
          self.typer.target != NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { return }
        self.suspendOutput(DictationFailure.targetChanged)
      }
    }
  }

  deinit {
    for observer in inactivityObservers {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
    if let activationObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
    }
  }

  func toggle() {
    if isBusy { stop() } else { start() }
  }

  func warmUp() {
    guard let availability, availability() == nil else { return }
    core.prepare()
  }

  private func start() {
    guard !isBusy else { return }
    guard let availability else { return }
    if let failure = availability() {
      message = failure.localizedDescription
      phase = .failed
      onChange?()
      return
    }
    do { try typer.begin() } catch {
      message = error.localizedDescription
      phase = .failed
      onChange?()
      return
    }
    transcript = DictationTranscript()
    finishDeadline = 0
    startedAt = ProcessInfo.processInfo.systemUptime
    willStart?()
    message = nil
    phase = .preparing
    outputEnabled = true
    session = UUID()
    let current = session
    job = Task { [self] in
      do {
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        try Task.checkCancellation()
        guard allowed else { throw DictationFailure.microphonePermission }
        guard phase != .finishing else { throw CancellationError() }
        let microphone = DictationMicrophone()
        self.microphone = microphone
        do { try microphone.start() } catch { throw DictationFailure.microphoneUnavailable }
        startedAt = ProcessInfo.processInfo.systemUptime
        try await core.run(audio: microphone.audio) { [weak self] event in
          guard let self else { throw CancellationError() }
          try await self.receive(event, session: current)
        }
        guard transcript.ended else { throw DictationFailure.invalidResponse }
      } catch {
        // Отмена штатна; текст и stderr модели не попадают в журнал.
        if !(error is CancellationError) {
          NSLog("Диктовка: %@ (%ld)", (error as NSError).domain, (error as NSError).code)
          if message == nil {
            message =
              (error as? DictationFailure)?.localizedDescription
              ?? "Не удалось завершить диктовку. Распознанный текст можно скопировать."
          }
        }
      }
      phase = .finishing
      await self.microphone?.stop()
      await stopping?.value
      microphone = nil
      typer.invalidate()
      outputEnabled = false
      phase = message == nil ? .idle : .failed
      job = nil
      onChange?()
    }
    onChange?()
  }

  private func receive(_ event: DictationEvent, session current: UUID) async throws {
    try Task.checkCancellation()
    guard current == session else { throw CancellationError() }
    let addition = try transcript.receive(event)
    if event.kind == .started {
      guard phase == .preparing || phase == .finishing else { throw CancellationError() }
      if phase == .preparing { phase = .listening }
    }
    onChange?()
    if let addition, outputEnabled {
      do { try await typer.type(addition) } catch is CancellationError {
        throw CancellationError()
      } catch { suspendOutput(error) }
    }
  }

  func stop() {
    guard isBusy, phase != .finishing else { return }
    phase = .finishing
    finishDeadline = ProcessInfo.processInfo.systemUptime + Self.finishTimeout
    stopMicrophone()
    onChange?()
  }

  private func stopMicrophone() {
    guard stopping == nil else { return }
    stopping = Task { [self] in
      await microphone?.stop()
      stopping = nil
    }
  }

  private func suspendOutput(_ failure: Error) {
    guard isBusy else { return }
    outputEnabled = false
    typer.invalidate()
    message =
      (failure as? DictationFailure)?.localizedDescription
      ?? "Не удалось напечатать текст. Его можно скопировать из панели диктовки."
    stop()
  }

  func interrupt(_ reason: String) {
    guard isBusy else { return }
    // onChange обновляет меню и повторно вызывает checkHealth синхронно.
    // Уже начатую отмену не запускаем заново и сохраняем первую причину.
    guard phase != .finishing || finishDeadline > 0 else { return }
    message = reason
    outputEnabled = false
    typer.invalidate()
    phase = .finishing
    finishDeadline = 0
    stopMicrophone()
    job?.cancel()
    onChange?()
  }

  func checkHealth() {
    let now = ProcessInfo.processInfo.systemUptime
    if phase == .preparing || phase == .listening || phase == .finishing,
      let failure = microphone?.failure
    {
      interrupt(failure.localizedDescription)
      return
    }
    if phase == .preparing || phase == .listening, DictationTyper.secureInput {
      interrupt(DictationFailure.secureInput.localizedDescription)
      return
    }
    if phase == .listening || phase == .preparing {
      if microphone != nil, microphone?.isDelivering == false, !isRecovering {
        interrupt("Микрофон перестал передавать звук. Запустите диктовку снова.")
      } else if now - startedAt >= Self.maximumSeconds {
        stop()
      }
    } else if phase == .finishing, finishDeadline > 0, now >= finishDeadline {
      interrupt(DictationFailure.timeout.localizedDescription)
    }
  }

  func dismiss() {
    guard !isBusy else { return }
    phase = .idle
    message = nil
    transcript = DictationTranscript()
    onChange?()
  }

  func close() async {
    outputEnabled = false
    typer.invalidate()
    job?.cancel()
    await job?.value
    await stopping?.value
    await core.close()
  }
}
