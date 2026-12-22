import Carbon.HIToolbox
import Cocoa
import FlutterMacOS
import UserNotifications

extension Notification.Name {
  static let osmiumBossKeyHiddenChanged = Notification.Name("com.osmium.mac.bossKeyHiddenChanged")
}

private final class BossKeyHotKey {
  private var hotKeyRef: EventHotKeyRef?
  private var handlerRef: EventHandlerRef?
  private var current: (modifiers: Int, keyCode: Int)?
  private let onPressed: () -> Void

  init(onPressed: @escaping () -> Void) {
    self.onPressed = onPressed
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed)
    )
    let selfPtr = Unmanaged.passUnretained(self).toOpaque()
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, userData in
        guard let userData, let event else { return OSStatus(eventNotHandledErr) }
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
          event,
          EventParamName(kEventParamDirectObject),
          EventParamType(typeEventHotKeyID),
          nil,
          MemoryLayout<EventHotKeyID>.size,
          nil,
          &hotKeyID
        )
        guard status == noErr, hotKeyID.signature == 0x4F534D42, hotKeyID.id == 1 else {
          return OSStatus(eventNotHandledErr)
        }
        let target = Unmanaged<BossKeyHotKey>.fromOpaque(userData).takeUnretainedValue()
        DispatchQueue.main.async { target.onPressed() }
        return noErr
      },
      1,
      &spec,
      selfPtr,
      &handlerRef
    )
  }

  func register(modifiers: Int, keyCode: Int) -> Bool {
    guard let carbonKey = Self.carbonKeyCode(for: keyCode),
          let carbonMods = Self.carbonModifiers(for: modifiers) else {
      return false
    }
    let previous = current
    unregisterCurrent()
    let hotKeyID = EventHotKeyID(signature: 0x4F534D42, id: 1)
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      carbonKey,
      carbonMods,
      hotKeyID,
      GetApplicationEventTarget(),
      0,
      &ref
    )
    if status == noErr, let ref {
      hotKeyRef = ref
      current = (modifiers, keyCode)
      return true
    }
    if let previous,
       let prevKey = Self.carbonKeyCode(for: previous.keyCode),
       let prevMods = Self.carbonModifiers(for: previous.modifiers) {
      var prevRef: EventHotKeyRef?
      if RegisterEventHotKey(prevKey, prevMods, hotKeyID, GetApplicationEventTarget(), 0, &prevRef) == noErr {
        hotKeyRef = prevRef
        current = previous
      }
    }
    return false
  }

  private func unregisterCurrent() {
    if let ref = hotKeyRef {
      UnregisterEventHotKey(ref)
      hotKeyRef = nil
    }
  }

  func dispose() {
    unregisterCurrent()
    if let handler = handlerRef {
      RemoveEventHandler(handler)
      handlerRef = nil
    }
    current = nil
  }

  deinit {
    dispose()
  }

  private static func carbonModifiers(for mask: Int) -> UInt32? {
    guard mask > 0, mask <= 15 else { return nil }
    var mods: UInt32 = 0
    if (mask & 1) != 0 { mods |= UInt32(optionKey) }
    if (mask & 2) != 0 { mods |= UInt32(controlKey) }
    if (mask & 4) != 0 { mods |= UInt32(shiftKey) }
    if (mask & 8) != 0 { mods |= UInt32(cmdKey) }
    return mods
  }

  private static func carbonKeyCode(for vk: Int) -> UInt32? {
    let code: Int?
    switch vk {
    case 0x30: code = kVK_ANSI_0
    case 0x31: code = kVK_ANSI_1
    case 0x32: code = kVK_ANSI_2
    case 0x33: code = kVK_ANSI_3
    case 0x34: code = kVK_ANSI_4
    case 0x35: code = kVK_ANSI_5
    case 0x36: code = kVK_ANSI_6
    case 0x37: code = kVK_ANSI_7
    case 0x38: code = kVK_ANSI_8
    case 0x39: code = kVK_ANSI_9
    case 0x41: code = kVK_ANSI_A
    case 0x42: code = kVK_ANSI_B
    case 0x43: code = kVK_ANSI_C
    case 0x44: code = kVK_ANSI_D
    case 0x45: code = kVK_ANSI_E
    case 0x46: code = kVK_ANSI_F
    case 0x47: code = kVK_ANSI_G
    case 0x48: code = kVK_ANSI_H
    case 0x49: code = kVK_ANSI_I
    case 0x4A: code = kVK_ANSI_J
    case 0x4B: code = kVK_ANSI_K
    case 0x4C: code = kVK_ANSI_L
    case 0x4D: code = kVK_ANSI_M
    case 0x4E: code = kVK_ANSI_N
    case 0x4F: code = kVK_ANSI_O
    case 0x50: code = kVK_ANSI_P
    case 0x51: code = kVK_ANSI_Q
    case 0x52: code = kVK_ANSI_R
    case 0x53: code = kVK_ANSI_S
    case 0x54: code = kVK_ANSI_T
    case 0x55: code = kVK_ANSI_U
    case 0x56: code = kVK_ANSI_V
    case 0x57: code = kVK_ANSI_W
    case 0x58: code = kVK_ANSI_X
    case 0x59: code = kVK_ANSI_Y
    case 0x5A: code = kVK_ANSI_Z
    case 0x70: code = kVK_F1
    case 0x71: code = kVK_F2
    case 0x72: code = kVK_F3
    case 0x73: code = kVK_F4
    case 0x74: code = kVK_F5
    case 0x75: code = kVK_F6
    case 0x76: code = kVK_F7
    case 0x77: code = kVK_F8
    case 0x78: code = kVK_F9
    case 0x79: code = kVK_F10
    case 0x7A: code = kVK_F11
    case 0x7B: code = kVK_F12
    case 0x7C: code = kVK_F13
    case 0x7D: code = kVK_F14
    case 0x7E: code = kVK_F15
    case 0x7F: code = kVK_F16
    case 0x80: code = kVK_F17
    case 0x81: code = kVK_F18
    case 0x82: code = kVK_F19
    case 0x83: code = kVK_F20
    default: code = nil
    }
    return code.map(UInt32.init)
  }
}

