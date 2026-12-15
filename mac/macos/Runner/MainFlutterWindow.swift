import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var headlessEngine: FlutterEngine?
  private var suppressInitialOrderFront = false

  func allowPresentation() {
    suppressInitialOrderFront = false
  }

  override func orderFront(_ sender: Any?) {
    if AppDelegate.isLoginWindowAgent || suppressInitialOrderFront {
      return
    }
    super.orderFront(sender)
  }

  override func makeKeyAndOrderFront(_ sender: Any?) {
    if AppDelegate.isLoginWindowAgent || suppressInitialOrderFront {
      return
    }
    super.makeKeyAndOrderFront(sender)
  }

  // Keep the main Flutter engine and its host sessions alive when the window is dismissed.
  override func close() {
    guard styleMask.contains(.closable) else { return }
    orderOut(nil)
  }

  override func awakeFromNib() {
    AppDelegate.exitIfDuplicateBackgroundAgent()

    let windowFrame = self.frame
    if AppDelegate.isHeadlessLaunch {
      suppressInitialOrderFront = true
      let project = FlutterDartProject()
      let launchArgs = Array(CommandLine.arguments.dropFirst())
      if !launchArgs.isEmpty {
        project.dartEntrypointArguments = launchArgs
      }
      let engine = FlutterEngine(
        name: "osmium-headless",
        project: project,
        allowHeadlessExecution: true
      )
      headlessEngine = engine
      let flutterViewController = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
      RegisterGeneratedPlugins(registry: flutterViewController)
      OsmiumNativePlugin.register(
        with: flutterViewController.registrar(forPlugin: "OsmiumNativePlugin"),
        window: self
      )
      engine.run(withEntrypoint: nil)
      self.contentViewController = flutterViewController
      self.setFrame(windowFrame, display: false)
    } else {
      let flutterViewController = FlutterViewController()
      self.contentViewController = flutterViewController
      self.setFrame(windowFrame, display: true)
      RegisterGeneratedPlugins(registry: flutterViewController)
      OsmiumNativePlugin.register(
        with: flutterViewController.registrar(forPlugin: "OsmiumNativePlugin"),
        window: self
      )
    }

    contentMinSize = NSSize(width: 760, height: 520)
    acceptsMouseMovedEvents = true

    super.awakeFromNib()

    if AppDelegate.isHeadlessLaunch {
      orderOut(nil)
    }
  }
}
