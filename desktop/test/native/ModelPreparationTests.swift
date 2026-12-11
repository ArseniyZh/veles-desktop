import Foundation

@main struct ModelPreparationTests {
  static func require(_ value: Bool, _ message: String) throws {
    if !value { throw RecordingError.audio(message) }
  }
  static func fixture(_ root: URL, body: String) throws -> URL {
    let path = root.appendingPathComponent("core-fixture")
    try ("#!/bin/sh\nset -eu\n" + body).write(to: path, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
    return path
  }
  @MainActor static func main() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "veles-model-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: root) } catch {
        NSLog("Не удалось удалить тестовый каталог: %@", error.localizedDescription)
      }
    }
    let models = root.appendingPathComponent("models")
    let service = ModelPreparationService()
    let executable = try fixture(
      root,
      body: """
        test "$VELES_MODELS_DIR" = '\(models.path)'
        echo '{"phase":"required","completed_bytes":0,"total_bytes":100,"models":[{"id":"gigaam-v3-e2e-rnnt","bytes":100,"source_url":"https://huggingface.co/istupakov/gigaam-v3-onnx"}]}'
        """)
    let missing = try await service.run(.check, executable: executable, models: models)
    try require(missing.phase == .required && !service.ready, "Пустой кеш ошибочно готов.")
    _ = try fixture(
      root,
      body: """
        echo '{"phase":"downloading","completed_bytes":40,"total_bytes":100,"models":[{"id":"gigaam-v3-e2e-rnnt","bytes":100,"source_url":"https://huggingface.co/istupakov/gigaam-v3-onnx"}]}' > "$3"
        echo $$ > "$VELES_MODELS_DIR"
        pwd > "$VELES_MODELS_DIR.work"
        exec /bin/sleep 60
        """)
    let download = Task { try await service.run(.prepare, executable: executable, models: models) }
    let deadline = ProcessInfo.processInfo.systemUptime + 3
    while try service.progress() == nil && ProcessInfo.processInfo.systemUptime < deadline {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    try require(try service.progress()?.completedBytes == 40, "Прогресс Core не передан.")
    var duplicateRejected = false
    do {
      _ = try await service.run(.check, executable: executable, models: models)
    } catch RecordingError.audio(_) { duplicateRejected = true }
    try require(duplicateRejected, "Параллельная подготовка разрешена.")
    let pidText = try String(contentsOf: models, encoding: .utf8).trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard let pid = Int32(pidText) else { throw RecordingError.invalidSession }
    await service.cancel()
    var cancelled = false
    do {
      _ = try await download.value
    } catch is CancellationError { cancelled = true }
    try require(cancelled, "Отмена подготовки проигнорирована.")
    let workPath = try String(contentsOf: models.appendingPathExtension("work"), encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    try require(
      !FileManager.default.fileExists(atPath: workPath), "Отмена оставила временные файлы.")
    let progressAfterCancel = try service.progress()
    try require(kill(pid, 0) != 0 && errno == ESRCH, "После отмены остался Core.")
    try require(!service.ready && progressAfterCancel == nil, "Отмена оставила ложную готовность.")
    _ = try fixture(
      root,
      body:
        "echo '{\"phase\":\"ready\",\"completed_bytes\":100,\"total_bytes\":100,\"models\":[{\"id\":\"gigaam-v3-e2e-rnnt\",\"bytes\":100,\"source_url\":\"https://huggingface.co/istupakov/gigaam-v3-onnx\"}]}'"
    )
    _ = try await service.run(.prepare, executable: executable, models: models)
    try require(service.ready, "Готовый комплект не принят.")
    for payload in [
      "{\"phase\":\"ready\",\"completed_bytes\":99,\"total_bytes\":100,\"models\":[{\"id\":\"gigaam-v3-e2e-rnnt\",\"bytes\":100,\"source_url\":\"https://huggingface.co/istupakov/gigaam-v3-onnx\"}]}",
      "{\"phase\":\"unknown\",\"completed_bytes\":0,\"total_bytes\":100,\"models\":[{\"id\":\"gigaam-v3-e2e-rnnt\",\"bytes\":100,\"source_url\":\"https://huggingface.co/istupakov/gigaam-v3-onnx\"}]}",
      "{\"phase\":\"required\",\"completed_bytes\":-1,\"total_bytes\":100,\"models\":[{\"id\":\"gigaam-v3-e2e-rnnt\",\"bytes\":100,\"source_url\":\"https://huggingface.co/istupakov/gigaam-v3-onnx\"}]}",
    ] {
      _ = try fixture(root, body: "echo '\(payload)'")
      var invalidRejected = false
      do {
        _ = try await service.run(.check, executable: executable, models: models)
      } catch is DecodingError { invalidRejected = true } catch ModelPreparationFailure
        .invalidResponse
      {
        invalidRejected = true
      }
      try require(invalidRejected && !service.ready, "Некорректный результат открыл приложение.")
    }
    _ = try fixture(root, body: "exit 1")
    var failureReported = false
    do {
      _ = try await service.run(.prepare, executable: executable, models: models)
    } catch ModelPreparationFailure.unknown { failureReported = true }
    try require(failureReported && !service.ready, "Ошибка подготовки скрыта.")
    for (status, expected) in [
      (20, ModelPreparationFailure.network), (21, .timeout), (22, .diskFull),
      (23, .permissionDenied), (24, .serverUnavailable), (25, .accessDenied), (26, .notFound),
      (27, .rateLimited), (28, .integrity),
    ] {
      _ = try fixture(root, body: "echo 'Traceback: private details' >&2\nexit \(status)")
      var actual: ModelPreparationFailure?
      do { _ = try await service.run(.prepare, executable: executable, models: models) } catch let
        failure as ModelPreparationFailure
      { actual = failure }
      try require(actual == expected, "Потерян код причины отказа \(status).")
    }
    _ = try fixture(root, body: "echo '{\"error\":\"network\"}'\nexit 1")
    var structured: ModelPreparationFailure?
    do { _ = try await service.run(.prepare, executable: executable, models: models) } catch let
      failure as ModelPreparationFailure
    { structured = failure }
    try require(structured == .network, "Не прочитана структурированная причина ошибки.")
    try require(
      ModelPreparationFailure.classify(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)))
        == .diskFull, "Потеряна ошибка локального диска.")
    try require(
      !ModelDownload.validSource(URL(fileURLWithPath: "/tmp/model")),
      "Источник допускает локальные файлы.")
    let wrappedDiskError = NSError(
      domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
      userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
    try require(
      ModelPreparationFailure.classify(wrappedDiskError) == .diskFull,
      "Вложенная ошибка заполненного диска потеряла причину.")
    _ = try fixture(root, body: "printf '\\377' >&2\nexit 22")
    var failureWithInvalidDiagnostic: ModelPreparationFailure?
    do { _ = try await service.run(.prepare, executable: executable, models: models) } catch let
      failure as ModelPreparationFailure
    { failureWithInvalidDiagnostic = failure }
    try require(
      failureWithInvalidDiagnostic == .diskFull,
      "Не-UTF8 диагностика скрыла код заполненного диска.")
    NSLog(
      "Проверки подготовки моделей пройдены: проверка, прогресс, повторы, отмена и завершение Core."
    )
  }
}