@main
class AppDelegate: FlutterAppDelegate, UNUserNotificationCenterDelegate {
  static let loginWindowArg = "--osmium-loginwindow-agent"
  static let backgroundArg = "--osmium-background"
  static let isLoginWindowAgent = CommandLine.arguments.contains(loginWindowArg)
  static let isBackgroundAgent = !isLoginWindowAgent && CommandLine.arguments.contains(backgroundArg)
  static var isHeadlessLaunch: Bool { isLoginWindowAgent || isBackgroundAgent }

  static func exitIfDuplicateBackgroundAgent() {
    guard isBackgroundAgent, let bundleId = Bundle.main.bundleIdentifier else { return }
    let currentPid = ProcessInfo.processInfo.processIdentifier
    let hasRunningPeer = NSRunningApplication
      .runningApplications(withBundleIdentifier: bundleId)
      .contains { $0.processIdentifier != currentPid && !$0.isTerminated }
    if hasRunningPeer {
      // Exit cleanly (code 0) so launchd KeepAlive(SuccessfulExit=false) does not respawn.
      exit(0)
    }
  }

  private var fileTransferWindows: [String: FileTransferWindow] = [:]
  private var statusItem: NSStatusItem?
  private var sessionWindows: [String: SessionWindow] = [:]
  private var retainedWindow: NSWindow?
  private weak var lockedWindow: NSWindow?
  private var lockedWindowControls: NSWindow.StyleMask = []
  private var bossKeyHotKey: BossKeyHotKey?
  private var bossKeyHidden = false
  private var bossKeyHiddenWindows: [NSWindow] = []
  private weak var bossKeyPreviousKeyWindow: NSWindow?
  var keepsMenuBarItem: Bool { UserDefaults.standard.bool(forKey: "keepInMenuBar") }

  override func applicationWillFinishLaunching(_ notification: Notification) {
    Self.exitIfDuplicateBackgroundAgent()

    super.applicationWillFinishLaunching(notification)
    retainedWindow = mainFlutterWindow

    if Self.isLoginWindowAgent {
      NSApp.setActivationPolicy(.prohibited)
      mainFlutterWindow?.orderOut(nil)
      return
    }

    UNUserNotificationCenter.current().delegate = self
    updateMenuBar(keepsMenuBarItem || Self.isBackgroundAgent)
    bossKeyHotKey = BossKeyHotKey { [weak self] in
      self?.toggleBossKey()
    }
    if Self.isBackgroundAgent {
      mainFlutterWindow?.orderOut(nil)
    }
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    if Self.isHeadlessLaunch {
      mainFlutterWindow?.orderOut(nil)
    }
  }

