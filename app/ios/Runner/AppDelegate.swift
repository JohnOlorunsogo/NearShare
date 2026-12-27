import CoreBluetooth
import Darwin
import Flutter
import NetworkExtension
import UIKit
import UniformTypeIdentifiers
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var bonjourShim: BonjourShim?
  private var proximityShim: IosProximityShim?
  private var joinedSsid: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Notification buttons are answered in a second, windowless Flutter engine.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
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

    PairLinkInbox.shared.attach(
      FlutterMethodChannel(name: "dev.nearshare.app/system", binaryMessenger: messenger)
    )

    SaveFolderPicker.shared.attach(
      FlutterMethodChannel(name: "dev.nearshare.app/save_folder", binaryMessenger: messenger)
    )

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

    let proximityChannel = FlutterMethodChannel(
      name: "dev.nearshare.app/proximity",
      binaryMessenger: messenger
    )
    let prox = IosProximityShim(channel: proximityChannel)
    self.proximityShim = prox
    proximityChannel.setMethodCallHandler { call, result in
      prox.handle(call: call, result: result)
    }
  }
}

/// Lets the user pick the folder for received files. The system only allows
/// writing there while access to it is open, and only remembers it by bookmark.
final class SaveFolderPicker: NSObject, UIDocumentPickerDelegate {
  static let shared = SaveFolderPicker()

  private var opened: [String: URL] = [:]
  private var pending: FlutterResult?

  func attach(_ channel: FlutterMethodChannel) {
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      let token = (call.arguments as? [String: Any])?["token"] as? String
      switch call.method {
      case "standard":
        result(self.standard())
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

  /// The app's own folder in the Files app. iOS has no shared Downloads folder
  /// that apps may write to.
  private func standard() -> [String: Any] {
    let files = FileManager.default
    let documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
    // Earlier versions saved files where the Files app does not show them.
    let hidden = files.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("NearShare")
    for name in (try? files.contentsOfDirectory(atPath: hidden.path)) ?? []
    where !name.hasSuffix(".nspart") {
      try? files.moveItem(
        at: hidden.appendingPathComponent(name),
        to: documents.appendingPathComponent(name))
    }
    return [
      "label": "On My \(UIDevice.current.model) › Near Share",
      "path": documents.path,
    ]
  }

  private func choose(_ result: @escaping FlutterResult) {
    let window = UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } }
      .first
    guard pending == nil, let screen = window?.rootViewController else {
      result(FlutterError(code: "BUSY", message: "Cannot open the folder picker", details: nil))
      return
    }
    pending = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
    picker.delegate = self
    screen.present(picker, animated: true)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    pending?(urls.first.map { remember($0) })
    pending = nil
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pending?(nil)
    pending = nil
  }

  private func remember(_ url: URL) -> Any {
    let access = url.startAccessingSecurityScopedResource()
    do {
      let bookmark = try url.bookmarkData()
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
        bookmarkDataIsStale: &stale)
    else { return nil }
    let access = url.startAccessingSecurityScopedResource()
    guard FileManager.default.isWritableFile(atPath: url.path) else {
      if access { url.stopAccessingSecurityScopedResource() }
      return nil
    }
    // A stale bookmark works this once, and must then be replaced.
    let renewed = stale ? try? url.bookmarkData() : nil
    let current = renewed?.base64EncodedString() ?? token
    if access { opened[current] = url }
    return describe(url, token: current)
  }

  private func describe(_ url: URL, token: String) -> [String: Any] {
    ["token": token, "label": url.lastPathComponent, "path": url.path]
  }
}

/// Keeps the screen on while files move, and asks for the short extra time iOS
/// grants when the app goes to the background.
final class TransferKeeper {
  static let shared = TransferKeeper()

  private var task = UIBackgroundTaskIdentifier.invalid
  private var observers: [NSObjectProtocol] = []

  func set(_ on: Bool) {
    UIApplication.shared.isIdleTimerDisabled = on
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    end()
    guard on else { return }
    if UIApplication.shared.applicationState == .background { begin() }
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.begin() },
      center.addObserver(
        forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.end() },
    ]
  }

  private func begin() {
    guard task == .invalid else { return }
    task = UIApplication.shared.beginBackgroundTask(withName: "transfer") { [weak self] in
      self?.end()
    }
  }

  private func end() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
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
      case "deviceName":
        result(UIDevice.current.name)
      case "openAppSettings":
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
        result(nil)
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

