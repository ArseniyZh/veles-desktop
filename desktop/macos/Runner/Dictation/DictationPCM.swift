import AVFoundation

/// Непрерывный ресемплер одной сессии; используется только на очереди микрофона.
final class DictationPCM {
  static let format = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
  private let converter: AVAudioConverter
  private let source: AVAudioFormat
  private static let tailFrames: AVAudioFrameCount = 4096

  init(source: AVAudioFormat) throws {
    guard source.sampleRate.isFinite, source.sampleRate > 0, source.channelCount > 0,
      let converter = AVAudioConverter(from: source, to: Self.format)
    else { throw RecordingError.audio("Не удалось подготовить звук микрофона.") }
    self.source = source
    self.converter = converter
    converter.downmix = true
  }

  func append(_ buffer: AVAudioPCMBuffer) throws -> Data {
    guard buffer.format == source, buffer.frameLength > 0 else {
      throw RecordingError.audio("Формат микрофона изменился. Запустите диктовку снова.")
    }
    let capacity =
      AVAudioFrameCount(
        ceil(Double(buffer.frameLength) * Self.format.sampleRate / source.sampleRate))
      + Self.tailFrames
    var offset: AVAudioFrameCount = 0
    var inputFailure: Error?
    let data = try convert(capacity: capacity) { requested, state in
      guard offset < buffer.frameLength else {
        state.pointee = .noDataNow
        return nil
      }
      do {
        let count = min(requested, buffer.frameLength - offset)
        let chunk = try AudioTrackWriter.copy(buffer, offset: offset, frames: count)
        offset += count
        state.pointee = .haveData
        return chunk
      } catch {
        inputFailure = error
        state.pointee = .noDataNow
        return nil
      }
    }
    if let inputFailure { throw inputFailure }
    guard offset == buffer.frameLength else { throw DictationFailure.overloaded }
    return data
  }

  func finish() throws -> Data {
    try convert(capacity: Self.tailFrames) { _, state in
      state.pointee = .endOfStream
      return nil
    }
  }

  private func convert(
    capacity: AVAudioFrameCount, input: AVAudioConverterInputBlock
  ) throws -> Data {
    guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else {
      throw RecordingError.audio("Не удалось подготовить аудиобуфер диктовки.")
    }
    var failure: NSError?
    let status = converter.convert(to: output, error: &failure, withInputFrom: input)
    if let failure { throw failure }
    guard status != .error else { throw DictationFailure.engine }
    guard output.frameLength > 0 else { return Data() }
    guard let samples = output.int16ChannelData?[0] else { throw DictationFailure.engine }
    return Data(bytes: samples, count: Int(output.frameLength) * MemoryLayout<Int16>.size)
  }
}
