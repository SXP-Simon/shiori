import Cocoa
import CoreVideo
import FlutterMacOS
import OpenGL

@main
class AppDelegate: FlutterAppDelegate {
  private var navigation: FlutterMethodChannel?
  private var pendingLinks: [URL] = []
  private var navigatorReady = false
  private lazy var supportsAcceleratedVideo = AppDelegate.probeAcceleratedVideo()

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)

    guard let controller = mainFlutterWindow?.contentViewController as? FlutterViewController else {
      return
    }
    let messenger = controller.engine.binaryMessenger
    AniListCredentials.register(with: messenger)

    FlutterMethodChannel(name: "io.shiori.nouveau.shiori/cinema", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "supportsAcceleratedVideo" else {
          result(FlutterMethodNotImplemented)
          return
        }
        result(self?.supportsAcceleratedVideo ?? false)
      }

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

  private static func probeAcceleratedVideo() -> Bool {
    // Match media_kit_video 2.0.1's OpenGLHelpers. It assumes that these
    // allocations succeed, but virtual Macs can lack an accelerated renderer.
    let attributes: [CGLPixelFormatAttribute] = [
      kCGLPFAOpenGLProfile,
      CGLPixelFormatAttribute(kCGLOGLPVersion_3_2_Core.rawValue),
      kCGLPFAAccelerated,
      kCGLPFADoubleBuffer,
      kCGLPFAColorSize, CGLPixelFormatAttribute(rawValue: 64),
      kCGLPFAColorFloat,
      kCGLPFABackingStore,
      kCGLPFAAllowOfflineRenderers,
      kCGLPFASupportsAutomaticGraphicsSwitching,
      CGLPixelFormatAttribute(rawValue: 0),
    ]

    var format: CGLPixelFormatObj?
    var formatCount: GLint = 0
    let formatStatus = CGLChoosePixelFormat(attributes, &format, &formatCount)
    guard let format else { return false }
    defer { CGLReleasePixelFormat(format) }
    guard formatStatus == kCGLNoError else { return false }

    var context: CGLContextObj?
    let contextStatus = CGLCreateContext(format, nil, &context)
    guard let context else { return false }
    defer { CGLReleaseContext(context) }
    guard contextStatus == kCGLNoError else { return false }

    var cache: CVOpenGLTextureCache?
    let cacheStatus = CVOpenGLTextureCacheCreate(
      kCFAllocatorDefault, nil, context, format, nil, &cache)
    guard cacheStatus == kCVReturnSuccess, let cache else { return false }
    CVOpenGLTextureCacheFlush(cache, 0)
    return true
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      guard url.scheme?.lowercased() == "shiori",
        let host = url.host?.lowercased(), host == "anilist" || host == "bangumi",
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
