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
  }) async {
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

  @override
  Future<List<TransferRecord>> getHistory({int limit = 50}) async =>
      List.unmodifiable(_history.take(limit));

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
