import AVFoundation

enum AudioImportFailure: LocalizedError {
  case unsupported, empty, tooLarge, tooLong, noSpace, permission, missing, changed, unreadable,
    failed

  var errorDescription: String? {
    switch self {
    case .unsupported: return "Выберите аудио в формате WAV, MP3, M4A, AAC или FLAC."
    case .empty: return "В выбранном файле нет аудио."
    case .tooLarge: return "Размер аудиофайла превышает 1 ГиБ."
    case .tooLong: return "Длительность аудио превышает два часа."
    case .noSpace: return "Недостаточно свободного места для добавления аудио."
    case .permission:
      return "Нет доступа к аудиофайлу или папке приложения. Проверьте права доступа."
    case .missing: return "Выбранный файл больше недоступен. Выберите его заново."
    case .changed:
      return
        "Файл изменился во время добавления. Дождитесь окончания его записи и повторите попытку."
    case .unreadable: return "Не удалось декодировать аудио в выбранном файле."
    case .failed: return "Не удалось добавить аудио. Повторите попытку."
    }
  }

  static func classify(_ error: Error) -> AudioImportFailure {
    if let failure = error as? AudioImportFailure { return failure }
    let failure = error as NSError
    NSLog("Ошибка импорта аудио: %@ (%ld)", failure.domain, failure.code)
    if failure.domain == NSCocoaErrorDomain {
      switch CocoaError.Code(rawValue: failure.code) {
      case .fileWriteOutOfSpace: return .noSpace
      case .fileReadNoPermission, .fileWriteNoPermission: return .permission
      case .fileReadNoSuchFile, .fileNoSuchFile: return .missing
      default: break
      }
    }
    if failure.domain == NSPOSIXErrorDomain {
      if failure.code == Int(ENOSPC) { return .noSpace }
      if failure.code == Int(EACCES) || failure.code == Int(EPERM) { return .permission }
      if failure.code == Int(ENOENT) { return .missing }
    }
    if let underlying = failure.userInfo[NSUnderlyingErrorKey] as? NSError {
      return classify(underlying)
    }
    if failure.domain == AVFoundationErrorDomain || failure.domain == NSOSStatusErrorDomain
      || failure.domain == "com.apple.coreaudio.avfaudio"
    {
      return .unreadable
    }
    return .failed
  }
}

enum AudioImportFile {
  private static let copyBlockBytes = 1024 * 1024
  private static let maximumNameBytes = 255

