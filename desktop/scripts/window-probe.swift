import AppKit
import CoreGraphics
import Foundation

struct WindowObservation: Encodable {
  let processID: Int32
  let windowCount: Int
  let isRegularApplication: Bool
}

let minimumApplicationWindowSize = 100.0

guard CommandLine.arguments.count == 2,
  let processID = Int32(CommandLine.arguments[1]), processID > 0
else {
  fputs("Usage: window-probe PID (positive integer)\n", stderr)
  exit(2)
}

// Окно может находиться в другом Space. Читаем только геометрию и PID, без содержимого.
guard
  let windows = CGWindowListCopyWindowInfo(
    [.optionAll, .excludeDesktopElements], kCGNullWindowID
  ) as? [NSDictionary]
else {
  fputs("A macOS GUI session is required\n", stderr)
  exit(2)
}

let matching = windows.filter { window in
  guard let owner = window[kCGWindowOwnerPID] as? NSNumber,
    let layer = window[kCGWindowLayer] as? NSNumber,
    let bounds = window[kCGWindowBounds] as? NSDictionary,
    let width = bounds["Width"] as? NSNumber,
    let height = bounds["Height"] as? NSNumber
  else { return false }
  return owner.int32Value == processID && layer.intValue == 0
    // У строки меню тоже бывает layer=0; она не подтверждает создание окна приложения.
    && width.doubleValue >= minimumApplicationWindowSize
    && height.doubleValue >= minimumApplicationWindowSize
}

let isRegularApplication =
  NSRunningApplication(processIdentifier: processID)?.activationPolicy == .regular
let observation = WindowObservation(
  processID: processID, windowCount: matching.count, isRegularApplication: isRegularApplication)
FileHandle.standardOutput.write(try JSONEncoder().encode(observation))
FileHandle.standardOutput.write(Data("\n".utf8))
exit(matching.isEmpty || !isRegularApplication ? 1 : 0)