/// Phase 4 iOS proximity & thermal telemetry shim:
/// - Foreground CoreBluetooth peripheral (custom 128-bit service UUID + CBOR GATT characteristic)
/// - 30-second bounded CoreBluetooth central scanner with RSSI threshold
/// - `ProcessInfo.thermalState` notifications mapped to Rust's 42°C thermal guardrail
private final class IosProximityShim: NSObject,
  CBPeripheralManagerDelegate,
  CBCentralManagerDelegate,
  CBPeripheralDelegate
{
  private let channel: FlutterMethodChannel
  private var serviceUuid = CBUUID(string: "7e4f0001-8c2d-4a91-b3f0-9a1c5e2b7d01")
  private var charUuid = CBUUID(string: "7e4f0002-8c2d-4a91-b3f0-9a1c5e2b7d01")
  private var rssiThreshold: Int = -65
  private var bootstrapData = Data()

  private var peripheralManager: CBPeripheralManager?
  private var centralManager: CBCentralManager?
  private var activePeripherals: [UUID: CBPeripheral] = [:]
  private var seenIds: Set<UUID> = []
  private var stopTimer: Timer?

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(onThermalStateChanged),
      name: ProcessInfo.thermalStateDidChangeNotification,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func onThermalStateChanged() {
    let tempC: Double
    switch ProcessInfo.processInfo.thermalState {
    case .serious, .critical:
      tempC = 43.5
    default:
      tempC = 35.0
    }
    DispatchQueue.main.async {
      self.channel.invokeMethod("onBatteryTempChanged", arguments: ["tempC": tempC])
    }
  }

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "capabilities":
      result([
        "supportsBle": true,
        // Android taps use a card format that iPhones cannot read as a tag.
        "supportsNfcRead": false,
        "supportsNfcHce": false,
      ])
    case "updateBootstrapPayload":
      if let args = call.arguments as? [String: Any],
        let typed = args["cbor"] as? FlutterStandardTypedData
      {
        bootstrapData = typed.data
      }
      result(nil)
    case "startBleProximity":
      if let args = call.arguments as? [String: Any] {
        if let s = args["serviceUuid"] as? String { serviceUuid = CBUUID(string: s) }
        if let c = args["charUuid"] as? String { charUuid = CBUUID(string: c) }
        if let r = args["rssiThreshold"] as? Int { rssiThreshold = r }
        let timeout = args["timeoutSecs"] as? Int ?? 30
        startBle(timeoutSecs: timeout)
      }
      result(nil)
    case "stopBleProximity":
      stopBle()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startBle(timeoutSecs: Int) {
    stopBle()
    seenIds.removeAll()
    peripheralManager = CBPeripheralManager(delegate: self, queue: nil)
    centralManager = CBCentralManager(delegate: self, queue: nil)
    stopTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(timeoutSecs), repeats: false) {
      [weak self] _ in
      self?.stopBle()
      self?.channel.invokeMethod("onBleScanStopped", arguments: nil)
    }
  }

  private func stopBle() {
    stopTimer?.invalidate()
    stopTimer = nil
    centralManager?.stopScan()
    for p in activePeripherals.values {
      centralManager?.cancelPeripheralConnection(p)
    }
    activePeripherals.removeAll()
    peripheralManager?.stopAdvertising()
    peripheralManager?.removeAllServices()
    centralManager = nil
    peripheralManager = nil
  }

  func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
    guard peripheral.state == .poweredOn else { return }
    let ch = CBMutableCharacteristic(
      type: charUuid,
      properties: [.read],
      value: nil,
      permissions: [.readable]
    )
    let svc = CBMutableService(type: serviceUuid, primary: true)
    svc.characteristics = [ch]
    peripheral.add(svc)
    // iOS only allows ServiceUUIDs + LocalName in foreground advertisements.
    peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [serviceUuid]])
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
    if request.characteristic.uuid == charUuid && request.offset <= bootstrapData.count {
      request.value = bootstrapData.subdata(in: request.offset..<bootstrapData.count)
      peripheral.respond(to: request, withResult: .success)
    } else {
      peripheral.respond(to: request, withResult: .invalidOffset)
    }
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard central.state == .poweredOn else { return }
    central.scanForPeripherals(withServices: [serviceUuid], options: nil)
  }

  func centralManager(
    _ central: CBCentralManager,
    didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    guard RSSI.intValue >= rssiThreshold else { return }
    guard seenIds.insert(peripheral.identifier).inserted else { return }
    activePeripherals[peripheral.identifier] = peripheral
    peripheral.delegate = self
    central.connect(peripheral, options: nil)
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    peripheral.discoverServices([serviceUuid])
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let svc = peripheral.services?.first(where: { $0.uuid == serviceUuid }) else {
      centralManager?.cancelPeripheralConnection(peripheral)
      return
    }
    peripheral.discoverCharacteristics([charUuid], for: svc)
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didDiscoverCharacteristicsFor service: CBService,
    error: Error?
  ) {
    guard let ch = service.characteristics?.first(where: { $0.uuid == charUuid }) else {
      centralManager?.cancelPeripheralConnection(peripheral)
      return
    }
    peripheral.readValue(for: ch)
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateValueFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    if let data = characteristic.value, !data.isEmpty {
      DispatchQueue.main.async {
        self.channel.invokeMethod(
          "onBootstrapReceived",
          arguments: ["cbor": FlutterStandardTypedData(bytes: data), "source": "ble"]
        )
      }
    }
    centralManager?.cancelPeripheralConnection(peripheral)
  }
}
