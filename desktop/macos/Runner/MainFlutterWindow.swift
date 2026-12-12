import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private(set) var recorderBridge: RecorderBridge?

  override func awakeFromNib() {
    let windowFrame = frame
    let controller = FlutterViewController()
    contentViewController = controller
    setFrame(windowFrame, display: false)
    minSize = NSSize(width: 420, height: 420)
    level = .normal
    collectionBehavior = [.managed, .fullScreenPrimary]
    appearance = NSAppearance(named: .darkAqua)
    RegisterGeneratedPlugins(registry: controller)
    recorderBridge = RecorderBridge(messenger: controller.engine.binaryMessenger, window: self)
    recorderBridge?.registerDictationView(controller.registrar(forPlugin: "VelesDictation"))
    delegate = self
    super.awakeFromNib()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    orderOut(nil)
    return false
  }
}
