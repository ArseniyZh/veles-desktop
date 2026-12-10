import AVFoundation

struct RecordingMix {
  let durationMs: Int
  let warning: String?
}

final class RecordingMixer {
  static func mix(directory: URL) async throws -> RecordingMix {
    let composition = AVMutableComposition()
    var inputs: [AVMutableAudioMixInputParameters] = []
    var warnings: [String] = []
    var duration = CMTime.zero
    for name in [RecordingManifest.systemFile, RecordingManifest.microphoneFile] {
      let url = directory.appendingPathComponent(name)
      do {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let length = try await asset.load(.duration)
        guard let source = tracks.first, length.seconds.isFinite, length.seconds > 0,
          let target = composition.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw RecordingError.audio("Дорожка не содержит звука.") }
        try target.insertTimeRange(
          CMTimeRange(start: .zero, duration: length), of: source, at: .zero)
        let parameters = AVMutableAudioMixInputParameters(track: target)
        // Запас по уровню исключает перегрузку при одновременной речи двух сторон.
        parameters.setVolume(0.5, at: .zero)
        inputs.append(parameters)
        duration = CMTimeMaximum(duration, length)
      } catch { warnings.append("\(name): \(error.localizedDescription)") }
    }
    guard !inputs.isEmpty,
      let export = AVAssetExportSession(
        asset: composition, presetName: AVAssetExportPresetAppleM4A)
    else {
      throw RecordingError.audio(
        "Нет доступного звука. Исходные дорожки сохранены. " + warnings.joined(separator: " "))
    }
    let output = directory.appendingPathComponent(RecordingManifest.mixedFile)
    let temporary = directory.appendingPathComponent(".mix-\(UUID().uuidString).m4a")
    defer {
      if FileManager.default.fileExists(atPath: temporary.path) {
        do { try FileManager.default.removeItem(at: temporary) } catch {
          NSLog("Не удалось удалить временный файл сведения: %@", error.localizedDescription)
        }
      }
    }
    let audioMix = AVMutableAudioMix()
    audioMix.inputParameters = inputs
    export.audioMix = audioMix
    if #available(macOS 15.0, *) {
      try await export.export(to: temporary, as: .m4a)
    } else {
      export.outputURL = temporary
      export.outputFileType = .m4a
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        export.exportAsynchronously { continuation.resume() }
      }
      guard export.status == .completed else {
        throw export.error
          ?? RecordingError.audio("Не удалось собрать общий аудиофайл. Дорожки сохранены.")
      }
    }
    // Повторное восстановление не должно удалять предыдущий пригодный M4A до успеха.
    guard rename(temporary.path, output.path) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    return RecordingMix(
      durationMs: Int((duration.seconds * 1000).rounded()),
      warning: warnings.isEmpty ? nil : warnings.joined(separator: " "))
  }
}
