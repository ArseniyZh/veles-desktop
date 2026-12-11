import AVFoundation
import Darwin

@main
struct AudioRecordingTests {
  static func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw RecordingError.audio(message) }
  }

  static func tone(format: AVAudioFormat, frequency: Double, seconds: Double) throws
    -> AVAudioPCMBuffer
  {
    let frames = AVAudioFrameCount(seconds * format.sampleRate)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
      let channels = buffer.floatChannelData
    else { throw RecordingError.audio("Нет буфера тестового сигнала.") }
    buffer.frameLength = frames
    for channel in 0..<Int(format.channelCount) {
      for frame in 0..<Int(frames) {
        channels[channel][frame] = Float(
          0.7 * sin(2 * .pi * frequency * Double(frame) / format.sampleRate))
      }
    }
    return buffer
  }

  @MainActor
  static func main() async throws {
    if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--abrupt-file" {
      let writer = try AudioTrackWriter(url: URL(fileURLWithPath: CommandLine.arguments[2]))
      let signal = try tone(format: AudioTrackWriter.format, frequency: 440, seconds: 0.1)
      for index in 0..<20 { try writer.append(signal, at: Double(index) * 0.1) }
      _exit(0)
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: root) } catch {
        FileHandle.standardError.write(Data(error.localizedDescription.utf8))
      }
    }
    try await mutedSources(in: root.appendingPathComponent("muted", isDirectory: true))
    try sourceSettings(in: root.appendingPathComponent("source-settings", isDirectory: true))
    let system = try AudioTrackWriter(
      url: root.appendingPathComponent(RecordingManifest.systemFile))
    let microphone = try AudioTrackWriter(
      url: root.appendingPathComponent(RecordingManifest.microphoneFile))
    guard
      let input = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: false)
    else { throw RecordingError.audio("Нет формата тестового сигнала.") }
    let systemTone = try tone(format: input, frequency: 440, seconds: 0.1)
    let microphoneTone = try tone(format: AudioTrackWriter.format, frequency: 880, seconds: 0.1)
    for index in 0..<20 {
      try system.append(systemTone, at: Double(index) * 0.1)
      try microphone.append(microphoneTone, at: 0.25 + Double(index) * 0.1)
    }
    try system.finish(at: 2.5)
    try microphone.finish(at: 2.5)
    try require(system.frames == 120_000 && microphone.frames == 120_000, "Дорожки разной длины.")
    let mic = try AVAudioFile(
      forReading: root.appendingPathComponent(RecordingManifest.microphoneFile))
    guard let silence = AVAudioPCMBuffer(pcmFormat: mic.processingFormat, frameCapacity: 10_000)
    else {
      throw RecordingError.audio("Нет буфера чтения.")
    }
    try mic.read(into: silence)
    try require(
      (0..<Int(silence.frameLength)).allSatisfy { silence.floatChannelData?[0][$0] == 0 },
      "Начальный сдвиг микрофона не сохранён.")
    let raw = try AVAudioFile(forReading: root.appendingPathComponent(RecordingManifest.systemFile))
    guard let continuous = AVAudioPCMBuffer(pcmFormat: raw.processingFormat, frameCapacity: 48_000),
      let continuousSamples = continuous.floatChannelData?[0]
    else { throw RecordingError.audio("Нет буфера непрерывности.") }
    raw.framePosition = 24_000
    try raw.read(into: continuous)
    var zeroRun = 0
    var maximumZeroRun = 0
    for frame in 0..<Int(continuous.frameLength) {
      zeroRun = continuousSamples[frame] == 0 ? zeroRun + 1 : 0
      maximumZeroRun = max(maximumZeroRun, zeroRun)
    }
    try require(
      maximumZeroRun < 10,
      "Преобразование вставляет периодические пропуски в непрерывный звук: \(maximumZeroRun) отсчётов."
    )
    let duration = try await RecordingMixer.mix(directory: root).durationMs
    try require(abs(duration - 2500) < 30, "Неверная длительность общего файла.")
    let mixed = try AVAudioFile(
      forReading: root.appendingPathComponent(RecordingManifest.mixedFile))
    let wavURL = root.appendingPathComponent(RecordingManifest.mixedFile)
    let wav = try Data(contentsOf: wavURL)
    try require(
      String(data: wav.prefix(4), encoding: .ascii) == "RIFF"
        && String(data: wav[8..<12], encoding: .ascii) == "WAVE"
        && mixed.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatLinearPCM
        && mixed.fileFormat.streamDescription.pointee.mBitsPerChannel == 16
        && mixed.fileFormat.sampleRate == 48_000 && mixed.fileFormat.channelCount == 1,
      "Итоговый файл не является PCM WAV 16 бит, моно, 48 кГц.")
    let cancelled = Task { try await RecordingMixer.mix(directory: root) }
    cancelled.cancel()
    do {
      _ = try await cancelled.value
      throw RecordingError.audio("Отменённое сведение завершилось успешно.")
    } catch is CancellationError {}
    try require(try Data(contentsOf: wavURL) == wav, "Отмена повредила готовый WAV.")
    guard
      let sound = AVAudioPCMBuffer(
        pcmFormat: mixed.processingFormat, frameCapacity: AVAudioFrameCount(mixed.length)),
      let samples = sound.floatChannelData?[0]
    else { throw RecordingError.audio("Общий файл не читается.") }
    try mixed.read(into: sound)
    for frequency in [440.0, 880.0] {
      var energy = 0.0
      for frame in 24_000..<48_000 {
        energy +=
          Double(samples[frame])
          * sin(2 * .pi * frequency * Double(frame) / mixed.processingFormat.sampleRate)
      }
      try require(abs(energy / 24_000) > 0.05, "В общем файле отсутствует один из источников.")
    }
    var peak: Float = 0
    for frame in 0..<Int(sound.frameLength) { peak = max(peak, abs(samples[frame])) }
    try require(peak < 1, "Сумма источников перегружена.")
    try Data("corrupted source".utf8).write(
      to: root.appendingPathComponent(RecordingManifest.systemFile))
    let recovered = try await RecordingMixer.mix(directory: root)
    try require(
      recovered.warning != nil && recovered.durationMs > 0,
      "Исправная дорожка не восстановлена при повреждении второго источника.")
    let working = root.appendingPathComponent("pending", isDirectory: true)
    let id = UUID().uuidString.lowercased()
    let unfinished = working.appendingPathComponent(id, isDirectory: true)
    try FileManager.default.createDirectory(at: unfinished, withIntermediateDirectories: true)
    let crashFile = unfinished.appendingPathComponent(RecordingManifest.systemFile)
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--abrupt-file", crashFile.path]
    try child.run()
    child.waitUntilExit()
    try require(child.terminationStatus == 0, "Тест аварийной дорожки не запустился.")
    let crashTrack = try AVAudioFile(forReading: crashFile)
    try require(
      crashTrack.length >= 72_000,
      "После аварийного завершения не сохранилась основная часть звука.")
    try FileManager.default.copyItem(
      at: root.appendingPathComponent(RecordingManifest.microphoneFile),
      to: unfinished.appendingPathComponent(RecordingManifest.microphoneFile))
    try RecordingManifest(
      id: id, createdAt: ISO8601DateFormatter().string(from: Date()),
      durationMs: 0, status: .recording, microphoneName: "Test microphone"
    ).save(in: unfinished)
    let session = RecordingSession()
    try session.configure(root: working)
    let restored = try await session.recover(id: id)
    try require(
      restored.audioFileName == RecordingManifest.mixedFile,
      "Восстановленная запись потеряла имя WAV-файла.")
    try require(
      restored.status == .interrupted && restored.durationMs == 2500,
      "Незавершённый сеанс не восстановлен с предупреждением.")
    let longURL = root.appendingPathComponent("long.caf")
    let long = try AudioTrackWriter(url: longURL)
    try long.append(microphoneTone, at: 0)
    try long.append(microphoneTone, at: 3599.9)
    try long.finish(at: 3600)
    let hour = try AVAudioFile(forReading: longURL)
    try require(hour.length == 172_800_000, "Часовая шкала времени не сохранена.")
    FileHandle.standardOutput.write(
      Data(
        "Native audio tests passed: both sources, continuous resampling, offset, mix, headroom, crash recovery, damaged source, one-hour timeline.\n"
          .utf8))
  }

  @MainActor
  static func mutedSources(in root: URL) async throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let system = try AudioTrackWriter(
      url: root.appendingPathComponent(RecordingManifest.systemFile))
    let microphone = try AudioTrackWriter(
      url: root.appendingPathComponent(RecordingManifest.microphoneFile))
    guard
      let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: false)
    else { throw RecordingError.audio("Нет формата проверки приглушения.") }
    let secondsPerBlock = 0.1
    let blocksPerWindow = 10
    let windowFrames = 48_000
    let systemTone = try tone(format: format, frequency: 440, seconds: secondsPerBlock)
    let microphoneTone = try tone(
      format: AudioTrackWriter.format, frequency: 880, seconds: secondsPerBlock)
    let windows: [(system: Bool, microphone: Bool)] = [
      (true, true), (true, false), (false, true), (false, false), (true, true), (false, false),
    ]
    for index in 0..<(windows.count * blocksPerWindow) {
      let enabled = windows[index / blocksPerWindow]
      try system.append(systemTone, at: Double(index) * secondsPerBlock, enabled: enabled.system)
      try microphone.append(
        microphoneTone, at: Double(index) * secondsPerBlock, enabled: enabled.microphone)
    }
    let duration = Double(windows.count)
    let expectedFrames = AVAudioFramePosition(windowFrames * windows.count)
    try system.finish(at: duration)
    try microphone.finish(at: duration)
    try require(
      system.frames == expectedFrames && microphone.frames == expectedFrames,
      "Приглушение сдвинуло таймлайн.")
    let mix = try await RecordingMixer.mix(directory: root)
    try require(
      mix.durationMs == Int(duration * 1000) && mix.warning == nil,
      "Тишина ошибочно считается повреждённой записью.")
    let tracks: [(name: String, audible: [Bool])] = [
      (RecordingManifest.systemFile, windows.map { $0.system }),
      (RecordingManifest.microphoneFile, windows.map { $0.microphone }),
      (RecordingManifest.mixedFile, windows.map { $0.system || $0.microphone }),
    ]
    for (name, audibleWindows) in tracks {
      let file = try AVAudioFile(forReading: root.appendingPathComponent(name))
      guard
        let sound = AVAudioPCMBuffer(
          pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
        let samples = sound.floatChannelData?[0]
      else { throw RecordingError.audio("Нет буфера чтения приглушённой дорожки.") }
      try file.read(into: sound)
      try require(
        file.length == expectedFrames, "Длительность CAF/WAV изменилась после переключений.")
      for (index, audible) in audibleWindows.enumerated() {
        let start = index * windowFrames
        let range =
          audible
          ? (start + windowFrames / 5)..<(start + windowFrames * 4 / 5)
          : start..<(start + windowFrames)
        let peak = range.reduce(Float.zero) { max($0, abs(samples[$1])) }
        try require(
          audible ? peak > 0.1 : peak == 0, "Неверное приглушение \(name), интервал \(index).")
      }
    }
    // На приглушённом участке конвертер получает нули, а не скрытую речь.
    let tail = try AudioTrackWriter(url: root.appendingPathComponent("tail.caf"))
    try tail.append(systemTone, at: 0, enabled: false)
    let zero = try tone(format: format, frequency: 0, seconds: 0.1)
    try tail.append(zero, at: 0.1)
    try tail.finish(at: 0.2)
    let tailFile = try AVAudioFile(forReading: root.appendingPathComponent("tail.caf"))
    guard
      let tailSound = AVAudioPCMBuffer(
        pcmFormat: tailFile.processingFormat, frameCapacity: AVAudioFrameCount(tailFile.length)),
      let tailSamples = tailSound.floatChannelData?[0]
    else { throw RecordingError.audio("Нет буфера проверки хвоста ресемплера.") }
    try tailFile.read(into: tailSound)
    try require(
      (0..<Int(tailSound.frameLength)).allSatisfy { tailSamples[$0] == 0 },
      "После включения вышел хвост приглушённого звука.")
  }

  @MainActor
  static func sourceSettings(in root: URL) throws {
    let session = RecordingSession()
    try session.configure(root: root)
    try require(
      session.systemEnabled && session.microphoneEnabled, "Источники по умолчанию выключены.")
    var rejectedBeforeReady = false
    do {
      try session.setSourceEnabled(.system, enabled: false)
    } catch RecordingError.unavailable(_) { rejectedBeforeReady = true }
    try require(
      rejectedBeforeReady && session.systemEnabled,
      "Источник переключается до готовности хранилища.")
    session.activate()
    try session.setSourceEnabled(.system, enabled: false)
    try session.setSourceEnabled(.microphone, enabled: false)
    try require(
      !session.systemEnabled && !session.microphoneEnabled,
      "Нативная сессия потеряла выбор источников.")
    try session.setSourceEnabled(.microphone, enabled: true)
    try require(
      !session.systemEnabled && session.microphoneEnabled, "Источники переключаются совместно.")
  }
}
