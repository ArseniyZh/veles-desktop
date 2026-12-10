import AVFoundation
import Foundation

private struct WaveformSource: Codable, Equatable, Sendable {
  let bytes: UInt64
  let modified: Date
  let fileNumber: UInt64

  init(url: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let bytes = attributes[.size] as? NSNumber,
      let modified = attributes[.modificationDate] as? Date,
      let number = attributes[.systemFileNumber] as? NSNumber
    else { throw RecordingError.invalidSession }
    self.bytes = bytes.uint64Value
    self.modified = modified
    fileNumber = number.uint64Value
  }
}

struct WaveformEnvelope: Codable, Sendable {
  static let currentVersion = 1
  static let intervalMs = 50
  let version: Int
  private let source: WaveformSource
  let durationMs: Int
  let peaks: [Float]
  let rms: [Float]

  fileprivate init(source: WaveformSource, durationMs: Int, peaks: [Float], rms: [Float]) {
    version = Self.currentVersion
    self.source = source
    self.durationMs = durationMs
    self.peaks = peaks
    self.rms = rms
  }

  fileprivate func matches(_ source: WaveformSource) -> Bool {
    version == Self.currentVersion && self.source == source && durationMs > 0 && !peaks.isEmpty
      && peaks.count == rms.count
      && abs(peaks.count - (durationMs + Self.intervalMs - 1) / Self.intervalMs) <= 1
      && zip(peaks, rms).allSatisfy {
        $0.isFinite && $1.isFinite && $0 >= 0 && $0 <= 1 && $1 >= 0 && $1 <= 1
      }
  }

  var channelValue: [String: Any] {
    ["durationMs": durationMs, "intervalMs": Self.intervalMs, "peaks": peaks, "rms": rms]
  }
}

// Флаг разделяется между MainActor и единственной очередью анализа.
private final class WaveformCancellation: @unchecked Sendable {
  private let lock = NSLock()
  private var cancelled = false
  func cancel() { lock.withLock { cancelled = true } }
  func check() throws { if lock.withLock({ cancelled }) { throw CancellationError() } }
}

@MainActor
final class WaveformExtractor {
  private let queue = DispatchQueue(
    label: "io.github.velesui.waveform", qos: .utility,
    autoreleaseFrequency: .workItem)
  private var cancellation: WaveformCancellation?
  private var cache: URL?

  func configure(cache: URL) { self.cache = cache }
  func cancel() { cancellation?.cancel() }

  func forget(id: String) async throws {
    guard UUID(uuidString: id) != nil, let cache else { throw RecordingError.invalidSession }
    let destination = cache.appendingPathComponent(id).appendingPathExtension("json")
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      // Очередь завершает предшествующий анализ до удаления его кэша.
      queue.async {
        do {
          if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
          }
          continuation.resume()
        } catch { continuation.resume(throwing: error) }
      }
    }
  }

  func extract(id: String, audio: URL) async throws -> WaveformEnvelope {
    guard UUID(uuidString: id) != nil, let cache else { throw RecordingError.invalidSession }
    cancel()
    let token = WaveformCancellation()
    cancellation = token
    let destination = cache.appendingPathComponent(id).appendingPathExtension("json")
    return try await withCheckedThrowingContinuation { continuation in
      queue.async {
        do {
          continuation.resume(
            returning: try Self.read(audio: audio, cache: destination, token: token))
        } catch { continuation.resume(throwing: error) }
      }
    }
  }

  nonisolated private static func read(
    audio: URL, cache: URL,
    token: WaveformCancellation
  ) throws -> WaveformEnvelope {
    try token.check()
    let source = try WaveformSource(url: audio)
    if FileManager.default.fileExists(atPath: cache.path) {
      do {
        let saved = try JSONDecoder().decode(WaveformEnvelope.self, from: Data(contentsOf: cache))
        if saved.matches(source) {
          try token.check()
          return saved
        }
      } catch is DecodingError {
        // Производный кэш может быть удалён или повреждён; пересчитываем его из аудио.
      } catch let error as CocoaError {
        if error.code != .fileReadNoSuchFile {
          NSLog("Кэш звуковой дорожки не прочитан: %@", error.localizedDescription)
        }
      }
    }
    let file = try AVAudioFile(forReading: audio)
    let format = file.processingFormat
    guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0,
      file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)
    else {
      throw RecordingError.audio("Не удалось прочитать звук для построения дорожки.")
    }
    let framesPerBin = max(
      1, Int((format.sampleRate * Double(WaveformEnvelope.intervalMs) / 1000).rounded()))
    var peaks: [Float] = []
    var rms: [Float] = []
    var count = 0
    var peak: Float = 0
    var sum = 0.0
    while file.framePosition < file.length {
      try token.check()
      try file.read(into: buffer)
      guard buffer.frameLength > 0, let channels = buffer.floatChannelData else {
        throw RecordingError.audio("Файл содержит недоступные аудиоданные.")
      }
      for frame in 0..<Int(buffer.frameLength) {
        for channel in 0..<Int(format.channelCount) {
          let value = channels[channel][frame]
          guard value.isFinite else { throw RecordingError.audio("Некорректный отсчёт аудио.") }
          peak = max(peak, abs(value))
          sum += Double(value) * Double(value)
        }
        count += 1
        if count == framesPerBin {
          peaks.append(min(1, peak))
          rms.append(Float(min(1, sqrt(sum / Double(count * Int(format.channelCount))))))
          count = 0
          peak = 0
          sum = 0
        }
      }
    }
    if count > 0 {
      peaks.append(min(1, peak))
      rms.append(Float(min(1, sqrt(sum / Double(count * Int(format.channelCount))))))
    }
    try token.check()
    guard try WaveformSource(url: audio) == source else {
      throw RecordingError.audio("Аудиофайл изменился во время подготовки дорожки.")
    }
    let envelope = WaveformEnvelope(
      source: source,
      durationMs: Int((Double(file.length) / format.sampleRate * 1000).rounded()), peaks: peaks,
      rms: rms)
    do {
      try FileManager.default.createDirectory(
        at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(envelope).write(to: cache, options: .atomic)
    } catch { NSLog("Кэш звуковой дорожки недоступен: %@", error.localizedDescription) }
    return envelope
  }
}
