import Cocoa

private struct MenuTestFailure: LocalizedError {
  let errorDescription: String?
}

@main
struct RecordingMenuTests {
  static func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw MenuTestFailure(errorDescription: message) }
  }

  @MainActor
  static func main() {
    _ = NSApplication.shared
    do {
      try states()
      try actions()
      try layout()
      try icons()
      try levels()
      NSLog("Проверки меню пройдены: состояния, команды, размеры, иконки и шкала звука.")
    } catch {
      NSLog("Проверки меню завершились ошибкой: %@", error.localizedDescription)
      exit(EXIT_FAILURE)
    }
  }

  @MainActor
  private static func states() throws {
    var state = RecordingMenuState()
    try require(!state.canToggle, "Меню разрешает запись до инициализации хранилища.")
    state.ready = true
    for phase in [CapturePhase.idle, .failed, .recording] {
      state.phase = phase
      try require(state.canToggle, "Рабочее состояние блокирует основное действие.")
    }
    for phase in [CapturePhase.preparing, .finalizing] {
      state.phase = phase
      try require(!state.canToggle, "Меню допускает повторную команду при переходе состояния.")
    }
    state.phase = .idle
    state.hasPendingRecording = true
    try require(!state.canToggle, "Меню разрешает новую запись до публикации предыдущей.")
    state.elapsedSeconds = 3661
    try require(state.elapsed == "61:01", "Таймер обрывается после часа записи.")
    state.elapsedSeconds = -1
    try require(state.elapsed == "00:00", "Таймер показывает отрицательное время.")
    state.phase = .recording
    state.message = "Имя микрофона"
    try require(state.warning == nil, "Имя микрофона ошибочно отображается как предупреждение.")
    state.phase = .failed
    try require(state.warning == state.message, "Ошибка записи потеряна в меню.")
  }

  @MainActor
  private static func actions() throws {
    let panel = RecordingMenu()
    var toggles = 0
    var libraries = 0
    var quits = 0
    var openings = 0
    panel.onToggle = { toggles += 1 }
    panel.onLibrary = { libraries += 1 }
    panel.onQuit = { quits += 1 }
    panel.onOpen = { openings += 1 }
    panel.menuWillOpen(panel.menu)
    try require(openings == 1, "Открытие меню не запрашивает актуальное состояние.")
    try require(
      panel.menu.items.contains { $0.view === panel.header && !$0.isEnabled },
      "Информационная шапка меню доступна как команда.")
    panel.update(RecordingMenuState(ready: true))
    try activate("Начать запись", in: panel.menu)
    try activate("Все записи", in: panel.menu)
    try activate("Завершить Veles", in: panel.menu)
    try require(
      toggles == 1 && libraries == 1 && quits == 1, "Команды меню потеряны или дублируются.")
    panel.update(RecordingMenuState(ready: true, phase: .preparing))
    try activate("Начать запись", in: panel.menu)
    try require(toggles == 1, "Неактивный пункт запускает запись повторно.")
    panel.update(RecordingMenuState(ready: true, phase: .recording))
    try require(
      panel.menu.item(withTitle: "Остановить и сохранить")?.isEnabled == true,
      "Во время записи пункт меню предлагает новый запуск.")
    try require(!panel.menu.autoenablesItems, "AppKit может переопределить блокировку команды.")
  }

  @MainActor
  private static func activate(_ title: String, in menu: NSMenu) throws {
    let index = menu.indexOfItem(withTitle: title)
    try require(index >= 0, "В меню отсутствует команда «\(title)».")
    menu.performActionForItem(at: index)
  }

  @MainActor
  private static func layout() throws {
    let header = RecordingMenuHeader()
    header.update(RecordingMenuState(ready: true))
    let idleHeight = header.frame.height
    try require(header.frame.width == 272 && idleHeight < 160, "Блок статуса не стал компактным.")
    header.update(RecordingMenuState(ready: true, phase: .recording))
    try require(
      header.frame.height > idleHeight, "Скрытие готовности убрало статус активной записи.")
    header.update(
      RecordingMenuState(
        ready: true, phase: .failed,
        message: String(
          repeating: "Проверьте доступ Veles к микрофону в настройках macOS. ", count: 4)))
    try require(header.frame.height > idleHeight, "Длинная ошибка обрезается вместо переноса.")
    header.update(RecordingMenuState(ready: true))
    try require(header.frame.height == idleHeight, "После ошибки остаётся пустая область.")
  }

  @MainActor
  private static func icons() throws {
    guard let dark = NSAppearance(named: .darkAqua), let light = NSAppearance(named: .aqua) else {
      throw MenuTestFailure(errorDescription: "Системные оформления недоступны.")
    }
    try require(
      RecordingStatusIcon.kind(phase: .idle, appearance: dark) == .idleLight,
      "Тёмная строка меню получает тёмную иконку.")
    try require(
      RecordingStatusIcon.kind(phase: .idle, appearance: light) == .idleDark,
      "Светлая строка меню получает светлую иконку.")
    for appearance in [dark, light] {
      try require(
        RecordingStatusIcon.kind(phase: .recording, appearance: appearance) == .recording,
        "Цвет записи зависит от темы.")
      for phase in [CapturePhase.preparing, .finalizing, .failed] {
        try require(
          RecordingStatusIcon.kind(phase: phase, appearance: appearance) != .recording,
          "Иконка сообщает о захвате после остановки или до его начала.")
      }
    }
    for kind in RecordingStatusIcon.Kind.allCases {
      try require(
        NSImage(named: NSImage.Name(kind.rawValue)) != nil, "В bundle отсутствует \(kind.rawValue)."
      )
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    defer { NSStatusBar.system.removeStatusItem(item) }
    guard let button = item.button else {
      throw MenuTestFailure(errorDescription: "Не создана кнопка строки меню.")
    }
    let icon = RecordingStatusIcon()
    icon.update(button: button, state: RecordingMenuState(ready: true, phase: .recording))
    try require(button.image?.isTemplate == false, "macOS переокрашивает красную иконку.")
    try require(button.title.isEmpty, "Таймер по-прежнему занимает место в строке меню.")
    guard let data = button.image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data)
    else {
      throw MenuTestFailure(errorDescription: "Красная иконка не декодируется.")
    }
    var checkedPixel = false
    for y in 0..<bitmap.pixelsHigh {
      for x in 0..<bitmap.pixelsWide {
        // colorAt возвращает исходные компоненты bitmap; повторная конвертация меняет их.
        if let pixel = bitmap.colorAt(x: x, y: y),
          pixel.alphaComponent > 0.95
        {
          try require(
            abs(pixel.redComponent - 229.0 / 255) < 0.01
              && abs(pixel.greenComponent - 72.0 / 255) < 0.01
              && abs(pixel.blueComponent - 77.0 / 255) < 0.01,
            "Иконка записи потеряла цвет #E5484D: \(pixel).")
          checkedPixel = true
        }
      }
    }
    try require(checkedPixel, "Иконка записи полностью прозрачна.")
    icon.update(button: button, state: RecordingMenuState(ready: true))
    try require(button.image?.isTemplate == true, "Неактивная иконка не адаптируется к выделению.")
  }

  private static func levels() throws {
    for amplitude in [Double.nan, .infinity, -1, 0] {
      try require(
        RecordingAudioLevel.normalized(amplitude) == 0,
        "Некорректный уровень создаёт ложный сигнал.")
    }
    try require(RecordingAudioLevel.normalized(2) == 1, "Пик выходит за границы индикатора.")
    try require(
      abs(RecordingAudioLevel.normalized(0.1) - 2.0 / 3) < 0.0001,
      "Индикатор не соответствует общей шкале −60…0 dBFS.")
  }
}
