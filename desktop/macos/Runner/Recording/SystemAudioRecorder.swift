import AVFoundation
import CoreMedia
import ScreenCaptureKit

// Буферы и файлы принадлежат writerQueue, снимки уровня защищены lock.
// Движок и поток захвата создаются и останавливаются только на MainActor.
final class SystemAudioRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  private let captureQueue = DispatchQueue(
    label: "io.github.velesui.audio-capture", qos: .userInitiated)
  private let writerQueue = DispatchQueue(
    label: "io.github.velesui.audio-writer", qos: .userInitiated)
  private let lock = NSLock()
  private let engine = AVAudioEngine()
  private var stream: SCStream?
  private var systemWriter: AudioTrackWriter?
  private var microphoneWriter: AudioTrackWriter?
  private var accepting = false
  private var enabledSources: Set<AudioSource> = [.system, .microphone]
  private var pendingBuffers = 0
  private static let maximumPendingBuffers = 128
  private static let levelHoldSeconds = 0.5
  private static let microphoneTimeoutSeconds = 3.0
  private var systemPeak = 0.0
  private var microphonePeak = 0.0
  private var systemUpdated = 0.0
  private var microphoneUpdated = 0.0
  private var microphoneReceived = false

  @MainActor var startedAt: Double { epoch }
  private var epoch = 0.0
  private var tapInstalled = false
  private var failureReported = false
  var onInterruption: ((String) -> Void)?

  static var hostSeconds: Double {
    CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
  }

  var levels: (Double, Double) {
    lock.lock()
    defer { lock.unlock() }
    let now = Self.hostSeconds
    return (
      enabledSources.contains(.system) && now - systemUpdated < Self.levelHoldSeconds
        ? systemPeak : 0,
      enabledSources.contains(.microphone) && now - microphoneUpdated < Self.levelHoldSeconds
        ? microphonePeak : 0
    )
  }

  func setSourceEnabled(_ source: AudioSource, enabled: Bool) {
    lock.lock()
    defer { lock.unlock() }
    if enabled { enabledSources.insert(source) } else { enabledSources.remove(source) }
    if source == .system { systemPeak = 0 } else { microphonePeak = 0 }
  }

  var microphoneIsDelivering: Bool {
    lock.lock()
    defer { lock.unlock() }
    return Self.hostSeconds - microphoneUpdated < Self.microphoneTimeoutSeconds
  }

  @MainActor
  func start(directory: URL) async throws -> String {
    let granted = await AVCaptureDevice.requestAccess(for: .audio)
    guard granted else {
      throw RecordingError.permission(
        "Разрешите Veles доступ к микрофону в настройках конфиденциальности macOS.")
    }
    let content: SCShareableContent
    do {
      content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: false)
    } catch let error as SCStreamError where error.code == .userDeclined {
      throw RecordingError.permission(
        "ScreenCaptureKit не получил доступ к системному звуку. Разрешите Veles запись экрана и звука в настройках macOS и полностью перезапустите эту копию Veles."
      )
    }
    guard
      let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
        ?? content.displays.first
    else {
      throw RecordingError.unavailable("Не найден доступный дисплей для захвата системного звука.")
    }
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw RecordingError.unavailable("Микрофон недоступен. Проверьте устройство ввода macOS.")
    }
    systemWriter = try AudioTrackWriter(
      url: directory.appendingPathComponent(RecordingManifest.systemFile))
    microphoneWriter = try AudioTrackWriter(
      url: directory.appendingPathComponent(RecordingManifest.microphoneFile))
    epoch = Self.hostSeconds
    lock.withLock {
      accepting = true
      failureReported = false
      microphoneUpdated = epoch
    }
    let configuration = SCStreamConfiguration()
    configuration.width = 2
    configuration.height = 2
    configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
    configuration.capturesAudio = true
    configuration.sampleRate = Int(AudioTrackWriter.sampleRate)
    configuration.channelCount = 2
    configuration.excludesCurrentProcessAudio = true
    let capture = SCStream(
      filter: SCContentFilter(
        display: display,
        excludingApplications: [], exceptingWindows: []), configuration: configuration,
      delegate: self)
    stream = capture
    try capture.addStreamOutput(self, type: .audio, sampleHandlerQueue: captureQueue)
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, time in
      guard let self else { return }
      let seconds =
        time.isHostTimeValid
        ? AVAudioTime.seconds(forHostTime: time.hostTime) : Self.hostSeconds
      self.enqueue(buffer, timestamp: seconds, source: .microphone)
    }
    tapInstalled = true
    engine.prepare()
    try engine.start()
    try await capture.startCapture()
    let deadline = Self.hostSeconds + Self.microphoneTimeoutSeconds
    while !lock.withLock({ microphoneReceived }) {
      guard Self.hostSeconds < deadline else {
        throw RecordingError.unavailable(
          "Микрофон не начал передавать звук. Проверьте устройство ввода.")
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    return AVCaptureDevice.default(for: .audio)?.localizedName ?? "Системный микрофон"
  }

  private func enqueue(_ buffer: AVAudioPCMBuffer, timestamp: Double, source: AudioSource) {
    lock.lock()
    let canWrite = accepting && pendingBuffers < Self.maximumPendingBuffers
    if canWrite { pendingBuffers += 1 }
    let overloaded = accepting && !canWrite
    guard canWrite else {
      lock.unlock()
      if overloaded {
        interrupt(
          "Диск не успевает сохранять аудио. Запись остановлена, доступная часть сохранена.")
      }
      return
    }
    do {
      // stop() не должен закрыть файлы, пока принятый буфер копируется
      // и ещё не поставлен в очередь перед финализацией.
      let copy = try AudioTrackWriter.copy(buffer)
      let enabled = enabledSources.contains(source)
      writerQueue.async { [weak self] in
        guard let self else { return }
        defer {
          self.lock.lock()
          self.pendingBuffers -= 1
          self.lock.unlock()
        }
        self.write(copy, timestamp: timestamp, source: source, enabled: enabled)
      }
      lock.unlock()
    } catch {
      pendingBuffers -= 1
      lock.unlock()
      interrupt(error.localizedDescription)
    }
  }

  private func write(
    _ buffer: AVAudioPCMBuffer, timestamp: Double, source: AudioSource, enabled: Bool
  ) {
    do {
      let writer = source == .microphone ? microphoneWriter : systemWriter
      try writer?.append(buffer, at: max(0, timestamp - epoch), enabled: enabled)
      lock.lock()
      if source == .microphone {
        microphonePeak = enabled && enabledSources.contains(source) ? writer?.peak ?? 0 : 0
        microphoneUpdated = Self.hostSeconds
        microphoneReceived = true
      } else {
        systemPeak = enabled && enabledSources.contains(source) ? writer?.peak ?? 0 : 0
        systemUpdated = Self.hostSeconds
      }
      lock.unlock()
    } catch { interrupt("Ошибка сохранения звука: \(error.localizedDescription)") }
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .audio, sampleBuffer.isValid,
      CMSampleBufferGetNumSamples(sampleBuffer) > 0,
      let description = sampleBuffer.formatDescription
    else { return }
    lock.lock()
    let active = accepting
    lock.unlock()
    guard active else { return }
    do {
      var size = 0
      try checkAudioBufferStatus(
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
          sampleBuffer,
          bufferListSizeNeededOut: &size, bufferListOut: nil, bufferListSize: 0,
          blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
      )
      let memory = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
      defer { memory.deallocate() }
      let list = memory.bindMemory(to: AudioBufferList.self, capacity: 1)
      var retained: CMBlockBuffer?
      try checkAudioBufferStatus(
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
          sampleBuffer,
          bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: size,
          blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
          flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
          blockBufferOut: &retained))
      let format = AVAudioFormat(cmAudioFormatDescription: description)
      guard
        let borrowed = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list, deallocator: nil)
      else {
        throw RecordingError.audio("Не удалось прочитать системный аудиобуфер.")
      }
      let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
      guard time.isFinite else {
        throw RecordingError.audio("Системный звук не содержит временных меток.")
      }
      // bufferListNoCopy заимствует память retained, включая возможное выравнивание.
      withExtendedLifetime(retained) {
        enqueue(borrowed, timestamp: time, source: .system)
      }
    } catch { interrupt(error.localizedDescription) }
  }

  private func checkAudioBufferStatus(_ status: OSStatus) throws {
    guard status == noErr else {
      throw RecordingError.audio("Ошибка системного аудиобуфера: \(status)")
    }
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    interrupt("Системный захват прерван: \(error.localizedDescription)")
  }

  private func interrupt(_ reason: String) {
    lock.lock()
    let notify = accepting && !failureReported
    failureReported = true
    lock.unlock()
    if notify { DispatchQueue.main.async { [weak self] in self?.onInterruption?(reason) } }
  }

  @MainActor
  func stop() async throws -> Double {
    let duration = epoch > 0 ? max(0, Self.hostSeconds - epoch) : 0
    lock.withLock { accepting = false }
    if tapInstalled {
      engine.inputNode.removeTap(onBus: 0)
      tapInstalled = false
    }
    engine.stop()
    var streamError: Error?
    if let stream {
      do { try await stream.stopCapture() } catch { streamError = error }
    }
    stream = nil
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      writerQueue.async {
        var failures: [String] = []
        for writer in [self.systemWriter, self.microphoneWriter] {
          do { try writer?.finish(at: duration) } catch {
            failures.append(error.localizedDescription)
          }
        }
        self.systemWriter = nil
        self.microphoneWriter = nil
        if failures.isEmpty {
          continuation.resume()
        } else {
          continuation.resume(throwing: RecordingError.audio(failures.joined(separator: " ")))
        }
      }
    }
    if let streamError { throw streamError }
    return duration
  }
}
