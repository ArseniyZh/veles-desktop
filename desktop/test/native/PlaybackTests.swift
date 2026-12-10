import AVFoundation
import Foundation

@main
struct PlaybackTests {
  static func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw RecordingError.audio(message) }
  }

  static func audio(at url: URL, level: Float, seconds: Double) throws {
    let writer = try AudioTrackWriter(url: url)
    let count = AudioTrackWriter.sampleRate / 10
    guard
      let buffer = AVAudioPCMBuffer(
        pcmFormat: AudioTrackWriter.format, frameCapacity: AVAudioFrameCount(count)),
      let samples = buffer.floatChannelData?[0]
    else { throw RecordingError.audio("Нет тестового буфера.") }
    buffer.frameLength = AVAudioFrameCount(count)
    for index in 0..<Int(count) {
      samples[index] = level * Float(sin(Double(index) / 48000 * 2 * .pi * 440))
    }
    for block in 0..<Int(seconds * 10) { try writer.append(buffer, at: Double(block) / 10) }
    try writer.finish(at: seconds)
  }

  @MainActor
  static func main() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: root) } catch {
        FileHandle.standardError.write(Data(error.localizedDescription.utf8))
      }
    }
    if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--audio" {
      let audioURL = URL(fileURLWithPath: CommandLine.arguments[2])
      let playback = AudioPlayback()
      let start = DispatchTime.now().uptimeNanoseconds
      let state = try playback.load(id: "benchmark", url: audioURL)
      let loadMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
      var times: [Double] = []
      for index in 0..<100 {
        let before = DispatchTime.now().uptimeNanoseconds
        _ = try playback.seek(id: "benchmark", positionMs: state.durationMs * (index % 10) / 10)
        times.append(Double(DispatchTime.now().uptimeNanoseconds - before) / 1_000_000)
      }
      _ = try playback.seek(id: "benchmark", positionMs: state.durationMs)
      try require(playback.state.phase == .ended, "Конец M4A с дробной длительностью не распознан.")
      playback.close()
      times.sort()
      let extractor = WaveformExtractor()
      extractor.configure(cache: root.appendingPathComponent("cache"))
      let id = UUID().uuidString.lowercased()
      let coldStart = DispatchTime.now().uptimeNanoseconds
      let data = try await extractor.extract(id: id, audio: audioURL)
      let coldMs = Double(DispatchTime.now().uptimeNanoseconds - coldStart) / 1_000_000
      let warmStart = DispatchTime.now().uptimeNanoseconds
      _ = try await extractor.extract(id: id, audio: audioURL)
      let warmMs = Double(DispatchTime.now().uptimeNanoseconds - warmStart) / 1_000_000
      FileHandle.standardOutput.write(
        Data(
          "Existing M4A: duration=\(state.durationMs)ms load=\(String(format: "%.2f", loadMs))ms seekP95=\(String(format: "%.2f", times[94]))ms seekMax=\(String(format: "%.2f", times.last ?? 0))ms waveformCold=\(String(format: "%.2f", coldMs))ms waveformCached=\(String(format: "%.2f", warmMs))ms bins=\(data.peaks.count)\n"
            .utf8))
      return
    }
    let first = root.appendingPathComponent("first.wav")
    let second = root.appendingPathComponent("second.caf")
    try audio(at: first, level: 0.5, seconds: 3)
    try audio(at: second, level: 0.05, seconds: 3)
    let playback = AudioPlayback()
    let loaded = try playback.load(id: "first", url: first)
    try require(
      loaded.phase == .paused && loaded.durationMs == 3000, "Файл не подготовлен до Play.")
    let seek = try playback.seek(id: "first", positionMs: 1250)
    try require(abs(seek.positionMs - 1250) < 30, "Перемотка до первого Play потеряна.")
    _ = try playback.load(id: "second", url: second)
    try require(playback.state.positionMs == 0, "Другой файл получил чужую позицию.")
    _ = try playback.load(id: "first", url: first)
    try require(
      abs(playback.state.positionMs - 1250) < 30, "Позиция предыдущего файла не сохранена.")
    _ = try playback.setOptions(volume: 0, speed: 2)
    _ = try playback.seek(id: "first", positionMs: 0)
    _ = try playback.play(id: "first")
    try await Task.sleep(for: .milliseconds(150))
    let fastStart = playback.state.positionMs
    let fastClock = DispatchTime.now().uptimeNanoseconds
    try await Task.sleep(for: .milliseconds(150))
    let fastElapsed = Double(DispatchTime.now().uptimeNanoseconds - fastClock) / 1_000_000
    let fast = playback.pause()
    let fastDelta = fast.positionMs - fastStart
    try require(abs(Double(fastDelta) - fastElapsed * 2) < 50,
      "Скорость 2×: продвижение \(fastDelta) ms за \(fastElapsed) ms.")
    _ = try playback.setOptions(volume: 0, speed: 0.5)
    _ = try playback.seek(id: "first", positionMs: 0)
    _ = try playback.play(id: "first")
    try await Task.sleep(for: .milliseconds(150))
    let slowStart = playback.state.positionMs
    let slowClock = DispatchTime.now().uptimeNanoseconds
    try await Task.sleep(for: .milliseconds(150))
    let slowElapsed = Double(DispatchTime.now().uptimeNanoseconds - slowClock) / 1_000_000
    let slow = playback.pause()
    let slowDelta = slow.positionMs - slowStart
    try require(abs(Double(slowDelta) - slowElapsed * 0.5) < 50,
      "Скорость 0.5×: продвижение \(slowDelta) ms за \(slowElapsed) ms.")
    _ = try playback.setOptions(volume: 0.35, speed: 1.5)
    _ = try playback.load(id: "second", url: second)
    try require(playback.state.volume == 0.35 && playback.state.speed == 1.5,
      "Настройки плеера потеряны при смене записи.")
    var invalidVolumeRejected = false
    do {
      _ = try playback.setOptions(volume: 1.1, speed: 1)
    } catch RecordingError.audio { invalidVolumeRejected = true }
    try require(invalidVolumeRejected, "Недопустимая громкость принята.")
    _ = try playback.load(id: "first", url: first)
    let start = DispatchTime.now().uptimeNanoseconds
    for index in 0..<100 { _ = try playback.seek(id: "first", positionMs: index * 20) }
    let seekMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    try require(playback.state.positionMs == 1980, "Последняя позиция не применена.")
    _ = try playback.seek(id: "first", positionMs: 3000)
    try require(playback.state.phase == .ended, "Достижение конца не распознано.")
    playback.close()
    let id = UUID().uuidString.lowercased()
    let cache = root.appendingPathComponent("cache", isDirectory: true)
    let extractor = WaveformExtractor()
    extractor.configure(cache: cache)
    let waveform = try await extractor.extract(id: id, audio: first)
    try require(
      waveform.peaks.count == 60 && waveform.rms.count == 60, "Неверная временная сетка waveform.")
    try require(abs(waveform.peaks[20] - 0.5) < 0.01, "Пики не соответствуют аудио.")
    let cached = try await extractor.extract(id: id, audio: first)
    try require(cached.peaks == waveform.peaks, "Кэш меняет форму звука.")
    let replacement = try await extractor.extract(id: id, audio: second)
    try require(replacement.peaks[20] < waveform.peaks[20] / 5, "Кэш не распознал смену файла.")
    try Data("broken cache".utf8).write(
      to: cache.appendingPathComponent(id).appendingPathExtension("json"))
    let recovered = try await extractor.extract(id: id, audio: second)
    try require(recovered.peaks == replacement.peaks, "Повреждённый кэш не восстановлен.")
    try await extractor.forget(id: id)
    try require(
      !FileManager.default.fileExists(atPath: cache.appendingPathComponent(id).appendingPathExtension("json").path),
      "После удаления записи остаётся её кэш waveform.")
    try await extractor.forget(id: id)
    let longURL = root.appendingPathComponent("hour.caf")
    let longWriter = try AudioTrackWriter(url: longURL)
    try longWriter.finish(at: 3600)
    let longID = UUID().uuidString.lowercased()
    let long = try await extractor.extract(id: longID, audio: longURL)
    try require(
      long.durationMs == 3_600_000 && long.peaks.count == 72_000
        && long.peaks.allSatisfy { $0 == 0 },
      "Часовая дорожка не обработана порциями или тишина искажена.")
    let cancelled = Task {
      try await extractor.extract(id: UUID().uuidString.lowercased(), audio: longURL)
    }
    await Task.yield()
    extractor.cancel()
    do {
      _ = try await cancelled.value
      throw RecordingError.audio("Отмена анализа не сработала.")
    } catch is CancellationError {}
    FileHandle.standardOutput.write(
      Data(
        "Native playback/waveform tests passed. 100 seeks: \(String(format: "%.2f", seekMilliseconds)) ms. Hour waveform: \(long.peaks.count) bins.\n"
          .utf8))
  }
}
