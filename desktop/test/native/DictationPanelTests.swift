import AppKit

@main struct DictationPanelTests {
  static func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw RecordingError.audio(message) }
  }

  static func levels() throws {
    let floats: [Float] = [0, -0.125, 0.0625]
    let integers: [Int16] = [0, -4096, 2048]
    let recorded = floats.withUnsafeBufferPointer { AudioLevelScale.peak($0) }
    let dictated = integers.withUnsafeBufferPointer { AudioLevelScale.peak($0) }
    try require(recorded == 0.125 && dictated == recorded, "PCM16 и Float32 используют разный пик.")
    let clipped: [Int16] = [.min, .max]
    try require(
      clipped.withUnsafeBufferPointer { AudioLevelScale.peak($0) } == 1,
      "Отрицательный максимум PCM16 переполняется.")
    for (amplitude, expected) in [(0.001, 0.0), (0.01, 1.0 / 3), (0.1, 2.0 / 3), (1, 1), (2, 1)] {
      try require(
        abs(AudioLevelScale.normalized(amplitude) - expected) < 0.000001,
        "Шкала расходится с AudioLevelScale Flutter.")
    }
    for amplitude in [Double.nan, .infinity, -1, 0] {
      try require(AudioLevelScale.normalized(amplitude) == 0, "Появился ложный сигнал.")
    }
  }

  static func positions() throws {
    let visible = NSRect(x: -1440, y: 120, width: 1440, height: 850)
    let size = NSSize(width: 320, height: 70)
    let initial = DictationPanelPosition.initial(screenID: 2, size: size, visibleFrame: visible)
    let origin = initial.origin(size: size, visibleFrame: visible)
    try require(
      origin.x == visible.maxX - size.width - 18 && origin.y == visible.maxY - size.height - 18,
      "Первое открытие не в правом верхнем углу.")
    let movedFrame = NSRect(x: -1100, y: 350, width: 320, height: 70)
    let moved = DictationPanelPosition.moved(screenID: 2, frame: movedFrame, visibleFrame: visible)
    let restored = try JSONDecoder().decode(
      DictationPanelPosition.self, from: JSONEncoder().encode(moved))
    try require(
      restored.isValid && restored.screenID == 2
        && restored.origin(size: size, visibleFrame: visible) == movedFrame.origin,
      "Положение потерялось после сохранения.")
    let expanded = NSSize(width: 320, height: 180)
    let expandedOrigin = restored.origin(size: expanded, visibleFrame: visible)
    try require(
      expandedOrigin.x == movedFrame.minX && expandedOrigin.y + expanded.height == movedFrame.maxY,
      "Изменение высоты сдвинуло верхний край.")
    let smaller = NSRect(x: 0, y: 0, width: 800, height: 600)
    let outside = DictationPanelPosition(screenID: 2, left: 2000, top: 2000)
    try require(
      smaller.contains(
        NSRect(origin: outside.origin(size: size, visibleFrame: smaller), size: size)),
      "Панель оказалась вне экрана после смены разрешения.")
    try require(
      !DictationPanelPosition(screenID: 1, left: .nan, top: 0).isValid,
      "Принято повреждённое положение панели.")
  }

  @MainActor static func fields(_ view: NSView) -> [NSTextField] {
    if let field = view as? NSTextField { return [field] }
    return view.subviews.flatMap { fields($0) }
  }
  @MainActor static func buttons(_ view: NSView) -> [NSButton] {
    if let button = view as? NSButton { return [button] }
    return view.subviews.flatMap { buttons($0) }
  }

  @MainActor static func panel() throws {
    let suite = "io.github.velesui.panel-test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let panel = DictationPanel(defaults: defaults)
    var stopped = false
    panel.onStop = { stopped = true }
    panel.update(
      .init(
        phase: .listening, busy: true, recovering: false, message: nil, canCopy: false, level: 0.1))
    guard let window = NSApp.windows.first(where: { $0.isVisible }),
      let content = window.contentView
    else {
      throw RecordingError.audio("Панель не открылась.")
    }
    defer {
      panel.update(
        .init(phase: .idle, busy: false, recovering: false, message: nil, canCopy: false, level: 0))
    }
    let compact = window.frame
    try require(
      compact.width == 320 && compact.height < 95, "Обычная диктовка не стала компактной.")
    try require(!window.canBecomeKey && !window.canBecomeMain, "Панель забирает фокус.")
    try require(
      !fields(content).contains { !$0.isHidden && $0.stringValue.contains("Говорите") },
      "В обычном режиме осталась постоянная подсказка/расшифровка.")
    guard let stop = buttons(content).first(where: { $0.title == "Остановить" }) else {
      throw RecordingError.audio("Нет кнопки остановки.")
    }
    let point = content.convert(NSPoint(x: stop.bounds.midX, y: stop.bounds.midY), from: stop)
    try require(content.hitTest(point) is NSButton, "Перетаскивание перехватывает кнопку.")
    stop.performClick(nil)
    try require(stopped, "Кнопка не останавливает диктовку.")
    panel.update(
      .init(
        phase: .preparing, busy: true, recovering: false, message: nil, canCopy: false, level: 0.1))
    try require(
      abs(window.frame.maxY - compact.maxY) < 0.1 && window.frame.minX == compact.minX,
      "Пояснение сдвигает положение панели.")
    let message = "Микрофон недоступен. Проверьте подключение и повторите диктовку."
    panel.update(
      .init(
        phase: .failed, busy: false, recovering: false, message: message, canCopy: true, level: 0))
    try require(window.frame.width == compact.width, "Кнопки ошибки изменили ширину панели.")
    try require(
      fields(content).contains { !$0.isHidden && $0.stringValue == message },
      "Скрыта причина ошибки.")
    try require(
      buttons(content).contains { !$0.isHidden && $0.title == "Скопировать текст" },
      "Недоступен результат после ошибки.")
    try require(
      defaults.data(forKey: DictationPanelPosition.defaultsKey) == nil,
      "Программный resize затёр пользовательское положение.")
  }

  @MainActor static func main() {
    _ = NSApplication.shared
    do {
      try levels()
      try positions()
      try panel()
      NSLog(
        "Панель диктовки: компактность, состояния, фокус, кнопки, положение и общая шкала проверены."
      )
    } catch {
      NSLog("Проверки панели диктовки: %@", error.localizedDescription)
      exit(EXIT_FAILURE)
    }
  }
}
