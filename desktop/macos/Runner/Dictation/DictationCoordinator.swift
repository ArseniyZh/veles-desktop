import AppKit
import KeyboardShortcuts

@MainActor
final class DictationCoordinator {
  let session = DictationSession()
  private let panel = DictationPanel()
  let preferences = DictationPreferences()
  var onChange: (() -> Void)?
  var onSettings: (() -> Void)?

  init() {
    session.onChange = { [weak self] in
      guard let self else { return }
      self.panel.update(self.session)
      self.onChange?()
    }
    panel.onStop = { [weak self] in self?.session.stop() }
    panel.onClose = { [weak self] in self?.session.dismiss() }
    panel.onSettings = { [weak self] in self?.showSettings() }
    panel.onCopy = { [weak self] in
      guard let text = self?.session.recoveryText, !text.isEmpty else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
    }
    preferences.applyRegistration()
    KeyboardShortcuts.onKeyUp(for: DictationPreferences.shortcut) { [weak self] in
      guard let self, self.preferences.enabled else { return }
      self.session.toggle()
    }
  }

  func showSettings() {
    if session.isBusy { session.stop() }
    onSettings?()
  }

  func setEnabled(_ enabled: Bool) async {
    preferences.setEnabled(enabled)
    if !enabled {
      session.interrupt("Голосовой ввод выключен.")
      await session.close()
      session.dismiss()
    }
  }

  func refresh() {
    if preferences.enabled { session.warmUp() }
    session.checkHealth()
    panel.update(session)
  }

  func close() async {
    KeyboardShortcuts.disable(DictationPreferences.shortcut)
    await session.close()
  }
}
