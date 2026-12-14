import Cocoa
import FlutterMacOS
import UserNotifications

@main
class AppDelegate: FlutterAppDelegate, UNUserNotificationCenterDelegate {
  private var fileTransferWindows: [String: FileTransferWindow] = [:]
  private var statusItem: NSStatusItem?
  private var sessionWindows: [String: SessionWindow] = [:]
  private var retainedWindow: NSWindow?
  private weak var lockedWindow: NSWindow?
  private var lockedWindowControls: NSWindow.StyleMask = []
  var keepsMenuBarItem: Bool { UserDefaults.standard.bool(forKey: "keepInMenuBar") }

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    UNUserNotificationCenter.current().delegate = self
    retainedWindow = mainFlutterWindow
    updateMenuBar(keepsMenuBarItem)
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
      withCompletionHandler complete: @escaping (UNNotificationPresentationOptions) -> Void) {
    complete(notification.request.identifier.hasPrefix("osmium.message.") ? [.banner, .list] : [])
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if mainFlutterWindow?.isVisible == false {
      showWindow()
    }
    return true
  }

  func openFileTransferWindow(port: String, title: String, result: @escaping FlutterResult) {
    guard fileTransferWindows[port] == nil,
          let session = FileTransferWindow(port: port, title: title, onClose: { [weak self] in
            self?.fileTransferWindows.removeValue(forKey: port)
            result(true)
          }) else { result(false); return }
    fileTransferWindows[port] = session
    session.show()
  }

  func openSessionWindow(port: String, title: String, result: @escaping FlutterResult) {
    guard sessionWindows[port] == nil else { result(false); return }
    guard let session = SessionWindow(port: port, title: title, onClose: { [weak self] in
      self?.sessionWindows.removeValue(forKey: port)
      result(true)
    }) else { result(false); return }
    sessionWindows[port] = session
    session.show()
  }

  static var english: Bool { UserDefaults.standard.bool(forKey: "osmiumEnglish") }

  func setEnglish(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: "osmiumEnglish")
    statusItem?.menu?.item(at: 0)?.title = enabled ? "Show Osmium" : "显示 Osmium"
    statusItem?.menu?.item(at: 1)?.title = enabled ? "Quit Osmium" : "退出 Osmium"
  }

  func setMenuBarEnabled(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: "keepInMenuBar")
    updateMenuBar(enabled)
  }

  private func updateMenuBar(_ enabled: Bool) {
    guard enabled else {
      if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
      statusItem = nil
      return
    }
    guard statusItem == nil else { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: "Osmium")
    item.button?.toolTip = "Osmium"
    let menu = NSMenu()
    menu.addItem(withTitle: Self.english ? "Show Osmium" : "显示 Osmium", action: #selector(showWindow), keyEquivalent: "").target = self
    menu.addItem(withTitle: Self.english ? "Quit Osmium" : "退出 Osmium", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = NSApp
    item.menu = menu
    statusItem = item
  }

  func setHostWindowLocked(_ locked: Bool) {
    if locked {
      guard lockedWindow == nil, let window = retainedWindow ?? mainFlutterWindow else { return }
      showWindow()
      lockedWindow = window
      lockedWindowControls = window.styleMask.intersection([.closable, .miniaturizable])
      window.styleMask.subtract(lockedWindowControls)
    } else if let window = lockedWindow {
      window.styleMask.formUnion(lockedWindowControls)
      lockedWindow = nil
      lockedWindowControls = []
    }
  }

  @objc func showWindow() {
    let window = retainedWindow ?? mainFlutterWindow
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

private final class SessionWindow: NSObject, NSWindowDelegate {
  private let engine: FlutterEngine
  private let window: NSWindow
  private let channel: FlutterMethodChannel
  private let plugin: OsmiumNativePlugin
  private let onClose: () -> Void
  private var ready = false
  private var closing = false

  init?(port: String, title: String, onClose: @escaping () -> Void) {
    let project = FlutterDartProject()
    project.dartEntrypointArguments = [port]
    engine = FlutterEngine(name: "osmium-session", project: project, allowHeadlessExecution: true)
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: true)
    channel = FlutterMethodChannel(name: "com.osmium.mac/session_window", binaryMessenger: engine.binaryMessenger)
    self.onClose = onClose
    RegisterGeneratedPlugins(registry: controller)
    plugin = OsmiumNativePlugin.register(with: controller.registrar(forPlugin: "OsmiumNativePlugin"), window: window)
    super.init()
    window.title = title
    window.isReleasedWhenClosed = false
    window.contentMinSize = NSSize(width: 640, height: 420)
    window.acceptsMouseMovedEvents = true
    window.delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "ready":
        self.ready = true
        result(self.window.isKeyWindow)
      case "cancelClose":
        self.closing = false
        result(nil)
      case "close":
        result(nil)
        DispatchQueue.main.async { self.window.close() }
      default: result(FlutterMethodNotImplemented)
      }
    }
    guard engine.run(withEntrypoint: "sessionWindowMain") else {
      engine.shutDownEngine()
      return nil
    }
    window.contentViewController = controller
  }

  func show() {
    window.center()
    window.makeKeyAndOrderFront(nil)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if !ready { return true }
    if !closing {
      closing = true
      channel.invokeMethod("closeRequested", arguments: nil)
    }
    return false
  }

  // Remote games use the screen edges for camera movement. Let AppKit scope
  // the hidden menu bar and Dock to this window's fullscreen Space.
  func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
    var options = proposedOptions
    options.subtract([.autoHideMenuBar, .autoHideDock, .autoHideToolbar])
    options.formUnion([.fullScreen, .hideMenuBar, .hideDock])
    return options
  }

  // The green window button and macOS shortcuts bypass the Flutter menu.
  func windowDidEnterFullScreen(_ notification: Notification) {
    plugin.setFullscreenEdgeGuard(true)
    if ready { channel.invokeMethod("fullScreen", arguments: true) }
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    plugin.setFullscreenEdgeGuard(false)
    if ready { channel.invokeMethod("fullScreen", arguments: false) }
  }

  func windowDidBecomeKey(_ notification: Notification) {
    if ready { channel.invokeMethod("focus", arguments: true) }
  }

  func windowDidResignKey(_ notification: Notification) {
    if ready { channel.invokeMethod("focus", arguments: false) }
  }

  func windowWillClose(_ notification: Notification) {
    plugin.closeSessionResources()
    channel.setMethodCallHandler(nil)
    window.delegate = nil
    DispatchQueue.main.async {
      self.window.contentViewController = nil
      self.engine.shutDownEngine()
      self.onClose()
    }
  }
}

