import Cocoa

final class RecordingAudioLevel: NSView {
  private static let segmentCount = 16
  private static let segmentGap = 2.0
  private static let emptyColor = NSColor(
    calibratedRed: 48.0 / 255, green: 48.0 / 255, blue: 52.0 / 255, alpha: 1)
  private static let peakColor = NSColor(
    calibratedRed: 239.0 / 255, green: 239.0 / 255, blue: 242.0 / 255, alpha: 1)
  private static let signalColor = NSColor(
    calibratedRed: 157.0 / 255, green: 219.0 / 255, blue: 194.0 / 255, alpha: 1)
  var amplitude = 0.0 {
    didSet { needsDisplay = true }
  }

  override var intrinsicContentSize: NSSize { NSSize(width: 80, height: 8) }

  override func draw(_ dirtyRect: NSRect) {
    let level = AudioLevelScale.normalized(amplitude) * Double(Self.segmentCount)
    let width =
      (bounds.width - Self.segmentGap * Double(Self.segmentCount - 1))
      / Double(Self.segmentCount)
    guard width > 0 else { return }
    for index in 0..<Self.segmentCount {
      let rect = NSRect(
        x: Double(index) * (width + Self.segmentGap), y: 0,
        width: width, height: bounds.height)
      let path = NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5)
      Self.emptyColor.setFill()
      path.fill()
      let fill = max(0, min(1, level - Double(index)))
      if fill > 0 {
        let color = index == Int(ceil(level)) - 1
          ? Self.peakColor : Self.signalColor
        color.withAlphaComponent(fill).setFill()
        path.fill()
      }
    }
  }
}
