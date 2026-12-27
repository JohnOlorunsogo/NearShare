import 'engine_models.dart';

/// Abstract contract between the Flutter UI and the Rust core engine.
///
/// Production code uses `RustEngineRepository`; widget tests inject
/// `FakeEngineRepository`.
abstract class EngineRepository {
  String engineVersion();

  Future<EngineStartInfo> start({
    required List<int> seed,
    required String deviceName,
    required String deviceModel,
    required String dataDir,
    required String downloadDir,
    required bool enableMdns,
    required bool autoAcceptTrusted,
  });

  Stream<EngineEvent> events();

  Future<List<Peer>> nearbyPeers();

  /// Sends files and folders. [resumeId] continues that failed transfer, which
  /// must have had the same files in the same order.
  Future<String> sendFiles({
    required String peerId,
    required List<String> filePaths,
    String? resumeId,
  });

  Future<void> confirmSas({
    required String sessionId,
    required bool matches,
    required bool trust,
  });

  Future<void> respondOffer({required String transferId, required bool accept});

  Future<void> cancelTransfer(String transferId);

  /// Changes where files from transfers that start after this are saved.
  Future<void> setDownloadDir(String dir);

  Future<List<TransferRecord>> getHistory({int limit = 50});

  /// Forgets transfers that have ended. Received files are kept.
  Future<void> clearHistory();

  Future<List<KnownDevice>> getDevices();

  /// Forgets a device, its trust and the name the user gave it.
  Future<void> forgetDevice(String deviceId);

  Future<void> setTrusted({required String deviceId, required bool trusted});

  Future<void> renameDevice({required String deviceId, required String name});

  Future<PairingQrInfo> createPairingQr({int ttlSecs = 300});

  Future<PairingQrInfo> createHotspotPairingQr({
    required String ssid,
    required String psk,
    required String gateway,
    int ttlSecs = 600,
  });

  /// Reads a pairing link without pairing or trusting anything.
  Future<PairingPreview> previewPairingLink(String uri);

  Future<Peer> pairFromQr({required String uri, bool trust = true});

  Future<QrPairOutcome> pairFromQrDetailed({
    required String uri,
    bool trust = true,
  });

  Future<PinPairingInfo> startPinPairing({int ttlSecs = 300});

  Future<void> stopPinPairing();

  Future<Peer> pairWithPin({
    required String addr,
    required String pin,
    bool trust = true,
  });

  /// Like [sendFiles], for files that are already open.
  Future<String> sendFds({
    required String peerId,
    required List<SharedFdItem> fds,
    String? resumeId,
  });

  ProximityConstants proximityConstants();

  Future<List<int>> encodeProximityBootstrap({int ttlSecs = 120});

  /// Reads what a nearby device or tag sent, without pairing or trusting it.
  Future<PairingPreview> previewProximityBootstrap(List<int> cbor);

  Future<QrPairOutcome> ingestProximityBootstrap({
    required List<int> cbor,
    bool trust = false,
  });

  Future<bool> setBatteryTempCelsius(double tempC);

  Future<bool> isThermalThrottled();

  Future<void> setDeviceName(String name);

  Future<void> setAutoAcceptTrusted(bool enabled);

  Future<void> pushExternalPeer({
    required String id,
    required String pubkeyHex,
    required String name,
    required String model,
    required List<String> addrs,
  });

  Future<void> removeExternalPeer(String peerId);

  Future<void> shutdown();
}
