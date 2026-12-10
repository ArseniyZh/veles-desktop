import AVFoundation

struct RecordingMix: Sendable {
  let durationMs: Int
  let warning: String?
}

final class RecordingMixer {
  private static let sourceGain: Float = 0.5

  static func mix(directory: URL) async throws -> RecordingMix {
    try Task.checkCancellation()
    // Потоковое сведение и файловый ввод-вывод не занимают главный actor.
    let work = Task.detached(priority: .userInitiated) {
      try mixPCM(directory: directory)
    }
    return try await withTaskCancellationHandler {
      try await work.value
    } onCancel: {
      work.cancel()
    }
  }

  private static func mixPCM(directory: URL) throws -> RecordingMix {
    try Task.checkCancellation()
    var inputs: [AVAudioFile] = []
    var warnings: [String] = []
    for name in [RecordingManifest.systemFile, RecordingManifest.microphoneFile] {
      do {
        let file = try AVAudioFile(
          forReading: directory.appendingPathComponent(name),
          commonFormat: .pcmFormatFloat32, interleaved: false)
        guard file.length > 0,
          file.processingFormat.sampleRate == AudioTrackWriter.sampleRate,
          file.processingFormat.channelCount == 1
        else { throw RecordingError.audio("Исходная дорожка должна содержать моно PCM 48 кГц.") }
        inputs.append(file)
      } catch { warnings.append("\(name): \(error.localizedDescription)") }
    }
    guard let totalFrames = inputs.map(\.length).max() else {
      throw RecordingError.audio(
        "Нет доступного звука. Исходные дорожки сохранены. " + warnings.joined(separator: " "))
    }
    let output = directory.appendingPathComponent(RecordingManifest.mixedFile)
    let temporary = directory.appendingPathComponent(".mix-\(UUID().uuidString).wav")
    defer {
      if FileManager.default.fileExists(atPath: temporary.path) {
        do { try FileManager.default.removeItem(at: temporary) } catch {
          NSLog("Не удалось удалить временный файл сведения: %@", error.localizedDescription)
        }
      }
    }
    let writer = try AudioTrackWriter(url: temporary)
    guard
      let mixed = AVAudioPCMBuffer(
        pcmFormat: AudioTrackWriter.format, frameCapacity: AudioTrackWriter.blockFrames),
      let source = AVAudioPCMBuffer(
        pcmFormat: AudioTrackWriter.format, frameCapacity: AudioTrackWriter.blockFrames),
      let destination = mixed.floatChannelData?[0]
    else { throw RecordingError.audio("Не удалось подготовить буферы сведения.") }
    var position: AVAudioFramePosition = 0
    while position < totalFrames {
      try Task.checkCancellation()
      let count = AVAudioFrameCount(
        min(AVAudioFramePosition(AudioTrackWriter.blockFrames), totalFrames - position))
      mixed.frameLength = count
      destination.initialize(repeating: 0, count: Int(count))
      for input in inputs {
        let remaining = input.length - input.framePosition
        if remaining <= 0 { continue }
        try input.read(
          into: source,
          frameCount: AVAudioFrameCount(min(AVAudioFramePosition(count), remaining)))
        guard let samples = source.floatChannelData?[0] else {
          throw RecordingError.audio("Исходная дорожка не содержит PCM-данных.")
        }
        // Запас по уровню исключает перегрузку при одновременной речи двух сторон.
        for index in 0..<Int(source.frameLength) {
          destination[index] += samples[index] * sourceGain
        }
      }
      try writer.append(mixed, at: Double(position) / AudioTrackWriter.sampleRate)
      position += AVAudioFramePosition(count)
    }
    let duration = Double(totalFrames) / AudioTrackWriter.sampleRate
    try writer.finish(at: duration)
    try Task.checkCancellation()
    // Старый пригодный WAV остаётся на месте до полного завершения нового.
    guard rename(temporary.path, output.path) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    return RecordingMix(
      durationMs: Int((duration * 1000).rounded()),
      warning: warnings.isEmpty ? nil : warnings.joined(separator: " "))
  }
}
