import Cocoa

final class RecordingMenuHeader: NSView {
  static let contentWidth = 272.0
  private static let padding = 12.0
  private static let sourceFont = NSFont.systemFont(ofSize: 12)
  private let stack = NSStackView()
  private let status = NSTextField(labelWithString: "Подготовка…")
  private let timer = NSTextField(labelWithString: "00:00")
  private let message = NSTextField(wrappingLabelWithString: "")
  private let system = RecordingAudioLevel()
  private let microphone = RecordingAudioLevel()
  private let systemButton = NSButton()
  private let microphoneButton = NSButton()
  private var state = RecordingMenuState()
  var onSourceChange: ((AudioSource, Bool) -> Void)?

  init() {
    super.init(frame: .zero)
    timer.font = .monospacedDigitSystemFont(ofSize: 16, weight: .medium)
    timer.textColor = .secondaryLabelColor
    timer.alignment = .left
    status.font = .systemFont(ofSize: 11)
    status.textColor = .secondaryLabelColor
    message.font = .systemFont(ofSize: 11)
    message.textColor = .secondaryLabelColor
    message.isHidden = true
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    // Статус рядом с таймером не меняет высоту открытого меню при приглушении.
    let heading = NSStackView(views: [timer, NSView(), status])
    heading.spacing = 8
    for view in [
      heading, sourceRow("Звук Mac", level: system, button: systemButton),
      sourceRow("Микрофон", level: microphone, button: microphoneButton), message,
    ] {
      stack.addArrangedSubview(view)
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.padding),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: Self.padding),
      stack.widthAnchor.constraint(equalToConstant: Self.contentWidth - Self.padding * 2),
    ])
    fitToContents()
  }

  required init?(coder: NSCoder) { nil }

  private func sourceRow(_ title: String, level: RecordingAudioLevel, button: NSButton)
    -> NSStackView
  {
    button.title = title
    button.font = Self.sourceFont
    button.controlSize = .small
    button.bezelStyle = .rounded
    button.isBordered = true
    button.imagePosition = .imageLeading
    button.target = self
    button.action = #selector(changeSource(_:))
    button.setAccessibilityLabel(title)
    button.heightAnchor.constraint(equalToConstant: 22).isActive = true
    let row = NSStackView(views: [button, NSView(), level])
    row.spacing = 8
    level.setAccessibilityElement(true)
    level.setAccessibilityRole(.levelIndicator)
    level.setAccessibilityLabel(title)
    level.widthAnchor.constraint(equalToConstant: level.intrinsicContentSize.width).isActive = true
    level.heightAnchor.constraint(equalToConstant: level.intrinsicContentSize.height).isActive =
      true
    return row
  }

  func update(_ state: RecordingMenuState) {
    self.state = state
    status.stringValue = state.sourcesMuted ? "Оба источника выключены" : state.status
    if state.ready && state.phase == .idle && !state.hasPendingRecording && !state.sourcesMuted {
      status.stringValue = ""
    }
    status.textColor = state.phase == .failed ? .systemRed : .secondaryLabelColor
    timer.stringValue = state.elapsed
    timer.textColor = state.phase == .recording ? .labelColor : .secondaryLabelColor
    updateSource(.system, enabled: state.systemEnabled, button: systemButton)
    updateSource(
      .microphone, enabled: state.microphoneEnabled, button: microphoneButton)
    system.amplitude = state.systemEnabled ? state.systemLevel : 0
    microphone.amplitude = state.microphoneEnabled ? state.microphoneLevel : 0
    system.setAccessibilityValue(RecordingAudioLevel.normalized(system.amplitude))
    microphone.setAccessibilityValue(RecordingAudioLevel.normalized(microphone.amplitude))
    message.stringValue = state.warning ?? ""
    message.isHidden = state.warning == nil
    fitToContents()
  }

  private func updateSource(
    _ source: AudioSource, enabled: Bool, button: NSButton
  ) {
    let symbol: String
    switch source {
    case .system: symbol = enabled ? "speaker.wave.2" : "speaker.slash"
    case .microphone: symbol = enabled ? "mic" : "mic.slash"
    }
    button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    button.isEnabled = state.canToggle
    button.contentTintColor = enabled ? .labelColor : .secondaryLabelColor
    button.setAccessibilityValue(enabled ? "Включён" : "Выключен")
    button.attributedTitle = NSAttributedString(
      string: button.title,
      attributes: [
        .font: Self.sourceFont,
        .foregroundColor: enabled ? NSColor.labelColor : NSColor.secondaryLabelColor,
      ])
  }

  @objc private func changeSource(_ sender: NSButton) {
    guard sender.isEnabled, state.canToggle else { return }
    let source: AudioSource = sender === systemButton ? .system : .microphone
    let enabled = source == .system ? state.systemEnabled : state.microphoneEnabled
    // Закрытие tracking здесь не вызываем: источники управляются внутри открытого меню.
    onSourceChange?(source, !enabled)
  }

  private func fitToContents() {
    layoutSubtreeIfNeeded()
    setFrameSize(
      NSSize(width: Self.contentWidth, height: stack.fittingSize.height + Self.padding * 2))
  }
}
