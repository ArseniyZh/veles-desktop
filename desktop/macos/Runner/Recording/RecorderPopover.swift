import Cocoa

final class RecorderPopover: NSViewController {
  var onToggle: (() -> Void)?
  var onLibrary: (() -> Void)?
  var onQuit: (() -> Void)?
  private let heading = NSTextField(labelWithString: "Запись звука")
  private let timer = NSTextField(labelWithString: "00:00")
  private let detail = NSTextField(wrappingLabelWithString: "Системный звук и микрофон")
  private let system = NSLevelIndicator()
  private let microphone = NSLevelIndicator()
  private let toggle = NSButton(title: "Начать запись", target: nil, action: nil)

  override func loadView() {
    view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 340))
    view.appearance = NSAppearance(named: .darkAqua)
    heading.font = .systemFont(ofSize: 14, weight: .semibold)
    timer.font = .monospacedDigitSystemFont(ofSize: 26, weight: .medium)
    detail.font = .systemFont(ofSize: 12)
    detail.textColor = .secondaryLabelColor
    for level in [system, microphone] {
      level.levelIndicatorStyle = .continuousCapacity
      level.minValue = 0
      level.maxValue = 1
    }
    toggle.target = self
    toggle.action = #selector(toggleRecording)
    let library = NSButton(title: "Все записи", target: self, action: #selector(openLibrary))
    let quit = NSButton(title: "Завершить Veles", target: self, action: #selector(quitApp))
    let stack = NSStackView(views: [
      heading, timer, detail,
      NSTextField(labelWithString: "Звук Mac"), system,
      NSTextField(labelWithString: "Микрофон"), microphone, toggle,
      NSStackView(views: [library, quit]),
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
      system.widthAnchor.constraint(equalTo: stack.widthAnchor),
      microphone.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
  }

  func update(
    ready: Bool, phase: CapturePhase, elapsed: Int, levels: (Double, Double), message: String?
  ) {
    loadViewIfNeeded()
    timer.stringValue = String(format: "%02d:%02d", elapsed / 60, elapsed % 60)
    detail.stringValue = message ?? "Системный звук и микрофон"
    toggle.title = phase == .recording ? "Остановить и сохранить" : "Начать запись"
    toggle.isEnabled = ready && (phase == .idle || phase == .recording || phase == .failed)
    system.doubleValue = levels.0
    microphone.doubleValue = levels.1
  }

  @objc private func toggleRecording() { onToggle?() }
  @objc private func openLibrary() { onLibrary?() }
  @objc private func quitApp() { onQuit?() }
}
