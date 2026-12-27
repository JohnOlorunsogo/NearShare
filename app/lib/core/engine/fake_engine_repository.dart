import 'dart:async';

import 'engine_models.dart';
import 'engine_repository.dart';

/// In-memory fake `EngineRepository` for fast, deterministic widget tests.
class FakeEngineRepository implements EngineRepository {
  FakeEngineRepository({
    List<Peer> initialPeers = const [],
    List<TransferRecord> initialHistory = const [],
    List<KnownDevice> initialDevices = const [],
  }) : _peers = List.of(initialPeers),
       _history = List.of(initialHistory),
       _devices = List.of(initialDevices);

  final _controller = StreamController<EngineEvent>.broadcast();
  final List<Peer> _peers;
  final List<TransferRecord> _history;
  final List<KnownDevice> _devices;

  final List<String> cancelledTransferIds = [];
  final Map<String, bool> offerResponses = {};
  final Map<String, ({bool matches, bool trust})> sasResponses = {};
  String deviceName = 'Test Device';
  bool autoAcceptTrusted = false;

  void emit(EngineEvent event) => _controller.add(event);

  @override
  String engineVersion() => 'ns_core 0.1.0-fake';

  @override
  Future<EngineStartInfo> start({
    required List<int> seed,
    required String deviceName,
    required String deviceModel,
    required String dataDir,
    required String downloadDir,
    required bool enableMdns,
    required bool autoAcceptTrusted,
  }) async {
    this.deviceName = deviceName;
    this.autoAcceptTrusted = autoAcceptTrusted;
    return const EngineStartInfo(
      deviceId: 'fake0000device',
      pubkeyHex:
          '0000000000000000000000000000000000000000000000000000000000000000',
      port: 52188,
    );
  }

  @override
  Stream<EngineEvent> events() => _controller.stream;

  @override
  Future<List<Peer>> nearbyPeers() async => List.unmodifiable(_peers);

  @override
  Future<String> sendFiles({
    required String peerId,
    required List<String> filePaths,
    String? resumeId,
  }) async {
    resumedIds.add(resumeId);
    const tid = 'transfer-fake-1';
    emit(
      const TransferProgressEvent(
        transferId: tid,
        bytesDone: 512,
        totalBytes: 1024,
        filesDone: 0,
        totalFiles: 1,
        speedBps: 1024 * 1024,
      ),
    );
    return tid;
  }

  @override
  Future<void> confirmSas({
    required String sessionId,
    required bool matches,
    required bool trust,
  }) async {
    sasResponses[sessionId] = (matches: matches, trust: trust);
  }

  @override
  Future<void> respondOffer({
    required String transferId,
    required bool accept,
  }) async {
    offerResponses[transferId] = accept;
  }

  @override
  Future<void> cancelTransfer(String transferId) async {
    cancelledTransferIds.add(transferId);
    emit(TransferFinishedEvent(transferId: transferId, status: 'cancelled'));
  }

  String? downloadDir;

  @override
  Future<void> setDownloadDir(String dir) async => downloadDir = dir;

  @override
  Future<List<TransferRecord>> getHistory({int limit = 50}) async =>
      List.unmodifiable(_history.take(limit));

  @override
  Future<void> clearHistory() async => _history.clear();

  @override
  Future<void> forgetDevice(String deviceId) async =>
      _devices.removeWhere((d) => d.id == deviceId);

  @override
  Future<List<KnownDevice>> getDevices() async => List.unmodifiable(_devices);

  @override
  Future<void> setTrusted({
    required String deviceId,
    required bool trusted,
  }) async {
    for (var i = 0; i < _devices.length; i++) {
      final d = _devices[i];
      if (d.id == deviceId) {
        _devices[i] = KnownDevice(
          id: d.id,
          pubkeyHex: d.pubkeyHex,
          name: d.name,
          model: d.model,
          trusted: trusted,
          lastSeenEpochSec: d.lastSeenEpochSec,
        );
      }
    }
  }

  @override
  Future<void> renameDevice({
    required String deviceId,
    required String name,
  }) async {
    for (var i = 0; i < _devices.length; i++) {
      final d = _devices[i];
      if (d.id == deviceId) {
        _devices[i] = KnownDevice(
          id: d.id,
          pubkeyHex: d.pubkeyHex,
          name: name,
          model: d.model,
          trusted: d.trusted,
          lastSeenEpochSec: d.lastSeenEpochSec,
        );
      }
    }
  }

  @override
  Future<PairingQrInfo> createPairingQr({int ttlSecs = 300}) async {
    return PairingQrInfo(
      uri: 'nearshare://pair?v=1&d=fake_qr_payload',
      qrSize: 5,
      qrModules: List<bool>.generate(25, (i) => i.isEven),
      addrs: const ['192.168.1.10:52188'],
      expiresAtEpochSec: 2000000000,
    );
  }

  @override
  Future<PairingQrInfo> createHotspotPairingQr({
    required String ssid,
    required String psk,
    required String gateway,
    int ttlSecs = 600,
  }) async {
    return PairingQrInfo(
      uri: 'nearshare://pair?v=1&d=fake_hotspot_qr',
      qrSize: 5,
      qrModules: List<bool>.generate(25, (i) => i.isOdd),
      addrs: ['$gateway:52188'],
      expiresAtEpochSec: 2000000000,
      wifiQrUri: 'WIFI:T:WPA;S:$ssid;P:$psk;;',
      wifiQrSize: 5,
      wifiQrModules: List<bool>.generate(25, (i) => i.isEven),
    );
  }

