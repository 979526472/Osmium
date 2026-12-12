import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  // Keep the main Flutter engine and its host sessions alive when the window is dismissed.
  override func close() {
    guard styleMask.contains(.closable) else { return }
    orderOut(nil)
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    OsmiumNativePlugin.register(with: flutterViewController.registrar(forPlugin: "OsmiumNativePlugin"), window: self)
    contentMinSize = NSSize(width: 760, height: 520)
    acceptsMouseMovedEvents = true

    super.awakeFromNib()
  }
}
