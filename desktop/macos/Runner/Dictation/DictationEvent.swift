import Foundation

enum DictationFailure: LocalizedError {
  case invalidResponse, overloaded, engine, timeout, inputPermission, microphonePermission
  case microphoneUnavailable
  case unavailable, targetChanged, secureInput, modifiersHeld
  case modelsRequired, recordingBusy, importBusy, transcriptionBusy, dictationBusy

  var errorDescription: String? {
    switch self {
    case .invalidResponse: return "Не удалось прочитать результат диктовки. Повторите попытку."
    case .overloaded: return "Распознавание не успевает за микрофоном. Диктовка остановлена."
    case .engine: return "Не удалось распознать речь. Повторите попытку."
    case .timeout: return "Обработка диктовки заняла слишком много времени. Повторите попытку."
    case .inputPermission: return "Разрешите Veles управлять вводом в настройках macOS."
    case .microphonePermission: return "Разрешите Veles доступ к микрофону в настройках macOS."
    case .microphoneUnavailable:
      return "Микрофон недоступен. Проверьте подключение и повторите диктовку."
    case .unavailable: return "Диктовка сейчас недоступна. Повторите попытку после запуска Veles."
    case .modelsRequired: return "Сначала завершите подготовку моделей в Veles."
    case .recordingBusy: return "Сначала остановите запись и дождитесь её сохранения."
    case .importBusy: return "Дождитесь завершения добавления аудио."
    case .transcriptionBusy: return "Дождитесь завершения расшифровки записи."
    case .dictationBusy: return "Сначала остановите диктовку."
    case .targetChanged:
      return
        "Диктовка остановлена: выбрано другое приложение. Распознанный текст можно скопировать."
    case .secureInput: return "Защищённый ввод включён. Диктовка в это поле недоступна."
    case .modifiersHeld:
      return "Отпустите Command, Control, Option и Shift. Распознанный текст можно скопировать."
    }
  }
}

struct DictationEvent: Decodable, Sendable {
  enum Kind: String, Decodable { case ready, started, partial, final, ended, failed }
  enum Status: String, Decodable { case completed, cancelled }
  struct Segment: Decodable, Sendable { let text: String }
  let kind: Kind
  let sessionId: UUID?
  let utteranceId: UInt64?
  let revision: UInt64?
  let segment: Segment?
  let status: Status?
}

/// Подтверждённая фраза выводится один раз; события другой сессии отклоняются.
struct DictationTranscript {
  private(set) var session: UUID?
  private(set) var nextUtterance: UInt64 = 0
  private var lastRevision: UInt64 = 0
  private(set) var text = ""
  private(set) var preview = ""
  private(set) var ended = false
  static let maximumCharacters = 128_000

  mutating func receive(_ event: DictationEvent) throws -> String? {
    guard !ended else { throw DictationFailure.invalidResponse }
    if event.kind == .started {
      guard session == nil, let id = event.sessionId else { throw DictationFailure.invalidResponse }
      session = id
      return nil
    }
    guard event.sessionId == session else { throw DictationFailure.invalidResponse }
    switch event.kind {
    case .ready, .started: throw DictationFailure.invalidResponse
    case .failed: throw DictationFailure.engine
    case .ended:
      guard event.status == .completed else { throw DictationFailure.engine }
      ended = true
      preview = ""
      return nil
    case .partial, .final:
      guard let id = event.utteranceId, let revision = event.revision, revision > 0,
        let segment = event.segment, segment.text.count <= Self.maximumCharacters
      else { throw DictationFailure.invalidResponse }
      if id < nextUtterance { return nil }
      guard id == nextUtterance else { throw DictationFailure.invalidResponse }
      if revision <= lastRevision { return nil }
      lastRevision = revision
      let phrase = segment.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      preview = phrase
      guard event.kind == .final else { return nil }
      nextUtterance += 1
      lastRevision = 0
      preview = ""
      guard !phrase.isEmpty else { return nil }
      let addition = (text.isEmpty ? "" : " ") + phrase
      guard text.count + addition.count <= Self.maximumCharacters else {
        throw DictationFailure.overloaded
      }
      text += addition
      return addition
    }
  }
}