  override func applicationWillTerminate(_ notification: Notification) {
    bossKeyHotKey?.dispose()
    bossKeyHotKey = nil
    super.applicationWillTerminate(notification)
  }

  override func applicationDidUnhide(_ notification: Notification) {
    if bossKeyHidden {
      restoreFromBossKey()
    }
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
      withCompletionHandler complete: @escaping (UNNotificationPresentationOptions) -> Void) {
    complete(notification.request.identifier.hasPrefix("osmium.message.") ? [.banner, .list] : [])
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if Self.isLoginWindowAgent {
      return false
    }
    if bossKeyHidden {
      restoreFromBossKey()
    } else if mainFlutterWindow?.isVisible == false {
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

  func setBossKey(modifiers: Int, keyCode: Int) -> Bool {
    if Self.isLoginWindowAgent {
      return false
    }
    if bossKeyHotKey == nil {
      bossKeyHotKey = BossKeyHotKey { [weak self] in
        self?.toggleBossKey()
      }
    }
    return bossKeyHotKey?.register(modifiers: modifiers, keyCode: keyCode) ?? false
  }

  func toggleBossKey() {
    if bossKeyHidden {
      restoreFromBossKey()
    } else {
      hideForBossKey()
    }
  }

  private func allManagedWindows() -> [NSWindow] {
    var result: [NSWindow] = []
    if let main = retainedWindow ?? mainFlutterWindow {
      result.append(main)
    }
    result.append(contentsOf: sessionWindows.values.map(\.windowRef))
    result.append(contentsOf: fileTransferWindows.values.map(\.windowRef))
    return result
  }

  private func notifyBossKeyHidden(_ hidden: Bool) {
    for session in sessionWindows.values {
      session.setBossKeyHidden(hidden)
    }
    NotificationCenter.default.post(
      name: .osmiumBossKeyHiddenChanged,
      object: nil,
      userInfo: ["hidden": hidden]
    )
  }

  private func hideForBossKey() {
    guard !bossKeyHidden else { return }
    let visible = allManagedWindows().filter { $0.isVisible || $0.isMiniaturized }
    guard !visible.isEmpty else { return }
    bossKeyHidden = true
    bossKeyPreviousKeyWindow = NSApp.keyWindow
    bossKeyHiddenWindows = visible
    notifyBossKeyHidden(true)
    for window in visible {
      window.orderOut(nil)
    }
    NSApp.hide(nil)
  }

  private func restoreFromBossKey() {
    guard bossKeyHidden else { return }
    bossKeyHidden = false
    let toRestore = bossKeyHiddenWindows
    let previousKey = bossKeyPreviousKeyWindow
    bossKeyHiddenWindows = []
    bossKeyPreviousKeyWindow = nil

    NSApp.unhide(nil)
    if toRestore.isEmpty {
      let window = retainedWindow ?? mainFlutterWindow
      if window?.isMiniaturized == true { window?.deminiaturize(nil) }
      window?.makeKeyAndOrderFront(nil)
    } else {
      for window in toRestore {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFront(nil)
      }
      if let previousKey, toRestore.contains(previousKey) {
        previousKey.makeKeyAndOrderFront(nil)
      } else {
        toRestore.first?.makeKeyAndOrderFront(nil)
      }
    }
    NSApp.activate(ignoringOtherApps: true)
    notifyBossKeyHidden(false)
  }

  @objc func showWindow() {
    if Self.isLoginWindowAgent {
      return
    }
    if bossKeyHidden {
      restoreFromBossKey()
      return
    }
    let window = retainedWindow ?? mainFlutterWindow
    (window as? MainFlutterWindow)?.allowPresentation()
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

  var windowRef: NSWindow { window }

  func setBossKeyHidden(_ hidden: Bool) {
    if ready { channel.invokeMethod("bossKeyHidden", arguments: hidden) }
  }

  func show() {
    window.center()
    plugin.prepareSessionWindow()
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

  var windowRef: NSWindow { window }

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
