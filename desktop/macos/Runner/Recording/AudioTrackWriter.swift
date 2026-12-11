import AVFoundation

/// Все обращения выполняются последовательно на очереди записи, не на аудиопотоке.
final class AudioTrackWriter {
  static let sampleRate = 48_000.0
  static let blockFrames: AVAudioFrameCount = 4096
  static let format = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
    channels: 1, interleaved: false)!

  private var file: AVAudioFile?
  private var converter: AVAudioConverter?
  private var inputFormat: AVAudioFormat?
  private(set) var frames: AVAudioFramePosition = 0
  private(set) var peak = 0.0

  init(url: URL) throws {
    file = try AVAudioFile(
      forWriting: url,
      settings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: Self.sampleRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ], commonFormat: .pcmFormatFloat32, interleaved: false)
  }

  func append(_ buffer: AVAudioPCMBuffer, at seconds: Double, enabled: Bool = true) throws {
    guard seconds.isFinite, seconds >= 0, buffer.format.sampleRate.isFinite,
      buffer.format.sampleRate > 0, let file
    else {
      throw RecordingError.audio("Недопустимый аудиобуфер или дорожка уже закрыта.")
    }
    if inputFormat != buffer.format {
      converter = AVAudioConverter(from: buffer.format, to: Self.format)
      inputFormat = buffer.format
      converter?.downmix = true
    }
    guard let converter else { throw RecordingError.audio("Не удалось согласовать формат звука.") }
    let capacity =
      AVAudioFrameCount(
        ceil(Double(buffer.frameLength) * Self.sampleRate / buffer.format.sampleRate))
      + Self.blockFrames
    guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else {
      throw RecordingError.audio("Не удалось выделить аудиобуфер.")
    }
    var inputOffset: AVAudioFrameCount = 0
    var inputError: Error?
    var conversionError: NSError?
    let status = converter.convert(to: output, error: &conversionError) { requestedFrames, state in
      guard inputOffset < buffer.frameLength else {
        state.pointee = .noDataNow
        return nil
      }
      let count = min(requestedFrames, buffer.frameLength - inputOffset)
      do {
        // Конвертер вправе запросить меньше исходного буфера. Передача целого
        // буфера в ответ на такой запрос теряет его хвост и создаёт паузы.
        let chunk = try Self.copy(buffer, offset: inputOffset, frames: count)
        // Тишина на входе не оставляет приглушённую речь в истории ресемплера.
        if !enabled {
          for audio in UnsafeMutableAudioBufferListPointer(chunk.mutableAudioBufferList) {
            if let data = audio.mData { memset(data, 0, Int(audio.mDataByteSize)) }
          }
        }
        inputOffset += count
        state.pointee = .haveData
        return chunk
      } catch {
        inputError = error
        state.pointee = .noDataNow
        return nil
      }
    }
    if let inputError { throw inputError }
    if let conversionError { throw conversionError }
    guard status != .error else { throw RecordingError.audio("Ошибка преобразования звука.") }
    let target = AVAudioFramePosition((seconds * Self.sampleRate).rounded())
    try pad(to: target)
    // Временные метки источников задают положение, а не число пришедших буферов:
    // так пропуски и разная частота устройств не накапливают рассинхронизацию.
    let overlap = max(0, frames - target)
    guard overlap < AVAudioFramePosition(output.frameLength),
      let samples = output.floatChannelData?[0]
    else { return }
    let count = output.frameLength - AVAudioFrameCount(overlap)
    guard let aligned = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: count),
      let destination = aligned.floatChannelData?[0]
    else { throw RecordingError.audio("Не удалось подготовить аудиобуфер.") }
    aligned.frameLength = count
    if enabled {
      destination.update(from: samples.advanced(by: Int(overlap)), count: Int(count))
    } else {
      // История конвертера может содержать хвост предыдущего слышимого буфера.
      destination.initialize(repeating: 0, count: Int(count))
    }
    var maximum: Float = 0
    for index in 0..<Int(count) { maximum = max(maximum, abs(destination[index])) }
    peak = Double(min(1, maximum))
    try file.write(from: aligned)
    frames += AVAudioFramePosition(count)
  }

  func pad(to target: AVAudioFramePosition) throws {
    guard let file else { return }
    while frames < target {
      let count = AVAudioFrameCount(min(AVAudioFramePosition(Self.blockFrames), target - frames))
      guard let silence = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: count),
        let data = silence.floatChannelData?[0]
      else { throw RecordingError.audio("Не удалось подготовить тишину.") }
      silence.frameLength = count
      data.initialize(repeating: 0, count: Int(count))
      try file.write(from: silence)
      frames += AVAudioFramePosition(count)
    }
  }

  func finish(at seconds: Double) throws {
    defer {
      file = nil
      converter = nil
    }
    try pad(to: AVAudioFramePosition((max(0, seconds) * Self.sampleRate).rounded()))
  }

  static func copy(_ source: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
    try copy(source, offset: 0, frames: source.frameLength)
  }

  private static func copy(
    _ source: AVAudioPCMBuffer, offset: AVAudioFrameCount,
    frames: AVAudioFrameCount
  ) throws -> AVAudioPCMBuffer {
    guard source.frameLength > 0, frames > 0,
      let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: frames)
    else {
      throw RecordingError.audio("Не удалось скопировать аудиобуфер.")
    }
    copy.frameLength = frames
    let inputs = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
    let outputs = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
    for (input, output) in zip(inputs, outputs) {
      guard let from = input.mData, let to = output.mData else {
        throw RecordingError.audio("Аудиобуфер не содержит данных.")
      }
      let stride = Int(input.mDataByteSize) / Int(source.frameLength)
      memcpy(to, from.advanced(by: Int(offset) * stride), Int(frames) * stride)
    }
    return copy
  }
}
