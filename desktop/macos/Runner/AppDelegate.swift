import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    (mainFlutterWindow as? MainFlutterWindow)?.recorderBridge?.showLibrary()
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
    -> Bool
  {
    (mainFlutterWindow as? MainFlutterWindow)?.recorderBridge?.showLibrary()
    return false
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply
  {
    guard let window = mainFlutterWindow as? MainFlutterWindow,
      let bridge = window.recorderBridge, !bridge.allowsTermination
    else { return .terminateNow }
    bridge.requestQuit()
    return .terminateCancel
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
