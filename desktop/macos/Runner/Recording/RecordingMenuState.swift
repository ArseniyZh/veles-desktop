import Foundation

struct RecordingMenuState {
  var ready = false
  var phase = CapturePhase.idle
  var elapsedSeconds = 0
  var systemLevel = 0.0
  var microphoneLevel = 0.0
  var message: String?
  var hasPendingRecording = false

  var canToggle: Bool {
    ready && !hasPendingRecording
      && (phase == .idle || phase == .recording || phase == .failed)
  }

  var actionTitle: String {
    phase == .recording ? "Остановить и сохранить" : "Начать запись"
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
