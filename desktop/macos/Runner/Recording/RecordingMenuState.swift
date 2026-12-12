import Foundation

struct RecordingMenuState {
  var ready = false
  var phase = CapturePhase.idle
  var elapsedSeconds = 0
  var systemLevel = 0.0
  var microphoneLevel = 0.0
  var message: String?
  var hasPendingRecording = false
  var systemEnabled = true
  var microphoneEnabled = true
  var dictationEnabled = false
  var dictationReady = false
  var dictationActive = false
  var dictationFinishing = false

  var canToggleDictation: Bool {
    dictationEnabled && !dictationFinishing && (dictationActive || dictationReady)
  }

  var dictationActionTitle: String {
    if dictationFinishing { return "Завершение диктовки…" }
    return dictationActive ? "Остановить диктовку" : "Начать диктовку"
  }

  var sourcesMuted: Bool { !systemEnabled && !microphoneEnabled }

  var canToggle: Bool {
    ready && !hasPendingRecording
      && (phase == .idle || phase == .recording || phase == .failed)
  }

  var actionTitle: String {
    guard ready else { return "Подготовка…" }
    if hasPendingRecording { return "Сохранение…" }
    switch phase {
    case .idle, .failed: return "Начать запись"
    case .preparing: return "Подготовка…"
    case .recording: return "Остановить запись"
    case .finalizing: return "Сохранение…"
    }
  }

  var status: String {
    guard ready else { return "Подготовка…" }
    switch phase {
    case .idle: return hasPendingRecording ? "Добавляем в библиотеку…" : "Готово к записи"
    case .preparing: return "Подготовка записи…"
    case .recording: return "Идёт запись"
    case .finalizing: return "Сохраняем запись…"
    case .failed: return "Не удалось записать звук"
    }
  }

  var elapsed: String {
    let seconds = max(0, elapsedSeconds)
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }

  var warning: String? {
    phase == .failed || phase == .idle ? message : nil
  }
}
