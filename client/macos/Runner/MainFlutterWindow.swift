import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private var chrome: FlutterMethodChannel!
  private var dragEvent: NSEvent?
  private var fullscreen = false
  private var maximized = false
  private var closePending = false

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    styleMask.insert(.fullSizeContentView)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = false
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      standardWindowButton(button)?.isHidden = true
    }
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    chrome = FlutterMethodChannel(
      name: "cadence/window_chrome", binaryMessenger: flutterViewController.engine.binaryMessenger)
    chrome.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    delegate = self
    super.awakeFromNib()
  }

  // Flutter recognizes a pan after the initial mouse-down has been dispatched.
  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown { dragEvent = event }
    if event.type == .leftMouseUp { dragEvent = nil }
    super.sendEvent(event)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "startDragging":
      if !fullscreen, let event = dragEvent {
        dragEvent = nil
        performDrag(with: event)
      }
    case "minimize":
      miniaturize(nil)
    case "toggleMaximize":
      if !fullscreen { zoom(nil) }
      result(isZoomed)
      return
    case "isMaximized":
      result(isZoomed)
      return
    case "close", "confirmClose":
      closePending = false
      result(nil)
      close()
      return
    case "setBrightness", "setFullscreenFlag":
      let brightness = call.method == "setBrightness"
      let key = brightness ? "isDark" : "fullscreen"
      guard let args = call.arguments as? [String: Any], let flag = args[key] as? Bool else {
        result(FlutterError(code: "invalid_arguments", message: "Expected boolean \(key)", details: nil))
        return
      }
      if brightness {
        appearance = NSAppearance(named: flag ? .darkAqua : .aqua)
      } else {
        fullscreen = flag
      }
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    result(nil)
  }

  private func notifyState() {
    maximized = isZoomed
    chrome.invokeMethod("windowStateChanged", arguments: [
      "isMaximized": maximized, "isFullscreen": fullscreen,
    ])
  }

  func windowDidResize(_ notification: Notification) {
    if maximized != isZoomed { notifyState() }
  }

  func windowWillEnterFullScreen(_ notification: Notification) {
    fullscreen = true
    notifyState()
  }

  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    fullscreen = false
    notifyState()
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    fullscreen = false
    notifyState()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if !closePending {
      closePending = true
      chrome.invokeMethod("closeRequested", arguments: nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(600)) { [weak self] in
        guard let self = self, self.closePending else { return }
        self.closePending = false
        self.close()
      }
    }
    return false
  }
}
