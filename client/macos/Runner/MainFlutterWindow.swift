import Cocoa
import WebKit
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private let sitePanel = SiteWebViewPanel()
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
    FlutterMethodChannel(name: "cadence/secret_box",
                         binaryMessenger: flutterViewController.engine.binaryMessenger)
      .setMethodCallHandler { call, result in
        SecretBoxChannel.handle(call, result)
      }
    FlutterMethodChannel(name: "cadence/site_webview",
                         binaryMessenger: flutterViewController.engine.binaryMessenger)
      .setMethodCallHandler { [weak self] call, result in
        self?.sitePanel.handle(call, result)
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

private final class SiteWebViewPanel: NSObject, NSWindowDelegate, WKNavigationDelegate {
  private var stores = [String: WKWebsiteDataStore]()
  private var panel: NSWindow?
  private var browser: WKWebView?
  private var reply: FlutterResult?
  private var entry: URL?
  private var clearing = false

  func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard call.method == "openSiteSession" || call.method == "clearSiteWebViewCookies" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: String],
          let key = args["partitionKey"], key.count == 64,
          key.allSatisfy({ "0123456789abcdef".contains($0) }) else {
      result(["status": "error", "errorCode": "invalidRequest"])
      return
    }
    guard reply == nil, !clearing else {
      result(["status": "error", "errorCode": "busy"])
      return
    }
    if call.method == "clearSiteWebViewCookies" {
      // Nonpersistent stores own no data outside the process.
      stores.removeValue(forKey: key)
      result(["status": "completed"])
      return
    }
    guard let raw = args["url"], raw.hasPrefix("https://"),
          raw.range(of: #"[\s\x00-\x1f\x7f-\x9f\x{feff}\\'"]|%(?:0[0-9a-f]|1[0-9a-f]|7f|c2%[89][0-9a-f])"#,
                    options: [.regularExpression, .caseInsensitive]) == nil,
          !raw.dropFirst(8).prefix(while: { !"/?#".contains($0) }).contains("%"),
          let url = URL(string: raw), let host = url.host, !host.isEmpty,
          url.user == nil, url.password == nil else {
      result(["status": "error", "errorCode": "invalidRequest"])
      return
    }
    let configuration = WKWebViewConfiguration()
    let store = stores[key] ?? WKWebsiteDataStore.nonPersistent()
    stores[key] = store
    configuration.websiteDataStore = store
    let window = NSWindow(contentRect: NSMakeRect(0, 0, 960, 760),
                          styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.title = args["title"] ?? host
    window.delegate = self
    let web = WKWebView(frame: NSMakeRect(0, 0, 960, 720), configuration: configuration)
    web.navigationDelegate = self
    web.autoresizingMask = [.width, .height]
    window.contentView?.addSubview(web)
    let actions = NSStackView(views: [
      NSButton(title: "刷新", target: self, action: #selector(refresh)),
      NSButton(title: "清除站点数据", target: self, action: #selector(clearSite)),
      NSButton(title: "完成并返回", target: self, action: #selector(done)),
    ])
    actions.frame = NSMakeRect(8, 724, 360, 32)
    actions.autoresizingMask = [.minYMargin]
    window.contentView?.addSubview(actions)
    panel = window
    browser = web
    entry = url
    reply = result
    window.center()
    window.makeKeyAndOrderFront(nil)
    web.load(URLRequest(url: url))
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    let scheme = action.request.url?.scheme?.lowercased()
    decisionHandler(scheme == "https" || scheme == "http" ? .allow : .cancel)
  }

  @objc private func refresh() {
    if !clearing { browser?.reload() }
  }

  @objc private func clearSite() {
    guard !clearing, let web = browser, let url = entry else { return }
    clearing = true
    web.stopLoading()
    web.configuration.websiteDataStore.removeData(
      ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast
    ) { [weak self, weak web] in
      self?.clearing = false
      web?.load(URLRequest(url: url))
    }
  }

  @objc private func done() {
    guard !clearing else { return }
    let callback = reply
    reply = nil
    panel?.close()
    callback?(["status": "completed"])
  }

  func windowWillClose(_ notification: Notification) {
    browser?.stopLoading()
    browser = nil
    panel = nil
    entry = nil
    let callback = reply
    reply = nil
    callback?(["status": "cancelled"])
  }
}
