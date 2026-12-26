import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var navigation: FlutterMethodChannel?
  private var pendingLinks: [URL] = []
  private var navigatorReady = false

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)

    guard let controller = mainFlutterWindow?.contentViewController as? FlutterViewController else {
      return
    }
    let messenger = controller.engine.binaryMessenger
    AniListCredentials.register(with: messenger)

    navigation = FlutterMethodChannel(
      name: "flutter/navigation", binaryMessenger: messenger, codec: FlutterJSONMethodCodec.sharedInstance())
    let links = FlutterMethodChannel(
      name: "io.shiori.nouveau.shiori/deep_links", binaryMessenger: messenger)
    links.setMethodCallHandler { [weak self] call, result in
      guard call.method == "ready" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.navigatorReady = true
      self?.forwardLinks()
      if ProcessInfo.processInfo.environment["SHIORI_SMOKE_LAUNCH"] == "1" {
        FileHandle.standardOutput.write(Data("Shiori first frame ready\n".utf8))
      }
      result(nil)
    }
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      guard url.scheme?.lowercased() == "shiori", url.host?.lowercased() == "anilist",
        url.user == nil, url.password == nil, url.port == nil
      else {
        super.application(application, open: [url])
        continue
      }
      pendingLinks.append(url)
    }
    forwardLinks()
  }

  private func forwardLinks() {
    guard navigatorReady, let navigation else { return }
    for url in pendingLinks {
      navigation.invokeMethod("pushRouteInformation", arguments: ["location": url.absoluteString])
    }
    pendingLinks.removeAll()
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
