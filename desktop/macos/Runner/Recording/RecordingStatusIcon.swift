import Cocoa

@MainActor
final class RecordingStatusIcon {
  enum Kind: String, CaseIterable {
    case idleLight = "MenuBarIdleLight"
    case idleDark = "MenuBarIdleDark"
    case recording = "MenuBarRecording"
  }

  static let size = NSSize(width: 22, height: 22)
  private let images: [Kind: NSImage]
  private var displayed: Kind?

  init() {
    images = Dictionary(
      uniqueKeysWithValues: Kind.allCases.compactMap { kind in
        guard let image = NSImage(named: NSImage.Name(kind.rawValue))?.copy() as? NSImage else {
          NSLog("В ресурсах Veles отсутствует иконка %@", kind.rawValue)
          return nil
        }
        image.size = Self.size
        image.isTemplate = kind != .recording
        return (kind, image)
      })
  }

  static func kind(phase: CapturePhase, appearance: NSAppearance) -> Kind {
    if phase == .recording { return .recording }
    return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .idleLight : .idleDark
  }

  func update(button: NSStatusBarButton, state: RecordingMenuState) {
    let kind = Self.kind(phase: state.phase, appearance: button.effectiveAppearance)
    if displayed != kind {
      button.image = images[kind]
      displayed = kind
    }
    button.title = ""
    button.contentTintColor = nil
    button.setAccessibilityLabel("Veles — \(state.status)")
  }
}
