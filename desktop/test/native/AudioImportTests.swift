import AVFoundation
import Foundation

@main
struct AudioImportTests {
  private static let extensions: Set<String> = [".wav", ".mp3", ".m4a", ".aac", ".flac"]

  static func require(_ value: Bool, _ message: String) throws {
    if !value { throw RecordingError.audio(message) }
  }

  static func wave(_ url: URL) throws {
    let format = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 2, interleaved: false)!
    let file = try AVAudioFile(
      forWriting: url,
      settings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100,
        AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
      ])
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 22050)!
    buffer.frameLength = 22050
    for channel in 0..<2 {
      for frame in 0..<Int(buffer.frameLength) {
        buffer.floatChannelData![channel][frame] =
          0.3 * Float(sin(Double(frame) / 44100 * 2 * .pi * Double(440 + channel * 220)))
      }
    }
    try file.write(from: buffer)
  }

  static func convert(_ source: URL, to target: URL, container: String, codec: String) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
    process.arguments = ["-f", container, "-d", codec, source.path, target.path]
    try process.run()
    process.waitUntilExit()
    try require(process.terminationStatus == 0, "Не удалось подготовить аудиофикстуру.")
  }

  @MainActor
  static func main() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: root) } catch {
        FileHandle.standardError.write(Data("Не удалось удалить тестовые файлы импорта.\n".utf8))
      }
    }
    let originals = root.appendingPathComponent("originals")
    let stage = root.appendingPathComponent("audio-import")
    try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
    let wav = originals.appendingPathComponent("Встреча.wav")
    try Data().write(to: wav)
    _ = try wav.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    try wave(wav)
    for (suffix, container, codec) in [
      ("m4a", "m4af", "aac"), ("aac", "adts", "aac"), ("flac", "flac", "flac"),
    ] {
      try convert(
        wav, to: originals.appendingPathComponent("Встреча.\(suffix)"), container: container,
        codec: codec)
    }
    // MPEG-1 Layer III: 128 кбит/с, 44,1 кГц, mono; нулевые side-info и спектр дают тишину.
    let mp3FrameBytes = 417
    let silentFrame = Data([0xff, 0xfb, 0x90, 0xc4]) + Data(repeating: 0, count: mp3FrameBytes - 4)
    try (0..<40).reduce(into: Data()) { data, _ in data.append(silentFrame) }
      .write(to: originals.appendingPathComponent("Встреча.mp3"))
    let service = AudioImportService()
    try service.configure(root: stage)
    let waveform = WaveformExtractor()
    waveform.configure(cache: root.appendingPathComponent("waveform"))
    for suffix in extensions.sorted() {
      let source = originals.appendingPathComponent("Встреча" + suffix)
      let original = try Data(contentsOf: source)
      let item = try await service.prepare(source: source, extensions: extensions)
      let copy = stage.appendingPathComponent(item.id).appendingPathComponent(item.audioFileName!)
      try require(
        item.origin == .imported && item.microphoneName == nil,
        "Импорт получил неверное происхождение.")
      try require(try Data(contentsOf: copy) == original, "Копия аудио была перекодирована.")
      let player = AudioPlayback()
      let loaded = try player.load(id: item.id, url: copy)
      try require(
        loaded.durationMs > 0 && abs(loaded.durationMs - item.durationMs) < 150,
        "Длительность импорта расходится с плеером: \(suffix).")
      _ = try player.seek(id: item.id, positionMs: item.durationMs / 2)
      player.close()
      let envelope = try await waveform.extract(id: item.id, audio: copy)
      try require(!envelope.peaks.isEmpty, "Не построена waveform: \(suffix).")
      let modelAudio = root.appendingPathComponent("model.wav")
      try await Task.detached {
        try TranscriptionAudio.prepare(source: copy, destination: modelAudio)
      }.value
      let prepared = try AVAudioFile(forReading: modelAudio)
      try require(
        prepared.fileFormat.sampleRate == 16000 && prepared.fileFormat.channelCount == 1
          && prepared.length > 0,
        "Импорт не подготовлен для STT: \(suffix).")
      try service.finish(id: item.id)
      try require(try Data(contentsOf: source) == original, "Оригинал аудио изменён.")
    }
    let broken = originals.appendingPathComponent("broken.wav")
    let unusual = originals.appendingPathComponent(". .Голос.WAV")
    try FileManager.default.copyItem(at: wav, to: unusual)
    let normalized = try await service.prepare(source: unusual, extensions: extensions)
    try require(
      normalized.audioFileName == "Голос.wav", "Имя импорта осталось скрытым после нормализации.")
    try service.finish(id: normalized.id)
    try Data("not an audio file".utf8).write(to: broken)
    do {
      _ = try await service.prepare(source: broken, extensions: extensions)
      throw RecordingError.audio("Повреждённое аудио прошло проверку.")
    } catch let failure as AudioImportFailure {
      try require(failure == .unreadable, "Повреждённое аудио получило неверную причину отказа.")
    }
    let empty = originals.appendingPathComponent("empty.wav")
    try Data().write(to: empty)
    do {
      _ = try await service.prepare(source: empty, extensions: extensions)
      throw RecordingError.audio("Пустое аудио прошло проверку.")
    } catch let failure as AudioImportFailure {
      try require(failure == .empty, "Пустое аудио получило неверную причину отказа.")
    }
    let oversized = originals.appendingPathComponent("oversized.wav")
    try Data().write(to: oversized)
    let sparse = try FileHandle(forWritingTo: oversized)
    try sparse.truncate(atOffset: UInt64(TranscriptionAudio.maximumBytes) + 1)
    try sparse.close()
    do {
      _ = try await service.prepare(source: oversized, extensions: extensions)
      throw RecordingError.audio("Превышение размера прошло проверку.")
    } catch let failure as AudioImportFailure {
      try require(failure == .tooLarge, "Превышение размера получило неверную причину отказа.")
    }
    do {
      _ = try await service.prepare(source: wav, extensions: [".flac"])
      throw RecordingError.audio("Неразрешённое расширение прошло проверку.")
    } catch let failure as AudioImportFailure {
      try require(
        failure == .unsupported, "Неразрешённое расширение получило неверную причину отказа.")
    }
    let cancelled = Task { try await service.prepare(source: wav, extensions: extensions) }
    while !service.isBusy { await Task.yield() }
    try await service.cancel()
    do { _ = try await cancelled.value } catch is CancellationError {
      try require(!service.isBusy, "Отмена не освободила импортёр.")
    }
    try require(
      !service.isBusy && (try FileManager.default.contentsOfDirectory(atPath: stage.path)).isEmpty,
      "После отмены осталась частичная запись.")
    let orphan = stage.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: false)
    let restarted = AudioImportService()
    try restarted.configure(root: stage)
    try require(
      !FileManager.default.fileExists(atPath: orphan.path), "Не очищен незавершённый импорт.")
    try require(
      AudioImportFailure.classify(
        NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteOutOfSpace.rawValue))
        == .noSpace,
      "Ошибка свободного места потеряла причину.")
    try require(
      AudioImportFailure.classify(
        NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue)
      )
      .errorDescription == "Не удалось добавить аудио. Повторите попытку.",
      "Неизвестная ошибка записи представлена как отказ декодирования.")
    FileHandle.standardOutput.write(
      Data(
        "Audio import formats, playback, waveform, STT preparation and cancellation passed.\n".utf8)
    )
  }
}
