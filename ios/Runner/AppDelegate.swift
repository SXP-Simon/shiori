import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  UIDocumentPickerDelegate
{
  private var cinema: FlutterMethodChannel?
  private var ownsAudioSession = false
  private var exportResult: FlutterResult?
  private var originalBrightness: CGFloat?
  private var appliedBrightness: CGFloat?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    AniListCredentials.register(with: messenger)
    NotificationCenter.default.addObserver(
      self, selector: #selector(playerWillDeactivate(_:)),
      name: UIApplication.willResignActiveNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(audioInterrupted(_:)),
      name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance())
    let cinema = FlutterMethodChannel(name: "io.shiori.nouveau.shiori/cinema", binaryMessenger: messenger)
    self.cinema = cinema
    cinema
      .setMethodCallHandler { [weak self] call, result in
        guard let self else {
          result(FlutterError(code: "cinema_unavailable", message: "Player action unavailable", details: nil))
          return
        }
        switch call.method {
        case "supported":
          result(false)
        case "playback":
          let playing = (call.arguments as? [String: Any])?["playing"] as? Bool ?? false
          self.updateAudioSession(playing)
          result(true)
        case "save":
          self.exportFile(call.arguments, type: "png", result: result)
        case "getBrightness":
          result(Double(UIScreen.main.brightness))
        case "setBrightness":
          guard let value = (call.arguments as? NSNumber)?.doubleValue, value.isFinite else {
            result(FlutterError(code: "invalid_arg", message: "Expected brightness number", details: nil))
            return
          }
          // The default Flutter method channel runs on the main thread.
          // A queued write after deactivation would affect other apps.
          if UIApplication.shared.applicationState == .active {
            let screen = UIScreen.main
            if self.appliedBrightness != screen.brightness {
              self.originalBrightness = screen.brightness
            }
            screen.brightness = CGFloat(max(0.01, min(1.0, value)))
            self.appliedBrightness = screen.brightness
          }
          result(nil)
        case "resetBrightness":
          self.restoreBrightness()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    FlutterMethodChannel(name: "io.shiori.nouveau.shiori/updates", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "export" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let self else {
          result(FlutterError(code: "export_unavailable", message: "Cannot open Files", details: nil))
          return
        }
        self.exportFile(call.arguments, type: "ipa", result: result)
      }
    FlutterMethodChannel(name: "io.shiori.nouveau.shiori/clipboard", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "probeText" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let pasteboard = UIPasteboard.general
        guard pasteboard.hasStrings else {
          result(nil)
          return
        }
        let token = "i:\(pasteboard.changeCount)"
        let lastToken = (call.arguments as? [String: Any])?["lastToken"] as? String
        if lastToken == token {
          result(token)
          return
        }
        if #available(iOS 14.0, *) {
          pasteboard.detectPatterns(for: [.probableWebURL]) { detection in
            DispatchQueue.main.async {
              switch detection {
              case .success(let patterns) where patterns.contains(.probableWebURL):
                result(token)
              default:
                result(nil)
              }
            }
          }
        } else {
          result(token)
        }
      }
  }

  private func updateAudioSession(_ playing: Bool) {
    guard playing != ownsAudioSession else { return }
    let session = AVAudioSession.sharedInstance()
    if playing {
      do {
        try session.setCategory(.playback, mode: .moviePlayback)
        try session.setActive(true)
        ownsAudioSession = true
      } catch {
        cinema?.invokeMethod("interrupt", arguments: nil)
      }
    } else {
      ownsAudioSession = false
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  @objc private func audioInterrupted(_ notification: Notification) {
    guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
      type == AVAudioSession.InterruptionType.began.rawValue, ownsAudioSession
    else { return }
    // The system already deactivated the session. Only an explicit play can reacquire it.
    ownsAudioSession = false
    cinema?.invokeMethod("interrupt", arguments: nil)
  }

  @objc private func playerWillDeactivate(_ notification: Notification) {
    restoreBrightness()
  }

  private func restoreBrightness() {
    // Respect a later manual change in Control Center.
    if let originalBrightness, appliedBrightness == UIScreen.main.brightness {
      UIScreen.main.brightness = originalBrightness
    }
    originalBrightness = nil
    appliedBrightness = nil
  }

  private func exportFile(_ arguments: Any?, type: String, result: @escaping FlutterResult) {
    let fileManager = FileManager.default
    guard exportResult == nil,
      let arguments = arguments as? [String: Any],
      let path = arguments["path"] as? String, path.hasPrefix("/"),
      let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive }),
      let presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController,
      presenter.presentedViewController == nil
    else {
      result(FlutterError(code: "export_unavailable", message: "Cannot open Files", details: nil))
      return
    }
    let source = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    let appContainer = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .resolvingSymlinksInPath()
    guard source.path.hasPrefix(appContainer.path + "/"),
      source.pathExtension.lowercased() == type,
      (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
      fileManager.isReadableFile(atPath: source.path)
    else {
      result(FlutterError(code: "invalid_export", message: "File unavailable", details: nil))
      return
    }

    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forExporting: [source], asCopy: true)
    } else {
      picker = UIDocumentPickerViewController(urls: [source], in: .exportToService)
    }
    picker.delegate = self
    picker.modalPresentationStyle = .fullScreen
    exportResult = result
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finishExport(saved: !urls.isEmpty)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishExport(saved: false)
  }

  private func finishExport(saved: Bool) {
    let result = exportResult
    exportResult = nil
    result?(saved)
  }
}
