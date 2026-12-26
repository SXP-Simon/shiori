import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  UIDocumentPickerDelegate
{
  private var exportResult: FlutterResult?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    AniListCredentials.register(with: messenger)
    FlutterMethodChannel(name: "io.shiori.nouveau.shiori/cinema", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "save" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let self else {
          result(FlutterError(code: "export_unavailable", message: "Cannot open Files", details: nil))
          return
        }
        self.exportFile(call.arguments, type: "png", result: result)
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
