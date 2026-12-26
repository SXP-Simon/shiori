import UIKit

// A simulator-only caller for the two app-to-app links. A fresh simulator
// asks for interactive confirmation when an external host uses simctl openurl.
@main
final class LinkCaller: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  private var sent = false

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let window = UIWindow(frame: UIScreen.main.bounds)
    window.rootViewController = UIViewController()
    window.makeKeyAndVisible()
    self.window = window
    return true
  }

  func applicationDidBecomeActive(_ application: UIApplication) {
    guard !sent else { return }
    sent = true
    let target = CommandLine.arguments.last == "warm" ? "character" : "anime"
    DispatchQueue.main.async {
      application.open(URL(string: "shiori://anilist/\(target)/1")!, options: [:]) { success in
        NSLog("Shiori smoke caller opened %@: %@", target, String(success))
      }
    }
  }
}
