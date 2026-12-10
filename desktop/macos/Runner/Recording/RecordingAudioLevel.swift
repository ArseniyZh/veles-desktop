import Cocoa

final class RecordingAudioLevel: NSView {
  private static let segmentCount = 16
  private static let segmentGap = 2.0
  private static let dynamicRangeDb = 60.0
  var amplitude = 0.0 {
    didSet { needsDisplay = true }
  }

  override var intrinsicContentSize: NSSize { NSSize(width: 80, height: 6) }

  static func normalized(_ amplitude: Double) -> Double {
    guard amplitude.isFinite, amplitude > 0 else { return 0 }
    let decibels = 20 * log10(min(1, amplitude))
    return max(0, min(1, (decibels + dynamicRangeDb) / dynamicRangeDb))
  }

  override func draw(_ dirtyRect: NSRect) {
    let level = Self.normalized(amplitude) * Double(Self.segmentCount)
    let width =
      (bounds.width - Self.segmentGap * Double(Self.segmentCount - 1))
      / Double(Self.segmentCount)
    guard width > 0 else { return }
    for index in 0..<Self.segmentCount {
      let rect = NSRect(
        x: Double(index) * (width + Self.segmentGap), y: 0,
        width: width, height: bounds.height)
      let path = NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5)
      NSColor.labelColor.withAlphaComponent(0.12).setFill()
      path.fill()
      let fill = max(0, min(1, level - Double(index)))
      if fill > 0 {
        NSColor.labelColor.withAlphaComponent(0.85 * fill).setFill()
        path.fill()
      }
    }
  }
}
