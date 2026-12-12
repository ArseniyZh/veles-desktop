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
      try dictation()
      try layout()
      try icons()
      try levels()
      try sources()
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
    try require(state.actionTitle == "Подготовка…", "Начальная подготовка не отражена в действии.")
    state.ready = true
    let titles: [(CapturePhase, String)] = [
      (.idle, "Начать запись"), (.failed, "Начать запись"),
      (.preparing, "Подготовка…"), (.recording, "Остановить запись"),
      (.finalizing, "Сохранение…"),
    ]
    for (phase, title) in titles {
      state.phase = phase
      try require(state.actionTitle == title, "Название действия не соответствует фазе \(phase).")
    }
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
    try require(state.actionTitle == "Сохранение…", "Ожидание публикации предлагает новую запись.")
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
    let entries: [String?] = panel.menu.items.filter { $0.view == nil }.map {
      $0.isSeparatorItem ? nil : $0.title
    }
    try require(
      entries == [
        nil, "Начать запись", "Начать диктовку", nil, "Открыть приложение", "Завершить работу",
      ],
      "Действие записи не отделено от общих команд приложения.")
    try activate("Начать запись", in: panel.menu)
    try activate("Открыть приложение", in: panel.menu)
    try activate("Завершить работу", in: panel.menu)
    try require(
      toggles == 1 && libraries == 1 && quits == 1, "Команды меню потеряны или дублируются.")
    panel.update(RecordingMenuState(ready: true, phase: .preparing))
    try activate("Подготовка…", in: panel.menu)
    try require(toggles == 1, "Неактивный пункт запускает запись повторно.")
    panel.update(RecordingMenuState(ready: true, phase: .recording))
    try require(
      panel.menu.item(withTitle: "Остановить запись")?.isEnabled == true,
      "Во время записи пункт меню предлагает новый запуск.")
    try activate("Остановить запись", in: panel.menu)
    try require(toggles == 2, "Команда остановки не передана сессии.")
    panel.update(RecordingMenuState(ready: true, phase: .finalizing))
    try activate("Сохранение…", in: panel.menu)
    try require(toggles == 2, "Сохранение допускает повторную команду записи.")
    try require(!panel.menu.autoenablesItems, "AppKit может переопределить блокировку команды.")
  }

  @MainActor
  private static func dictation() throws {
    let panel = RecordingMenu()
    var calls = 0
    panel.onDictation = { calls += 1 }
    var state = RecordingMenuState(dictationReady: true)
    panel.update(state)
    try activate("Начать диктовку", in: panel.menu)
    try require(calls == 0, "Выключенная диктовка запускается из меню.")
    state.dictationEnabled = true
    state.dictationReady = false
    panel.update(state)
    try activate("Начать диктовку", in: panel.menu)
    try require(calls == 0, "Занятость приложения не блокирует диктовку.")
    state.dictationReady = true
    panel.update(state)
    try activate("Начать диктовку", in: panel.menu)
    try require(calls == 1, "Запуск диктовки не передан сессии.")
    state.dictationReady = false
    state.dictationActive = true
    panel.update(state)
    try activate("Остановить диктовку", in: panel.menu)
    try require(calls == 2, "Занятая сессия не допускает остановку диктовки.")
    state.dictationFinishing = true
    panel.update(state)
    try activate("Завершение диктовки…", in: panel.menu)
    try require(calls == 2, "Завершение диктовки допускает повторную команду.")
    state.dictationActive = false
    state.dictationFinishing = false
    state.dictationReady = true
    panel.update(state)
    try require(
      panel.menu.item(withTitle: "Начать диктовку")?.isEnabled == true,
      "После завершения запуск не восстановлен.")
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
      header.frame.height == idleHeight, "Смена статуса меняет высоту открытого меню.")
    header.update(
      RecordingMenuState(
        ready: true, phase: .failed,
        message: String(
          repeating: "Проверьте доступ Veles к микрофону в настройках macOS. ", count: 4)))
    try require(header.frame.height > idleHeight, "Длинная ошибка обрезается вместо переноса.")
    header.update(RecordingMenuState(ready: true))
    try require(header.frame.height == idleHeight, "После ошибки остаётся пустая область.")
    let fields = textFields(in: header)
    try require(
      !fields.contains { $0.stringValue == "Звук" || $0.stringValue == "Veles" },
      "В шапке меню остался лишний заголовок.")
    guard let timer = fields.first(where: { $0.stringValue == "00:00" }),
      let button = buttons(in: header).first(where: {
        $0.title == "Микрофон" && $0.isBordered && $0.imagePosition != .imageOnly
      }),
      let timerContainer = timer.superview,
      let sourceContainer = button.superview
    else {
      throw MenuTestFailure(errorDescription: "Таймер или подпись источника отсутствует в шапке.")
    }
    let timerEdge = timerContainer.convert(timer.alignmentRect(forFrame: timer.frame), to: header)
      .minX
    let sourceEdge = sourceContainer.convert(
      button.alignmentRect(forFrame: button.frame), to: header
    ).minX
    try require(
      timer.alignment == .left && abs(timerEdge - sourceEdge) < 0.5,
      "Таймер и переключатели не выровнены по левому краю: \(timerEdge), \(sourceEdge).")
    for theme in [NSAppearance.Name.darkAqua, .aqua] {
      header.appearance = NSAppearance(named: theme)
      for phase in [CapturePhase.idle, .preparing, .recording, .finalizing, .failed] {
        header.update(RecordingMenuState(ready: true, phase: phase))
        let expected = phase == .recording ? NSColor.labelColor : NSColor.secondaryLabelColor
        try require(timer.textColor == expected, "Цвет таймера не соответствует фазе \(phase).")
      }
    }
  }

  @MainActor
  private static func textFields(in view: NSView) -> [NSTextField] {
    if let field = view as? NSTextField { return [field] }
    return view.subviews.flatMap { textFields(in: $0) }
  }

  @MainActor
  private static func buttons(in view: NSView) -> [NSButton] {
    if let button = view as? NSButton { return [button] }
    return view.subviews.flatMap { buttons(in: $0) }
  }

  @MainActor
  private static func sources() throws {
    let panel = RecordingMenu()
    var state = RecordingMenuState(ready: true, phase: .recording)
    var changes: [(AudioSource, Bool)] = []
    panel.onSourceChange = { [weak panel] source, enabled in
      changes.append((source, enabled))
      if source == .system {
        state.systemEnabled = enabled
      } else {
        state.microphoneEnabled = enabled
      }
      panel?.update(state)
    }
    panel.update(state)
    let controls = buttons(in: panel.header)
    try require(controls.count == 2, "Не созданы два переключателя источников.")
    let height = panel.header.frame.height
    controls[0].performClick(nil)
    controls[1].performClick(nil)
    try require(
      changes.count == 2 && changes[0].0 == .system && !changes[0].1 && changes[1].0 == .microphone
        && !changes[1].1, "Источники не передают явное состояние.")
    try require(
      state.sourcesMuted && state.phase == .recording, "Выключение обоих остановило запись.")
    try require(panel.header.frame.height == height, "Приглушение меняет размер открытого меню.")
    try require(
      textFields(in: panel.header).contains { $0.stringValue == "Оба источника выключены" },
      "Нет подписи о тишине.")
    state.phase = .finalizing
    panel.update(state)
    controls[0].performClick(nil)
    try require(
      changes.count == 2 && !controls[0].isEnabled, "Источник переключается во время сохранения.")
    state.phase = .recording
    panel.update(state)
    var remainedOpen = false
    let timer = Timer(timeInterval: 0.1, repeats: false) { _ in
      MainActor.assumeIsolated {
        controls[1].performClick(nil)
        remainedOpen = panel.header.window != nil && state.microphoneEnabled
        panel.menu.cancelTracking()
      }
    }
    RunLoop.main.add(timer, forMode: .eventTracking)
    panel.menu.popUp(positioning: nil, at: NSPoint(x: 100, y: 100), in: nil)
    timer.invalidate()
    try require(remainedOpen, "Переключатель закрывает открытое системное меню.")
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
        AudioLevelScale.normalized(amplitude) == 0,
        "Некорректный уровень создаёт ложный сигнал.")
    }
    try require(AudioLevelScale.normalized(2) == 1, "Пик выходит за границы индикатора.")
    try require(
      abs(AudioLevelScale.normalized(0.1) - 2.0 / 3) < 0.0001,
      "Индикатор не соответствует общей шкале −60…0 dBFS.")
  }
}
