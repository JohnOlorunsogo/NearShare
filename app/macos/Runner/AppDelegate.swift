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

/// Lets the user pick the folder for received files. The system only allows
/// writing there while access to it is open, and only remembers it by bookmark.
final class SaveFolderPicker: NSObject {
  static let shared = SaveFolderPicker()

  private var opened: [String: URL] = [:]

  func attach(_ channel: FlutterMethodChannel) {
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      let token = (call.arguments as? [String: Any])?["token"] as? String
      switch call.method {
      case "choose":
        self.choose(result)
      case "open":
        result(token.flatMap { self.open($0) })
      case "release":
        if let token, let url = self.opened.removeValue(forKey: token) {
          url.stopAccessingSecurityScopedResource()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func choose(_ result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = "Choose"
    panel.begin { response in
      result(response == .OK ? panel.url.map { self.remember($0) } : nil)
    }
  }

  private func remember(_ url: URL) -> Any {
    let access = url.startAccessingSecurityScopedResource()
    do {
      let bookmark = try url.bookmarkData(options: .withSecurityScope)
      let token = bookmark.base64EncodedString()
      if access { opened[token] = url }
      return describe(url, token: token)
    } catch {
      if access { url.stopAccessingSecurityScopedResource() }
      return FlutterError(
        code: "SAVE_FOLDER", message: error.localizedDescription, details: nil)
    }
  }

  /// Returns nil if the folder is gone or access to it was withdrawn.
  private func open(_ token: String) -> [String: Any]? {
    if let url = opened[token] { return describe(url, token: token) }
    var stale = false
    guard let bookmark = Data(base64Encoded: token),
      let url = try? URL(
        resolvingBookmarkData: bookmark,
        options: .withSecurityScope,
        bookmarkDataIsStale: &stale)
    else { return nil }
    let access = url.startAccessingSecurityScopedResource()
    guard FileManager.default.isWritableFile(atPath: url.path) else {
      if access { url.stopAccessingSecurityScopedResource() }
      return nil
    }
    // A stale bookmark works this once, and must then be replaced.
    let renewed = stale ? try? url.bookmarkData(options: .withSecurityScope) : nil
    let current = renewed?.base64EncodedString() ?? token
    if access { opened[current] = url }
    return describe(url, token: current)
  }

  private func describe(_ url: URL, token: String) -> [String: Any] {
    ["token": token, "label": url.path, "path": url.path]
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
      case "setTransferring":
        TransferKeeper.shared.set((call.arguments as? [String: Any])?["on"] as? Bool ?? false)
        result(nil)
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

/// Keeps the Mac from going to sleep by itself while files move.
final class TransferKeeper {
  static let shared = TransferKeeper()

  private var activity: NSObjectProtocol?

  func set(_ on: Bool) {
    if let activity { ProcessInfo.processInfo.endActivity(activity) }
    activity = on
      ? ProcessInfo.processInfo.beginActivity(
        options: .userInitiated, reason: "Transferring files")
      : nil
  }
}