  @override
  Future<PairingPreview> previewPairingLink(String uri) async =>
      const PairingPreview(id: 'qr-peer-1', name: 'QR Peer', model: 'android');

  @override
  Future<Peer> pairFromQr({required String uri, bool trust = true}) async {
    return (await pairFromQrDetailed(uri: uri, trust: trust)).peer;
  }

  @override
  Future<QrPairOutcome> pairFromQrDetailed({
    required String uri,
    bool trust = true,
  }) async {
    final peer = Peer(
      id: 'qr-peer-1',
      pubkeyHex: '11',
      name: 'QR Peer',
      model: 'android',
      addrs: const ['192.168.1.99:52188'],
      trusted: trust,
    );
    _peers.add(peer);
    emit(PeerFoundEvent(peer));
    emit(const PeerPairedEvent(peerId: 'qr-peer-1', peerName: 'QR Peer'));
    return QrPairOutcome(peer: peer);
  }

  @override
  Future<PinPairingInfo> startPinPairing({int ttlSecs = 300}) async {
    return const PinPairingInfo(
      pin: '731 592',
      addrs: ['192.168.1.10:52188'],
      expiresAtEpochSec: 2000000000,
    );
  }

  @override
  Future<void> stopPinPairing() async {}

  @override
  Future<Peer> pairWithPin({
    required String addr,
    required String pin,
    bool trust = true,
  }) async {
    final peer = Peer(
      id: 'pin-peer-1',
      pubkeyHex: '22',
      name: 'PIN Peer',
      model: 'macos',
      addrs: [addr],
      trusted: trust,
    );
    _peers.add(peer);
    emit(PeerFoundEvent(peer));
    emit(const PeerPairedEvent(peerId: 'pin-peer-1', peerName: 'PIN Peer'));
    return peer;
  }

  @override
  Future<String> sendFds({
    required String peerId,
    required List<SharedFdItem> fds,
    String? resumeId,
  }) async {
    resumedIds.add(resumeId);
    sentFds.addAll(fds);
    return resumeId ?? 'transfer-fd-1';
  }

  /// The `resumeId` of every send, which is `null` for a new one.
  final List<String?> resumedIds = [];

  /// Everything passed to [sendFds].
  final List<SharedFdItem> sentFds = [];

  bool _throttled = false;

  @override
  ProximityConstants proximityConstants() => const ProximityConstants(
    bleServiceUuid: '7e4f0001-8c2d-4a91-b3f0-9a1c5e2b7d01',
    bleBootstrapCharUuid: '7e4f0002-8c2d-4a91-b3f0-9a1c5e2b7d01',
    nfcAidHex: 'F04E5348415245',
    nfcMimeType: 'application/vnd.nearshare.pair',
    bleScanTimeoutSecs: 30,
    defaultRssiThresholdDbm: -65,
  );

  @override
  Future<List<int>> encodeProximityBootstrap({int ttlSecs = 120}) async =>
      const [1, 2, 3, 4];

  @override
  Future<PairingPreview> previewProximityBootstrap(List<int> cbor) async =>
      const PairingPreview(
        id: 'ble-peer-1',
        name: 'BLE Peer',
        model: 'android',
      );

  /// The trust asked for by every [ingestProximityBootstrap].
  final List<bool> proximityTrust = [];

  @override
  Future<QrPairOutcome> ingestProximityBootstrap({
    required List<int> cbor,
    bool trust = false,
  }) async {
    proximityTrust.add(trust);
    const peer = Peer(
      id: 'ble-peer-1',
      pubkeyHex: '44',
      name: 'BLE Peer',
      model: 'android',
      addrs: ['192.168.1.77:52188'],
      trusted: false,
    );
    _peers.add(peer);
    emit(const PeerFoundEvent(peer));
    return const QrPairOutcome(peer: peer);
  }

  @override
  Future<bool> setBatteryTempCelsius(double tempC) async {
    _throttled = tempC > 42.0;
    return _throttled;
  }

  @override
  Future<bool> isThermalThrottled() async => _throttled;

  @override
  Future<void> setDeviceName(String name) async {
    deviceName = name;
  }

  @override
  Future<void> setAutoAcceptTrusted(bool enabled) async {
    autoAcceptTrusted = enabled;
  }

  @override
  Future<void> pushExternalPeer({
    required String id,
    required String pubkeyHex,
    required String name,
    required String model,
    required List<String> addrs,
  }) async {
    final peer = Peer(
      id: id,
      pubkeyHex: pubkeyHex,
      name: name,
      model: model,
      addrs: addrs,
      trusted: false,
    );
    _peers.removeWhere((p) => p.id == id);
    _peers.add(peer);
    emit(PeerFoundEvent(peer));
  }

  @override
  Future<void> removeExternalPeer(String peerId) async {
    _peers.removeWhere((p) => p.id == peerId);
    emit(PeerLostEvent(peerId));
  }

  @override
  Future<void> shutdown() async {
    await _controller.close();
  }
}
