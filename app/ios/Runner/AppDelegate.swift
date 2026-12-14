import Darwin
import Flutter
import NetworkExtension
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var bonjourShim: BonjourShim?
  private var joinedSsid: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()

    let channel = FlutterMethodChannel(
      name: "dev.nearshare.app/network",
      binaryMessenger: messenger
    )
    let shim = BonjourShim(channel: channel)
    self.bonjourShim = shim
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "startBonjour":
        guard let args = call.arguments as? [String: Any],
          let id = args["id"] as? String,
          let fp = args["fp"] as? String,
          let name = args["name"] as? String,
          let model = args["model"] as? String,
          let port = args["port"] as? Int
        else {
          result(FlutterError(code: "BAD_ARGS", message: "Missing Bonjour args", details: nil))
          return
        }
        shim.start(id: id, fp: fp, name: name, model: model, port: port)
        result(nil)
      case "stopBonjour":
        shim.stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let directLinkChannel = FlutterMethodChannel(
      name: "dev.nearshare.app/direct_link",
      binaryMessenger: messenger
    )
    directLinkChannel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "capabilities":
        result([
          "canHostHotspot": false,
          "canHostWifiDirect": false,
          "canJoinHotspot": true,
          "supportsAwdl": true,
        ])
      case "joinHotspot":
        guard let args = call.arguments as? [String: Any],
          let ssid = args["ssid"] as? String,
          let psk = args["psk"] as? String
        else {
          result(FlutterError(code: "BAD_ARGS", message: "Missing ssid or psk", details: nil))
          return
        }
        let config = NEHotspotConfiguration(ssid: ssid, passphrase: psk, isWEP: false)
        config.joinOnce = true
        NEHotspotConfigurationManager.shared.apply(config) { error in
          if let error = error {
            result(
              FlutterError(
                code: "JOIN_FAILED",
                message: error.localizedDescription,
                details: nil
              )
            )
          } else {
            self?.joinedSsid = ssid
            result(true)
          }
        }
      case "disconnectHotspot":
        if let ssid = self?.joinedSsid {
          NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
          self?.joinedSsid = nil
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Native iOS Bonjour advertiser + browser (`_nearshare._udp.`) that avoids
/// requiring Apple's restricted `com.apple.developer.networking.multicast`
/// entitlement.
private final class BonjourShim: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private let channel: FlutterMethodChannel
  private var ownId: String = ""
  private var publishedService: NetService?
  private var browser: NetServiceBrowser?
  private var resolving: [NetService] = []
  private var serviceNameToId: [String: String] = [:]

  init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  func start(id: String, fp: String, name: String, model: String, port: Int) {
    stop()
    ownId = id

    let service = NetService(
      domain: "local.",
      type: "_nearshare._udp.",
      name: "ns-\(id)",
      port: Int32(port)
    )
    let txt: [String: Data] = [
      "id": Data(id.utf8),
      "fp": Data(fp.utf8),
      "name": Data(name.utf8),
      "model": Data(model.utf8),
      "v": Data("1".utf8),
    ]
    service.includesPeerToPeer = true
    service.setTXTRecord(NetService.data(fromTXTRecord: txt))
    service.publish()
    publishedService = service

    let browser = NetServiceBrowser()
    browser.includesPeerToPeer = true
    browser.delegate = self
    browser.searchForServices(ofType: "_nearshare._udp.", inDomain: "local.")
    self.browser = browser
  }

  func stop() {
    browser?.stop()
    browser = nil
    publishedService?.stop()
    publishedService = nil
    resolving.removeAll()
    serviceNameToId.removeAll()
  }

  func netServiceBrowser(
    _ browser: NetServiceBrowser,
    didFind service: NetService,
    moreComing: Bool
  ) {
    service.delegate = self
    resolving.append(service)
    service.resolve(withTimeout: 5.0)
  }

  func netServiceBrowser(
    _ browser: NetServiceBrowser,
    didRemove service: NetService,
    moreComing: Bool
  ) {
    if let peerId = serviceNameToId.removeValue(forKey: service.name) {
      DispatchQueue.main.async {
        self.channel.invokeMethod("onPeerLost", arguments: ["id": peerId])
      }
    }
  }

  func netServiceDidResolveAddress(_ sender: NetService) {
    guard let txtData = sender.txtRecordData() else { return }
    let dict = NetService.dictionary(fromTXTRecord: txtData)
    guard
      let idData = dict["id"], let id = String(data: idData, encoding: .utf8),
      id != ownId,
      let fpData = dict["fp"], let fp = String(data: fpData, encoding: .utf8)
    else { return }

    let name = dict["name"].flatMap { String(data: $0, encoding: .utf8) } ?? sender.name
    let model = dict["model"].flatMap { String(data: $0, encoding: .utf8) } ?? "unknown"
    let port = sender.port
    let addrs = extractSocketAddrs(from: sender.addresses ?? [], port: port)
    guard !addrs.isEmpty else { return }

    serviceNameToId[sender.name] = id
    DispatchQueue.main.async {
      self.channel.invokeMethod(
        "onPeerFound",
        arguments: [
          "id": id,
          "fp": fp,
          "name": name,
          "model": model,
          "addrs": addrs,
        ]
      )
    }
  }

  private func extractSocketAddrs(from rawAddresses: [Data], port: Int) -> [String] {
    var result: [String] = []
    for data in rawAddresses {
      data.withUnsafeBytes { ptr in
        guard let base = ptr.baseAddress?.assumingMemoryBound(to: sockaddr.self) else { return }
        if base.pointee.sa_family == sa_family_t(AF_INET) {
          var addr = ptr.load(as: sockaddr_in.self)
          var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
          if inet_ntop(AF_INET, &addr.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
            result.insert("\(String(cString: buf)):\(port)", at: 0)
          }
        } else if base.pointee.sa_family == sa_family_t(AF_INET6) {
          var addr = ptr.load(as: sockaddr_in6.self)
          var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
          if inet_ntop(AF_INET6, &addr.sin6_addr, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
            result.append("[\(String(cString: buf))]:\(port)")
          }
        }
      }
    }
    return result
  }
}
