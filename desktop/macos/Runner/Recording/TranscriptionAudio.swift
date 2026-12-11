import AVFoundation

enum TranscriptionAudio {
  static let sampleRate = 16_000.0
  static let maximumDuration = 7200.0
  static let maximumBytes = 1024 * 1024 * 1024
  static let freeSpaceReserve = 64 * 1024 * 1024

  // Вызывается только на принадлежащей сервису фоновой задаче.
  static func prepare(source: URL, destination: URL) throws {
    try Task.checkCancellation()
    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values.isRegularFile == true, (values.fileSize ?? 0) <= maximumBytes else {
      throw RecordingError.audio("Для расшифровки нужен аудиофайл размером не более 1 ГиБ.")
    }
    let input = try AVAudioFile(
      forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
    let duration = Double(input.length) / input.processingFormat.sampleRate
    guard duration.isFinite, duration > 0, duration <= maximumDuration else {
      throw RecordingError.audio(
        "Для расшифровки нужна непустая запись длительностью не более двух часов.")
    }
    let available = try destination.deletingLastPathComponent().resourceValues(forKeys: [
      .volumeAvailableCapacityKey
    ])
    guard
      Int64(available.volumeAvailableCapacity ?? 0) > Int64(duration * sampleRate * 2)
        + Int64(freeSpaceReserve)
    else {
      throw RecordingError.audio("Недостаточно места для подготовки аудио к расшифровке.")
    }
    guard
      let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: input.processingFormat, to: format),
      let sourceBuffer = AVAudioPCMBuffer(
        pcmFormat: input.processingFormat, frameCapacity: AudioTrackWriter.blockFrames),
      let outputBuffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AudioTrackWriter.blockFrames)
    else { throw RecordingError.audio("Не удалось подготовить преобразование аудио.") }
    converter.downmix = true
    let output = try AVAudioFile(
      forWriting: destination,
      settings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
      ], commonFormat: .pcmFormatFloat32, interleaved: false)
    while true {
      try Task.checkCancellation()
      var readError: Error?
      var conversionError: NSError?
      let status = converter.convert(to: outputBuffer, error: &conversionError) {
        requested, state in
        if input.framePosition >= input.length {
          state.pointee = .endOfStream
          return nil
        }
        do {
          try input.read(into: sourceBuffer, frameCount: min(requested, sourceBuffer.frameCapacity))
          state.pointee = .haveData
          return sourceBuffer
        } catch {
          readError = error
          state.pointee = .noDataNow
          return nil
        }
      }
      if let readError { throw readError }
      if let conversionError { throw conversionError }
      guard status != .error else {
        throw RecordingError.audio("Не удалось преобразовать аудиофайл.")
      }
      if outputBuffer.frameLength > 0 { try output.write(from: outputBuffer) }
      if status == .endOfStream { break }
      guard outputBuffer.frameLength > 0 else {
        throw RecordingError.audio("Преобразование аудио остановилось до завершения записи.")
      }
    }
  }
}
