import Cocoa

@MainActor
final class RecordingMenu: NSObject, NSMenuDelegate {
  let menu = NSMenu(title: "Veles")
  let header = RecordingMenuHeader()
  private let toggle = NSMenuItem(title: "Начать запись", action: nil, keyEquivalent: "")
  var onOpen: (() -> Void)?
  var onToggle: (() -> Void)?
  var onLibrary: (() -> Void)?
  var onQuit: (() -> Void)?
  var onSourceChange: ((AudioSource, Bool) -> Void)? {
    didSet { header.onSourceChange = onSourceChange }
  }

  override init() {
    super.init()
    menu.autoenablesItems = false
    menu.delegate = self
    let information = NSMenuItem()
    information.view = header
    information.isEnabled = false
    menu.addItem(information)
    menu.addItem(.separator())
    toggle.target = self
    toggle.action = #selector(toggleRecording)
    toggle.isEnabled = false
    menu.addItem(toggle)
    menu.addItem(.separator())
    let library = NSMenuItem(
      title: "Открыть приложение", action: #selector(openLibrary), keyEquivalent: "")
    library.target = self
    menu.addItem(library)
    let quit = NSMenuItem(title: "Завершить работу", action: #selector(quitApp), keyEquivalent: "")
    quit.target = self
    menu.addItem(quit)
  }

  func update(_ state: RecordingMenuState) {
    toggle.title = state.actionTitle
    toggle.isEnabled = state.canToggle
    header.update(state)
  }

  func menuWillOpen(_ menu: NSMenu) { onOpen?() }

  @objc private func toggleRecording() {
    guard toggle.isEnabled else { return }
    menu.cancelTracking()
    onToggle?()
  }

  @objc private func openLibrary() {
    menu.cancelTracking()
    onLibrary?()
  }

  @objc private func quitApp() {
    menu.cancelTracking()
    onQuit?()
  }
}
