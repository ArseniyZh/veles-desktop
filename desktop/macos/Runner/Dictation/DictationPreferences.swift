import AVFoundation
import AppKit
import KeyboardShortcuts

@MainActor
final class DictationPreferences {
  static let shortcut = KeyboardShortcuts.Name(
    "dictationToggle", initial: .init(.space, modifiers: [.command, .shift]))
  private static let enabledKey = "dictationEnabled"
  private(set) var enabled = UserDefaults.standard.bool(forKey: enabledKey)

  var snapshot: [String: Any] {
    [
      "enabled": enabled,
      "shortcut": Self.shortcut.shortcut?.description ?? "Не назначено",
      "registered": KeyboardShortcuts.isEnabled(for: Self.shortcut),
      "inputGranted": DictationTyper.permitted,
      "microphoneGranted": AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
    ]
  }

  func setEnabled(_ enabled: Bool) {
    self.enabled = enabled
    UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
    applyRegistration()
  }

  func applyRegistration() {
    if enabled && Self.shortcut.shortcut?.isTakenBySystem != true {
      KeyboardShortcuts.enable(Self.shortcut)
    } else {
      KeyboardShortcuts.disable(Self.shortcut)
    }
  }

  func resetShortcut() {
    KeyboardShortcuts.reset(Self.shortcut)
    applyRegistration()
  }

  func requestInput() throws {
    guard !DictationTyper.permitted else { return }
    _ = CGRequestPostEventAccess()
    try openPrivacy("Privacy_Accessibility")
  }

  func requestMicrophone() async throws {
    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
      _ = await AVCaptureDevice.requestAccess(for: .audio)
    } else if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
      try openPrivacy("Privacy_Microphone")
    }
  }

  private func openPrivacy(_ pane: String) throws {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)"),
      NSWorkspace.shared.open(url)
    else {
      throw RecordingError.audio("Откройте настройки macOS → Конфиденциальность и безопасность.")
    }
  }
}