  static func prepare(source: URL, root: URL, extensions: Set<String>) throws -> RecordingManifest {
    try Task.checkCancellation()
    let suffix = "." + source.pathExtension.lowercased()
    guard extensions.contains(suffix) else { throw AudioImportFailure.unsupported }
    // URL из панели может содержать закешированные метаданные выбранного файла.
    let before = try FileManager.default.attributesOfItem(atPath: source.path)
    guard before[.type] as? FileAttributeType == .typeRegular,
      let bytes = before[.size] as? NSNumber, let modified = before[.modificationDate] as? Date
    else { throw AudioImportFailure.unreadable }
    let size = bytes.intValue
    guard size > 0 else { throw AudioImportFailure.empty }
    guard size <= TranscriptionAudio.maximumBytes else { throw AudioImportFailure.tooLarge }
    var volume = root
    // URL каталога переиспользуется: прежняя оценка свободного места могла устареть.
    volume.removeCachedResourceValue(forKey: .volumeAvailableCapacityKey)
    let available = try volume.resourceValues(forKeys: [.volumeAvailableCapacityKey])
    if let capacity = available.volumeAvailableCapacity,
      Int64(capacity) <= Int64(size) + Int64(TranscriptionAudio.freeSpaceReserve)
    {
      throw AudioImportFailure.noSpace
    }
    let id = UUID().uuidString.lowercased()
    let folder = root.appendingPathComponent(id, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    do {
      let name = safeName(source: source, suffix: suffix)
      let target = folder.appendingPathComponent(name)
      try copy(source: source, destination: target, expectedBytes: size)
      let after = try FileManager.default.attributesOfItem(atPath: source.path)
      guard (after[.size] as? NSNumber)?.intValue == size,
        after[.modificationDate] as? Date == modified
      else { throw AudioImportFailure.changed }
      let duration = try validate(target)
      try Task.checkCancellation()
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      let recording = RecordingManifest(
        id: id, createdAt: formatter.string(from: Date()),
        durationMs: Int((duration * 1000).rounded()), status: .ready,
        microphoneName: nil, audioFileName: name, origin: .imported)
      try recording.save(in: folder)
      return recording
    } catch {
      do { try FileManager.default.removeItem(at: folder) } catch {
        NSLog(
          "Не удалось удалить незавершённый импорт: %@ (%ld)", (error as NSError).domain,
          (error as NSError).code)
      }
      throw error
    }
  }

  private static func safeName(source: URL, suffix: String) -> String {
    let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
    var stem = source.deletingPathExtension().lastPathComponent.components(separatedBy: forbidden)
      .joined(separator: "_")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    while stem.hasPrefix(".") {
      stem.removeFirst()
      stem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if stem.isEmpty { stem = "Без названия" }
    while (stem + suffix).utf8.count > maximumNameBytes { stem.removeLast() }
    return stem + suffix
  }

  private static func copy(source: URL, destination: URL, expectedBytes: Int) throws {
    let input = try FileHandle(forReadingFrom: source)
    defer {
      do { try input.close() } catch {
        NSLog("Ошибка закрытия исходного аудио: %ld", (error as NSError).code)
      }
    }
    try Data().write(to: destination)
    let output = try FileHandle(forWritingTo: destination)
    do {
      var copied = 0
      while true {
        try Task.checkCancellation()
        guard let block = try input.read(upToCount: copyBlockBytes), !block.isEmpty else { break }
        copied += block.count
        guard copied <= expectedBytes, copied <= TranscriptionAudio.maximumBytes else {
          throw AudioImportFailure.changed
        }
        try output.write(contentsOf: block)
      }
      guard copied == expectedBytes else { throw AudioImportFailure.changed }
      try output.synchronize()
      try output.close()
    } catch {
      do { try output.close() } catch {
        NSLog("Ошибка закрытия копии аудио: %ld", (error as NSError).code)
      }
      throw error
    }
  }

  private static func validate(_ url: URL) throws -> Double {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let rate = file.processingFormat.sampleRate
    guard rate.isFinite, rate > 0, file.length > 0 else { throw AudioImportFailure.empty }
    guard Double(file.length) / rate <= TranscriptionAudio.maximumDuration else {
      throw AudioImportFailure.tooLong
    }
    guard
      let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: TranscriptionAudio.sampleRate, channels: 1, interleaved: false),
      AVAudioConverter(from: file.processingFormat, to: target) != nil,
      let buffer = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AudioTrackWriter.blockFrames)
    else { throw AudioImportFailure.unreadable }
    var frames: Int64 = 0
    while file.framePosition < file.length {
      try Task.checkCancellation()
      try file.read(into: buffer)
      guard buffer.frameLength > 0, let channels = buffer.floatChannelData else {
        throw AudioImportFailure.unreadable
      }
      for channel in 0..<Int(file.processingFormat.channelCount) {
        for frame in 0..<Int(buffer.frameLength) where !channels[channel][frame].isFinite {
          throw AudioImportFailure.unreadable
        }
      }
      frames += Int64(buffer.frameLength)
      guard Double(frames) / rate <= TranscriptionAudio.maximumDuration else {
        throw AudioImportFailure.tooLong
      }
    }
    let duration = Double(frames) / rate
    guard duration > 0 else { throw AudioImportFailure.empty }
    return duration
  }
}
