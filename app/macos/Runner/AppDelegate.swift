import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    super.application(application, open: urls)
    for url in urls {
      PairLinkInbox.shared.receive(url)
    }
  }
}

/// Keeps a `nearshare://pair` link until Dart asks for it, since a link can
/// arrive before the Flutter engine is running.
final class PairLinkInbox {
  static let shared = PairLinkInbox()

  private var pending: String?
  private var channel: FlutterMethodChannel?

  func attach(_ channel: FlutterMethodChannel) {
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "takePairLink":
        result(self?.pending)
        self?.pending = nil
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func receive(_ url: URL) {
    guard url.scheme?.lowercased() == "nearshare" else { return }
    pending = url.absoluteString
    channel?.invokeMethod("onPairLink", arguments: nil)
  }
}
