import AppKit

private final class DictationFloatingPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// Надписи и шкала служат областью перетаскивания; кнопки сохраняют свои события.
private final class DictationPanelSurface: NSView {
  var onDragBegin: (() -> Void)?
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    var ancestor: NSView? = hit
    while let view = ancestor, view !== self {
      if view is NSButton { return hit }
      ancestor = view.superview
    }
    return self
  }
  override func mouseDown(with event: NSEvent) {
    onDragBegin?()
    window?.performDrag(with: event)
  }
}

@MainActor
final class DictationPanel: NSObject {
  struct State {
    let phase: DictationSession.Phase
    let busy: Bool
    let recovering: Bool
    let message: String?
    let canCopy: Bool
    let level: Double
  }
  private static let width = 320.0
  private static let padding = 14.0
  private let panel = DictationFloatingPanel(
    contentRect: NSRect(x: 0, y: 0, width: width, height: 70),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private let dot = NSTextField(labelWithString: "●")
  private let title = NSTextField(labelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")
  private let meter = RecordingAudioLevel()
  private let stop = NSButton(title: "Остановить", target: nil, action: nil)
  private let copy = NSButton(title: "Скопировать текст", target: nil, action: nil)
  private let settings = NSButton(title: "Настройки", target: nil, action: nil)
  private let close = NSButton(title: "Закрыть", target: nil, action: nil)
  private let stack = NSStackView()
  private let actions = NSStackView()
  private let defaults: UserDefaults
  private var savedPosition: DictationPanelPosition?
  private var placement: DictationPanelPosition?
  private var isDragging = false
  private var dragWatcher: Task<Void, Never>?
  private var screenObserver: NSObjectProtocol?
  var onStop: (() -> Void)?
  var onCopy: (() -> Void)?
  var onSettings: (() -> Void)?
  var onClose: (() -> Void)?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let data = defaults.data(forKey: DictationPanelPosition.defaultsKey) {
      do {
        let position = try JSONDecoder().decode(DictationPanelPosition.self, from: data)
        if position.isValid { savedPosition = position }
      } catch {
        NSLog("Не удалось прочитать положение панели диктовки: %@", error.localizedDescription)
      }
    }
    super.init()
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isMovable = true
    panel.becomesKeyOnlyIfNeeded = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.hasShadow = true
    panel.isOpaque = false
    panel.backgroundColor = .clear
    let content = DictationPanelSurface()
    content.onDragBegin = { [weak self] in self?.beginDragging() }
    content.wantsLayer = true
    content.layer?.cornerRadius = 12
    content.layer?.backgroundColor = NSColor(calibratedWhite: 0.1, alpha: 0.97).cgColor
    panel.contentView = content
    title.font = .systemFont(ofSize: 13, weight: .semibold)
    title.lineBreakMode = .byTruncatingTail
    title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    dot.font = .systemFont(ofSize: 10)
    detail.font = .systemFont(ofSize: 12)
    detail.textColor = .secondaryLabelColor
    detail.maximumNumberOfLines = 0
    detail.preferredMaxLayoutWidth = Self.width - Self.padding * 2
    meter.setAccessibilityElement(true)
    meter.setAccessibilityRole(.levelIndicator)
    meter.setAccessibilityLabel("Микрофон")
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    let heading = NSStackView(views: [dot, title, NSView(), stop])
    heading.alignment = .centerY
    heading.spacing = 8
    actions.spacing = 8
    for (button, action) in [
      (stop, #selector(stopClicked)), (copy, #selector(copyClicked)),
      (settings, #selector(settingsClicked)), (close, #selector(closeClicked)),
    ] {
      button.target = self
      button.action = action
      button.bezelStyle = .rounded
      button.controlSize = .small
      button.font = .systemFont(ofSize: 12)
    }
    for button in [copy, settings, close] {
      button.font = .systemFont(ofSize: 11)
      actions.addArrangedSubview(button)
    }
    for view in [heading, meter, detail, actions] {
      stack.addArrangedSubview(view)
      if view !== meter { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    }
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.padding),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.padding),
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: Self.padding),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Self.padding),
      meter.heightAnchor.constraint(equalToConstant: meter.intrinsicContentSize.height),
      meter.widthAnchor.constraint(equalToConstant: meter.intrinsicContentSize.width),
    ])
    screenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.panel.isVisible else { return }
        self.place()
      }
    }
  }

  deinit {
    dragWatcher?.cancel()
    if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
  }

  func update(_ session: DictationSession) {
    update(
      State(
        phase: session.phase, busy: session.isBusy, recovering: session.isRecovering,
        message: session.message, canCopy: !session.recoveryText.isEmpty, level: session.level))
  }

  func update(_ state: State) {
    guard state.phase != .idle else {
      dragWatcher?.cancel()
      dragWatcher = nil
      isDragging = false
      panel.orderOut(nil)
      placement = nil
      return
    }
    let explanation: String?
    switch state.phase {
    case .idle: return
    case .preparing:
      title.stringValue = "Подготовка диктовки…"
      explanation = "Говорите — звук сохраняется, пока готовится распознавание."
    case .listening:
      title.stringValue = "Диктовка включена"
      explanation = state.recovering ? "Восстанавливаем микрофон…" : nil
    case .finishing:
      title.stringValue = "Завершаем диктовку…"
      explanation = "Допечатываем последнюю фразу."
    case .failed:
      title.stringValue = "Диктовка остановлена"
      explanation = "Проверьте настройки и повторите диктовку."
    }
    dot.textColor = state.phase == .failed ? .systemRed : .systemMint
    detail.stringValue = state.message ?? explanation ?? ""
    detail.isHidden = detail.stringValue.isEmpty
    stop.isHidden = !state.busy || state.phase == .finishing
    copy.isHidden = !state.canCopy
    actions.isHidden = state.busy
    meter.isHidden = state.phase != .listening && state.phase != .preparing
    meter.amplitude = state.recovering ? 0 : state.level
    meter.setAccessibilityValue(AudioLevelScale.normalized(meter.amplitude))
    panel.contentView?.layoutSubtreeIfNeeded()
    if !isDragging {
      panel.setContentSize(
        NSSize(width: Self.width, height: stack.fittingSize.height + Self.padding * 2))
      place()
    }
    if !panel.isVisible { panel.orderFrontRegardless() }
  }

  private static func screenID(_ screen: NSScreen) -> UInt32? {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
  }

  private func beginDragging() {
    isDragging = true
    let origin = panel.frame.origin
    dragWatcher?.cancel()
    dragWatcher = Task { [weak self] in
      do {
        // performDrag передаёт перемещение WindowServer и возвращается сразу;
        // mouseUp может не прийти в view. До отпускания кнопки не меняем frame.
        repeat {
          try await Task.sleep(nanoseconds: 50_000_000)
        } while NSEvent.pressedMouseButtons & 1 != 0
        try await Task.sleep(nanoseconds: 50_000_000)
        guard let self else { return }
        self.isDragging = false
        self.dragWatcher = nil
        if self.panel.frame.origin != origin { self.rememberPosition() }
      } catch is CancellationError {
        return
      } catch {
        self?.isDragging = false
        self?.dragWatcher = nil
        NSLog("Не удалось завершить перемещение панели: %@", error.localizedDescription)
      }
    }
  }

  private func place() {
    guard !isDragging else { return }
    let screens = NSScreen.screens
    let preferred = placement ?? savedPosition
    let matched = screens.first { Self.screenID($0) == preferred?.screenID }
    guard
      let screen = matched ?? screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main, let id = Self.screenID(screen)
    else { return }
    if matched == nil || placement == nil {
      placement =
        matched == nil
        ? DictationPanelPosition.initial(
          screenID: id, size: panel.frame.size, visibleFrame: screen.visibleFrame)
        : preferred
    }
    if let placement {
      panel.setFrameOrigin(
        placement.origin(size: panel.frame.size, visibleFrame: screen.visibleFrame))
    }
  }

  private func rememberPosition() {
    guard let screen = panel.screen ?? NSScreen.main, let id = Self.screenID(screen) else { return }
    let position = DictationPanelPosition.moved(
      screenID: id, frame: panel.frame, visibleFrame: screen.visibleFrame)
    placement = position
    savedPosition = position
    place()
    do {
      try defaults.set(JSONEncoder().encode(position), forKey: DictationPanelPosition.defaultsKey)
    } catch {
      NSLog("Не удалось сохранить положение панели диктовки: %@", error.localizedDescription)
    }
  }

  @objc private func stopClicked() { onStop?() }
  @objc private func copyClicked() { onCopy?() }
  @objc private func settingsClicked() { onSettings?() }
  @objc private func closeClicked() { onClose?() }
}