final class FileTransferWindow: NSObject, NSWindowDelegate {
  private let engine: FlutterEngine
  private let window: NSWindow
  private let channel: FlutterMethodChannel
  private let native: FlutterMethodChannel
  private let onClose: () -> Void
  private var ready = false
  private var closing = false

  init?(port: String, title: String, onClose: @escaping () -> Void) {
    let project = FlutterDartProject()
    project.dartEntrypointArguments = [port]
    engine = FlutterEngine(name: "osmium-file-window", project: project, allowHeadlessExecution: true)
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: true)
    channel = FlutterMethodChannel(name: "com.osmium.mac/file_window", binaryMessenger: engine.binaryMessenger)
    native = FlutterMethodChannel(name: "com.osmium.mac/native", binaryMessenger: engine.binaryMessenger)
    self.onClose = onClose
    super.init()
    window.title = title
    window.isReleasedWhenClosed = false
    window.contentMinSize = NSSize(width: 640, height: 420)
    window.delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "ready":
        self.ready = true
        result(nil)
      case "close":
        result(nil)
        DispatchQueue.main.async { self.window.close() }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    native.setMethodCallHandler { call, result in
      if call.method == "mountedFileVolumes" {
        result(Self.mountedVolumes())
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    guard engine.run(withEntrypoint: "fileTransferWindowMain") else {
      engine.shutDownEngine()
      return nil
    }
    window.contentViewController = controller
  }

  static func mountedVolumes() -> [[String: String]] {
    let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsBrowsableKey]
    let volumes = FileManager.default.mountedVolumeURLs(
      includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]
    ) ?? []
    return volumes.compactMap { url in
      let values = try? url.resourceValues(forKeys: keys)
      guard values?.volumeIsBrowsable != false else { return nil }
      return ["path": url.path, "label": values?.volumeName ?? url.lastPathComponent]
    }
  }

  func show() {
    window.center()
    window.makeKeyAndOrderFront(nil)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if !ready { return true }
    if !closing {
      closing = true
      channel.invokeMethod("closeRequested", arguments: nil)
    }
    return false
  }

  func windowWillClose(_ notification: Notification) {
    channel.setMethodCallHandler(nil)
    native.setMethodCallHandler(nil)
    window.delegate = nil
    DispatchQueue.main.async {
      self.window.contentViewController = nil
      self.engine.shutDownEngine()
      self.onClose()
    }
  }
}
