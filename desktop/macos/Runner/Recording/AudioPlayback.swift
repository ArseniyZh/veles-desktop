import AVFoundation
import Foundation

enum PlaybackPhase: String { case idle, preparing, paused, playing, seeking, ended, failed }

struct PlaybackState {
  let recordingID: String?
  let phase: PlaybackPhase
  let positionMs: Int
  let durationMs: Int
  let revision: Int
  let volume: Float
  let speed: Float
  let error: String?

  var channelValue: [String: Any] {
    var result: [String: Any] = [
      "phase": phase.rawValue, "positionMs": positionMs,
      "durationMs": durationMs, "revision": revision, "volume": volume, "speed": speed,
    ]
    if let recordingID { result["recordingId"] = recordingID }
    if let error { result["error"] = error }
    return result
  }
}

@MainActor
final class AudioPlayback: NSObject, AVAudioPlayerDelegate {
  private static let supportedSpeeds: [Float] = [0.5, 1, 1.5, 2]
  private var player: AVAudioPlayer?
  private var recordingID: String?
  private var url: URL?
  private var phase = PlaybackPhase.idle
  private var revision = 0
  private var failure: String?
  private var positions: [String: Double] = [:]
  private var volume: Float = 1
  private var speed: Float = 1

  var state: PlaybackState {
    if phase == .playing, player?.isPlaying == false {
      phase = .paused
      revision += 1
    }
    return PlaybackState(
      recordingID: recordingID, phase: phase,
      positionMs: phase == .ended ? durationMs : Int(((player?.currentTime ?? 0) * 1000).rounded()),
      durationMs: durationMs, revision: revision, volume: volume, speed: speed, error: failure)
  }

  private var durationMs: Int { Int(((player?.duration ?? 0) * 1000).rounded()) }

  func load(id: String, url: URL) throws -> PlaybackState {
    if id == recordingID, url == self.url, player != nil, phase != .failed { return state }
    pause()
    if let recordingID, let player {
      positions[recordingID] = phase == .ended ? player.duration : player.currentTime
    }
    player = nil
    recordingID = id
    self.url = url
    failure = nil
    phase = .preparing
    revision += 1
    do {
      let audio = try AVAudioPlayer(contentsOf: url)
      audio.enableRate = true
      audio.rate = speed
      audio.volume = volume
      guard audio.duration.isFinite, audio.duration > 0, audio.prepareToPlay() else {
        throw RecordingError.audio("Не удалось подготовить аудиофайл.")
      }
      audio.delegate = self
      audio.currentTime = min(audio.duration, positions[id] ?? 0)
      player = audio
      phase = audio.currentTime >= audio.duration ? .ended : .paused
      return state
    } catch {
      failure = error.localizedDescription
      phase = .failed
      throw error
    }
  }

  func play(id: String) throws -> PlaybackState {
    let audio = try requirePlayer(id: id)
    if phase == .ended { audio.currentTime = 0 }
    guard audio.play() else { throw RecordingError.audio("Не удалось воспроизвести запись.") }
    phase = .playing
    failure = nil
    revision += 1
    return state
  }

  @discardableResult
  func pause() -> PlaybackState {
    player?.pause()
    if phase == .playing {
      phase = .paused
      revision += 1
    }
    return state
  }

  func seek(id: String, positionMs: Int) throws -> PlaybackState {
    let audio = try requirePlayer(id: id)
    let wasPlaying = phase == .playing
    let target =
      positionMs >= durationMs
      ? audio.duration : min(audio.duration, max(0, Double(positionMs) / 1000))
    audio.currentTime = target
    phase = target >= audio.duration ? .ended : wasPlaying ? .playing : .paused
    if phase == .ended { audio.pause() }
    revision += 1
    return state
  }

  func close() {
    player?.stop()
    player = nil
    phase = .idle
    recordingID = nil
    revision += 1
  }

  func setOptions(volume: Float, speed: Float) throws -> PlaybackState {
    guard volume.isFinite, (0...1).contains(volume), Self.supportedSpeeds.contains(speed) else {
      throw RecordingError.audio("Недопустимая громкость или скорость воспроизведения.")
    }
    self.volume = volume
    self.speed = speed
    player?.volume = volume
    player?.rate = speed
    revision += 1
    return state
  }

  private func requirePlayer(id: String) throws -> AVAudioPlayer {
    guard recordingID == id, let player, phase != .failed else {
      throw RecordingError.audio("Выбранная запись ещё не подготовлена.")
    }
    return player
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor [weak self] in
      guard let self, self.player === player else { return }
      self.phase = flag ? .ended : .failed
      self.failure = flag ? nil : "Воспроизведение завершилось с ошибкой."
      self.revision += 1
    }
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    let message = error?.localizedDescription ?? "Не удалось прочитать аудиофайл."
    Task { @MainActor [weak self] in
      guard let self, self.player === player else { return }
      self.failure = message
      self.phase = .failed
      self.revision += 1
    }
  }
}
