import AVFoundation

/// AVAudioEngine и tap управляются на MainActor, ресемплер — на queue,
/// общие счётчики — под lock. Между очередями передаются только копии буферов.
final class DictationMicrophone: @unchecked Sendable {
  let audio: AsyncThrowingStream<Data, Error>
  private let continuation: AsyncThrowingStream<Data, Error>.Continuation
  @MainActor private let engine: AVAudioEngine
  @MainActor private var observer: NSObjectProtocol?
  @MainActor private var recovery: Task<Void, Never>?
  @MainActor private var capturing = false
  @MainActor private var configurationVersion = 0
  private let queue = DispatchQueue(label: "Veles.dictation.microphone", qos: .userInitiated)
  private let lock = NSLock()
  private var pending = 0
  private var accepting = false
  private var streamFailure: DictationFailure?
  @MainActor private var tapped = false
  private var converter: DictationPCM?
  private var packet = Data()
  private static let packetBytes = 8000
  private static let warmupPacketCapacity = 120
  private static let recoveryTimeout: TimeInterval = 5
  private static let routeSettleNanoseconds: UInt64 = 200_000_000
  private var peak = 0.0
  private var updatedAt = ProcessInfo.processInfo.systemUptime
  private static let maximumPending = 64

  @MainActor init(engine: AVAudioEngine = AVAudioEngine()) {
    self.engine = engine
    let stream = AsyncThrowingStream<Data, Error>.makeStream(
      bufferingPolicy: .bufferingOldest(Self.warmupPacketCapacity))
    audio = stream.stream
    continuation = stream.continuation
  }

  var level: Double {
    lock.withLock {
      streamFailure == nil
        && ProcessInfo.processInfo.systemUptime - updatedAt < AudioLevelScale.holdSeconds
        ? peak : 0
    }
  }
  var failure: DictationFailure? { lock.withLock { streamFailure } }
  var isDelivering: Bool {
    lock.withLock { ProcessInfo.processInfo.systemUptime - updatedAt < 3 }
  }

  @MainActor var isRecovering: Bool { recovery != nil }

  @MainActor func start() throws {
    capturing = true
    try startEngine()
  }

  @MainActor private func startEngine() throws {
    if let failure { throw failure }
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    converter = try DictationPCM(source: format)
    lock.withLock {
      accepting = true
      updatedAt = ProcessInfo.processInfo.systemUptime
    }
    observer = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.configurationChanged() }
    }
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
      self?.enqueue(buffer)
    }
    tapped = true
    engine.prepare()
    try engine.start()
  }

  @MainActor private func configurationChanged() {
    guard capturing, failure == nil else { return }
    configurationVersion += 1
    guard recovery == nil else { return }
    lock.withLock { accepting = false }
    recovery = Task { [self] in
      defer { recovery = nil }
      let deadline = ProcessInfo.processInfo.systemUptime + Self.recoveryTimeout
      while capturing {
        do {
          // Уведомление приходит при перестройке I/O (включая Bluetooth).
          // Не освобождаем engine в callback и даём маршруту стабилизироваться.
          try await Task.sleep(nanoseconds: Self.routeSettleNanoseconds)
          detachEngine()
          await drain(final: false)
          try Task.checkCancellation()
          guard capturing else { return }
          let version = configurationVersion
          try startEngine()
          try await Task.sleep(nanoseconds: Self.routeSettleNanoseconds)
          guard version == configurationVersion, engine.isRunning else {
            if ProcessInfo.processInfo.systemUptime >= deadline {
              throw DictationFailure.engine
            }
            continue
          }
          NSLog("Диктовка: захват восстановлен после перестройки аудио")
          return
        } catch is CancellationError { return } catch {
          if failure != nil { return }
          if ProcessInfo.processInfo.systemUptime >= deadline {
            fail(DictationFailure.microphoneUnavailable)
            return
          }
        }
      }
    }
  }

  @MainActor private func detachEngine() {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    lock.withLock { accepting = false }
    engine.stop()
    if tapped {
      engine.inputNode.removeTap(onBus: 0)
      tapped = false
    }
  }

  private func enqueue(_ buffer: AVAudioPCMBuffer) {
    let decision = lock.withLock {
      guard accepting else { return (accepted: false, overloaded: false) }
      guard pending < Self.maximumPending else {
        accepting = false
        return (accepted: false, overloaded: true)
      }
      pending += 1
      updatedAt = ProcessInfo.processInfo.systemUptime
      return (accepted: true, overloaded: false)
    }
    guard decision.accepted else {
      if decision.overloaded {
        fail(DictationFailure.overloaded)
      }
      return
    }
    do {
      let copy = try AudioTrackWriter.copy(buffer)
      queue.async { [self] in
        defer { lock.withLock { pending -= 1 } }
        do {
          guard let converter else { throw DictationFailure.engine }
          let pcm = try converter.append(copy)
          let amplitude = pcm.withUnsafeBytes { bytes in
            AudioLevelScale.peak(bytes.bindMemory(to: Int16.self))
          }
          lock.withLock { peak = amplitude }
          try yield(pcm)
        } catch { fail(error) }
      }
    } catch {
      lock.withLock { pending -= 1 }
      fail(error)
    }
  }

  private func yield(_ pcm: Data) throws {
    if let failure { throw failure }
    packet.append(pcm)
    // Пакеты по 250 мс дают ограниченный запас 30 секунд для холодной
    // подготовки модели, независимо от частоты и размера tap устройства.
    while packet.count >= Self.packetBytes {
      if case .dropped = continuation.yield(Data(packet.prefix(Self.packetBytes))) {
        throw DictationFailure.overloaded
      }
      packet.removeFirst(Self.packetBytes)
    }
  }

  private func fail(_ error: Error) {
    let reason = (error as? DictationFailure) ?? .microphoneUnavailable
    let first = lock.withLock {
      guard streamFailure == nil else { return false }
      streamFailure = reason
      accepting = false
      return true
    }
    guard first else { return }
    NSLog("Аудиопоток диктовки: %@ (%ld)", (error as NSError).domain, (error as NSError).code)
    continuation.finish(throwing: reason)
  }

  @MainActor private func drain(final: Bool) async {
    await withCheckedContinuation { completed in
      queue.async { [self] in
        do {
          if let converter { try yield(converter.finish()) }
          if final {
            if !packet.isEmpty, case .dropped = continuation.yield(packet) {
              throw DictationFailure.overloaded
            }
            packet.removeAll()
            continuation.finish()
          }
        } catch { fail(error) }
        converter = nil
        completed.resume()
      }
    }
  }

  @MainActor func stop() async {
    capturing = false
    recovery?.cancel()
    await recovery?.value
    detachEngine()
    await drain(final: true)
  }
}
