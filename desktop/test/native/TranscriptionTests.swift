import AVFoundation

@main struct TranscriptionTests {
  static func require(_ value: Bool, _ message: String) throws {
    if !value { throw RecordingError.audio(message) }
  }

  static func audio(
    at url: URL, sampleRate: Double, channels: AVAudioChannelCount, compressed: Bool = false
  ) throws {
    let format = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels,
      interleaved: false)!
    let buffer = AVAudioPCMBuffer(
      pcmFormat: format, frameCapacity: AVAudioFrameCount(sampleRate * 3.2))!
    buffer.frameLength = buffer.frameCapacity
    for channel in 0..<Int(channels) {
      for index in 0..<Int(buffer.frameLength) {
        buffer.floatChannelData![channel][index] = Float(
          sin(Double(index) * 2 * .pi * 440 / sampleRate) * 0.6)
      }
    }
    let file = try AVAudioFile(
      forWriting: url,
      settings: [
        AVFormatIDKey: compressed ? kAudioFormatMPEG4AAC : kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
      ])
    try file.write(from: buffer)
  }

  @MainActor static func main() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "veles-transcription-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: root) } catch {
        NSLog("Не удалось удалить тестовый каталог: %@", error.localizedDescription)
      }
    }
    for (name, rate, channels, compressed) in [
      ("input.wav", 48_000.0, 1, false), ("input.caf", 44_100.0, 2, false),
      ("input.m4a", 48_000.0, 1, true),
    ] {
      let source = root.appendingPathComponent(name)
      try audio(
        at: source, sampleRate: rate, channels: AVAudioChannelCount(channels),
        compressed: compressed)
      let before = try Data(contentsOf: source)
      let output = root.appendingPathComponent("prepared.wav")
      try TranscriptionAudio.prepare(source: source, destination: output)
      let file = try AVAudioFile(forReading: output)
      try require(
        file.fileFormat.sampleRate == 16_000 && file.fileFormat.channelCount == 1,
        "Неверный формат STT.")
      try require(
        file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int == 16, "STT получил не PCM16.")
      try require(abs(Double(file.length) - 51_200) < 64, "Потерян хвост аудио при преобразовании.")
      let buffer = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
      try file.read(into: buffer)
      let samples = buffer.floatChannelData![0]
      for index in stride(from: 1000, to: Int(buffer.frameLength) - 1000, by: 1000) {
        let energy = (index..<index + 100).reduce(0.0) { $0 + pow(Double(samples[$1]), 2) } / 100
        try require(energy > 0.1, "Преобразование внесло разрывы или потеряло громкость.")
      }
      try require(try Data(contentsOf: source) == before, "Преобразование изменило оригинал.")
    }
    let cancelled = Task {
      try TranscriptionAudio.prepare(
        source: root.appendingPathComponent("input.wav"),
        destination: root.appendingPathComponent("cancelled.wav"))
    }
    cancelled.cancel()
    do {
      try await cancelled.value
      throw RecordingError.audio("Отмена подготовки проигнорирована.")
    } catch is CancellationError {}

    let service = TranscriptionService()
    let serviceRoot = root.appendingPathComponent("service-work")
    try service.configure(root: serviceRoot)
    try await service.prepare(audio: root.appendingPathComponent("input.wav"))
    async let firstCleanup: Void = service.cleanup()
    async let secondCleanup: Void = service.cleanup()
    _ = try await (firstCleanup, secondCleanup)
    try require(
      try FileManager.default.contentsOfDirectory(atPath: serviceRoot.path).isEmpty,
      "Повторная очистка оставила рабочий каталог.")
    try await service.prepare(audio: root.appendingPathComponent("input.m4a"))
    try await service.cleanup()

    let progressFile = root.appendingPathComponent("progress.json")
    try Data("{\"node\":\"diarize_speakers\",\"status\":\"started\"}".utf8).write(to: progressFile)
    try require(try CoreTranscriber.progress(directory: root) == .diarizeSpeakers, "Потеряна стадия диаризации.")
    try Data(repeating: 32, count: 4097).write(to: progressFile)
    var rejectedProgress = false
    do { _ = try CoreTranscriber.progress(directory: root) } catch { rejectedProgress = true }
    try require(rejectedProgress, "Нет ограничения размера события.")
    try FileManager.default.removeItem(at: progressFile)
    let script = root.appendingPathComponent("fake-core")

    let reply = """
      {"text":"Проверка расшифровки.","segments":[
        {"start_seconds":2.75,"end_seconds":3.2,"text":"Проверка расшифровки.","timing":"chunk","attribution":{"kind":"speaker","speaker_id":1}}]}
      """
    try Data("#!/bin/sh\ncat <<'JSON'\n\(reply)\nJSON\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let transcript = try await CoreTranscriber.transcribe(
      audio: root.appendingPathComponent("prepared.wav"), directory: root, executable: script,
      models: root)
    try require(transcript.text == "Проверка расшифровки.", "Нарушен контракт результата Core.")
    try require(
      transcript.segments.count == 1 && transcript.segments[0].startSeconds == 2.75
        && transcript.segments[0].timing == .chunk && transcript.segments[0].attribution.speakerId == 1,
      "Потеряны сегменты и временные метки Core.")
    let overlapping = """
      {"text":"","segments":[{"start_seconds":1,"end_seconds":2,"text":"","timing":"chunk","attribution":{"kind":"overlap"}}]}
      """
    try Data("#!/bin/sh\ncat <<'JSON'\n\(overlapping)\nJSON\n".utf8).write(to: script)
    let mixed = try await CoreTranscriber.transcribe(
      audio: root.appendingPathComponent("prepared.wav"), directory: root, executable: script, models: root)
    try require(mixed.segments.count == 1 && mixed.segments[0].attribution.kind == .overlap,
      "Потеряна одновременная речь без распознанных слов.")
    for reply in [
      "echo broken", "echo failure >&2; exit 1",
      "echo '{\"text\":\"Текст\",\"segments\":[{\"start_seconds\":0,\"end_seconds\":1,\"text\":\"Текст\",\"timing\":\"chunk\",\"attribution\":{\"kind\":\"speaker\",\"speaker_id\":0}}]}'",
      "echo '{\"text\":\"Текст\",\"segments\":[{\"start_seconds\":0,\"end_seconds\":1,\"text\":\"Текст\",\"timing\":\"chunk\",\"attribution\":{\"kind\":\"overlap\",\"speaker_id\":1}}]}'",

      "echo '{\"text\":\"Текст\",\"segments\":[]}'",
      "echo '{\"text\":\"Текст\",\"segments\":[{\"start_seconds\":2,\"end_seconds\":1,\"text\":\"Текст\",\"timing\":\"chunk\"}]}'",
    ] {
      try Data("#!/bin/sh\n\(reply)\n".utf8).write(to: script)
      var rejected = false
      do {
        _ = try await CoreTranscriber.transcribe(
          audio: root, directory: root, executable: script, models: root)
      } catch { rejected = true }
      try require(rejected, "Ошибочный ответ Core выдан за успешную расшифровку.")
    }
    for (count, redirect) in [
      (CoreTranscriber.maximumResultBytes + 1, ""),
      (CoreTranscriber.maximumErrorBytes + 1, ">&2"),
    ] {
      try Data(
        "#!/bin/sh\necho $$ > limit-pid\n/usr/bin/head -c \(count) /dev/zero \(redirect)\nexec /bin/sleep 120\n"
          .utf8
      ).write(to: script)
      let started = ProcessInfo.processInfo.systemUptime
      var rejected = false
      do {
        _ = try await CoreTranscriber.transcribe(
          audio: root, directory: root, executable: script, models: root)
      } catch RecordingError.audio { rejected = true }
      try require(
        rejected && ProcessInfo.processInfo.systemUptime - started < 10,
        "Переполнение вывода не остановило Core до его завершения.")
      let pidText = try String(
        contentsOf: root.appendingPathComponent("limit-pid"), encoding: .utf8)
      let pid = Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines))!
      try require(kill(pid, 0) != 0, "После ограничения вывода остался процесс Core.")
    }
    try Data("#!/bin/sh\necho $$ > pid\nexec /bin/sleep 120\n".utf8).write(to: script)
    let running = Task {
      try await CoreTranscriber.transcribe(
        audio: root, directory: root, executable: script, models: root)
    }
    let deadline = Date().addingTimeInterval(5)
    while !FileManager.default.fileExists(atPath: root.appendingPathComponent("pid").path),
      Date() < deadline
    {
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    running.cancel()
    do {
      _ = try await running.value
      throw RecordingError.audio("Отмена Core проигнорирована.")
    } catch is CancellationError {}
    let pidText = try String(contentsOf: root.appendingPathComponent("pid"), encoding: .utf8)
    let pid = Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines))!
    try require(kill(pid, 0) != 0, "После отмены остался процесс Core.")
    FileHandle.standardOutput.write(
      Data(
        "Native transcription tests passed: WAV, M4A, resampling, continuity, result validation and cancellation.\n"
          .utf8))
  }
}
