import Cocoa

final class RecordingMenuHeader: NSView {
  static let contentWidth = 272.0
  private static let padding = 12.0
  private let stack = NSStackView()
  private let status = NSTextField(labelWithString: "Подготовка…")
  private let timer = NSTextField(labelWithString: "00:00")
  private let message = NSTextField(wrappingLabelWithString: "")
  private let system = RecordingAudioLevel()
  private let microphone = RecordingAudioLevel()

  init() {
    super.init(frame: .zero)
    let title = NSTextField(labelWithString: "Veles")
    title.font = .systemFont(ofSize: 13, weight: .semibold)
    timer.font = .monospacedDigitSystemFont(ofSize: 16, weight: .medium)
    timer.setContentHuggingPriority(.required, for: .horizontal)
    let heading = NSStackView(views: [title, NSView(), timer])
    status.font = .systemFont(ofSize: 11)
    status.textColor = .secondaryLabelColor
    message.font = .systemFont(ofSize: 11)
    message.textColor = .secondaryLabelColor
    message.isHidden = true
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    for view in [
      heading, status, sourceRow("Звук Mac", level: system),
      sourceRow("Микрофон", level: microphone), message,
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

  private func sourceRow(_ title: String, level: RecordingAudioLevel) -> NSStackView {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 12)
    label.textColor = .secondaryLabelColor
    let row = NSStackView(views: [label, NSView(), level])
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
    status.stringValue = state.status
    status.isHidden = state.ready && state.phase == .idle && !state.hasPendingRecording
    status.textColor = state.phase == .failed ? .systemRed : .secondaryLabelColor
    timer.stringValue = state.elapsed
    system.amplitude = state.systemLevel
    microphone.amplitude = state.microphoneLevel
    system.setAccessibilityValue(RecordingAudioLevel.normalized(state.systemLevel))
    microphone.setAccessibilityValue(RecordingAudioLevel.normalized(state.microphoneLevel))
    message.stringValue = state.warning ?? ""
    message.isHidden = state.warning == nil
    fitToContents()
  }

  private func fitToContents() {
    layoutSubtreeIfNeeded()
    setFrameSize(
      NSSize(width: Self.contentWidth, height: stack.fittingSize.height + Self.padding * 2))
  }
}
