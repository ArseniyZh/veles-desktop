import AppKit

/// Отступы от верхнего левого края visibleFrame сохраняют верх панели
/// при изменении её высоты и не зависят от расположения мониторов в macOS.
struct DictationPanelPosition: Codable {
  static let defaultsKey = "dictationPanelPosition"
  static let defaultInset = 18.0
  let screenID: UInt32
  let left: Double
  let top: Double

  var isValid: Bool { left.isFinite && top.isFinite && left >= 0 && top >= 0 }

  static func initial(screenID: UInt32, size: NSSize, visibleFrame: NSRect) -> Self {
    Self(
      screenID: screenID,
      left: max(0, visibleFrame.width - size.width - defaultInset), top: defaultInset)
  }

  static func moved(screenID: UInt32, frame: NSRect, visibleFrame: NSRect) -> Self {
    Self(
      screenID: screenID, left: max(0, frame.minX - visibleFrame.minX),
      top: max(0, visibleFrame.maxY - frame.maxY))
  }

  func origin(size: NSSize, visibleFrame: NSRect) -> NSPoint {
    let x = min(max(0, left), max(0, visibleFrame.width - size.width))
    let y = min(max(0, top), max(0, visibleFrame.height - size.height))
    return NSPoint(x: visibleFrame.minX + x, y: visibleFrame.maxY - y - size.height)
  }
}
