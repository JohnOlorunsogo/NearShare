import '../../src/rust/api/engine.dart' as frb;
import 'engine_models.dart';
import 'engine_repository.dart';

/// `EngineRepository` backed by the `ns_bridge` Rust crate via
/// `flutter_rust_bridge`.
class RustEngineRepository implements EngineRepository {
  @override
  String engineVersion() => frb.engineVersion();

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
    final res = await frb.startEngine(
      seed: seed,
      deviceName: deviceName,
      deviceModel: deviceModel,
      dataDir: dataDir,
      downloadDir: downloadDir,
      enableMdns: enableMdns,
      autoAcceptTrusted: autoAcceptTrusted,
    );
    return EngineStartInfo(
      deviceId: res.deviceId,
      pubkeyHex: res.pubkeyHex,
      port: res.port,
    );
  }

  @override
  Stream<EngineEvent> events() {
    return frb.subscribeEvents().map(_mapEvent);
  }

  @override
  Future<List<Peer>> nearbyPeers() async {
    final list = await frb.nearbyPeers();
    return list.map(_mapPeer).toList(growable: false);
  }

  @override
  Future<String> sendFiles({
    required String peerId,
    required List<String> filePaths,
    String? resumeId,
  }) {
    return frb.sendFiles(
      peerId: peerId,
      filePaths: filePaths,
      resumeId: resumeId,
    );
  }

  @override
  Future<void> confirmSas({
    required String sessionId,
    required bool matches,
    required bool trust,
  }) {
    return frb.confirmSas(sessionId: sessionId, matches: matches, trust: trust);
  }

  @override
  Future<void> respondOffer({
    required String transferId,
    required bool accept,
  }) {
    return frb.respondOffer(transferId: transferId, accept: accept);
  }

  @override
  Future<void> cancelTransfer(String transferId) {
    return frb.cancelTransfer(transferId: transferId);
  }

  @override
  Future<void> setDownloadDir(String dir) => frb.setDownloadDir(dir: dir);

  @override
  Future<List<TransferRecord>> getHistory({int limit = 50}) async {
    final list = await frb.getHistory(limit: limit);
    return list.map(_mapTransfer).toList(growable: false);
  }

  @override
  Future<List<KnownDevice>> getDevices() async {
    final list = await frb.getDevices();
    return list.map(_mapDevice).toList(growable: false);
  }

  @override
  Future<void> setTrusted({required String deviceId, required bool trusted}) {
    return frb.setTrusted(deviceId: deviceId, trusted: trusted);
  }

  @override
  Future<void> renameDevice({required String deviceId, required String name}) {
    return frb.renameDevice(deviceId: deviceId, name: name);
  }

  @override
  Future<PairingQrInfo> createPairingQr({int ttlSecs = 300}) async {
    final dto = await frb.createPairingQr(ttlSecs: BigInt.from(ttlSecs));
    return PairingQrInfo(
      uri: dto.uri,
      qrSize: dto.qrSize,
      qrModules: dto.qrModules,
      addrs: dto.addrs,
      expiresAtEpochSec: dto.expiresAt.toInt(),
    );
  }

  @override
  Future<PairingQrInfo> createHotspotPairingQr({
    required String ssid,
    required String psk,
    required String gateway,
    int ttlSecs = 600,
  }) async {
    final dto = await frb.createHotspotPairingQr(
      ssid: ssid,
      psk: psk,
      gateway: gateway,
      ttlSecs: BigInt.from(ttlSecs),
    );
    return PairingQrInfo(
      uri: dto.uri,
      qrSize: dto.qrSize,
      qrModules: dto.qrModules,
      addrs: dto.addrs,
      expiresAtEpochSec: dto.expiresAt.toInt(),
      wifiQrUri: dto.wifiQrUri,
      wifiQrSize: dto.wifiQrSize,
      wifiQrModules: dto.wifiQrModules,
    );
  }

  @override
  Future<PairingPreview> previewPairingLink(String uri) async =>
      _mapPreview(await frb.previewPairingUri(uri: uri));

  @override
  Future<Peer> pairFromQr({required String uri, bool trust = true}) async {
    final dto = await frb.pairFromQr(uri: uri, trust: trust);
    return _mapPeer(dto);
  }

  @override
  Future<QrPairOutcome> pairFromQrDetailed({
    required String uri,
    bool trust = true,
  }) async {
    final dto = await frb.pairFromQrDetailed(uri: uri, trust: trust);
    return QrPairOutcome(
      peer: _mapPeer(dto.peer),
      hotspot: dto.hotspot == null
          ? null
          : HotspotCredentials(
              ssid: dto.hotspot!.ssid,
              psk: dto.hotspot!.psk,
              gateway: dto.hotspot!.gateway,
              port: dto.hotspot!.port,
            ),
    );
  }

  @override
  Future<PinPairingInfo> startPinPairing({int ttlSecs = 300}) async {
    final dto = await frb.startPinPairing(ttlSecs: BigInt.from(ttlSecs));
    return PinPairingInfo(
      pin: dto.pin,
      addrs: dto.addrs,
      expiresAtEpochSec: dto.expiresAt.toInt(),
    );
  }

  @override
  Future<void> stopPinPairing() => frb.stopPinPairing();

  @override
  Future<Peer> pairWithPin({
    required String addr,
    required String pin,
    bool trust = true,
  }) async {
    final dto = await frb.pairWithPin(addr: addr, pin: pin, trust: trust);
    return _mapPeer(dto);
  }

  @override
  Future<String> sendFds({
    required String peerId,
    required List<SharedFdItem> fds,
    String? resumeId,
  }) {
    return frb.sendFds(
      peerId: peerId,
      resumeId: resumeId,
      fds: fds
          .map(
            (f) => frb.FdItemDto(
              fd: f.fd,
              name: f.name,
              size: BigInt.from(f.size),
              relPath: f.relPath,
            ),
          )
          .toList(growable: false),
    );
  }

  @override
  ProximityConstants proximityConstants() {
    final dto = frb.proximityConstants();
    return ProximityConstants(
      bleServiceUuid: dto.bleServiceUuid,
      bleBootstrapCharUuid: dto.bleBootstrapCharUuid,
      nfcAidHex: dto.nfcAidHex,
      nfcMimeType: dto.nfcMimeType,
      bleScanTimeoutSecs: dto.bleScanTimeoutSecs,
      defaultRssiThresholdDbm: dto.defaultRssiThresholdDbm,
    );
  }

  @override
  Future<List<int>> encodeProximityBootstrap({int ttlSecs = 120}) async {
    return frb.encodeProximityBootstrap(ttlSecs: BigInt.from(ttlSecs));
  }

  @override
  Future<PairingPreview> previewProximityBootstrap(List<int> cbor) async =>
      _mapPreview(await frb.previewProximityBootstrap(cbor: cbor));

  @override
  Future<void> clearHistory() => frb.clearHistory();

  @override
  Future<void> forgetDevice(String deviceId) =>
      frb.forgetDevice(deviceId: deviceId);

  @override
  Future<QrPairOutcome> ingestProximityBootstrap({
    required List<int> cbor,
    bool trust = false,
  }) async {
    final dto = await frb.ingestProximityBootstrap(cbor: cbor, trust: trust);
    return QrPairOutcome(
      peer: _mapPeer(dto.peer),
      hotspot: dto.hotspot == null
          ? null
          : HotspotCredentials(
              ssid: dto.hotspot!.ssid,
              psk: dto.hotspot!.psk,
              gateway: dto.hotspot!.gateway,
              port: dto.hotspot!.port,
            ),
    );
  }

  @override
  Future<bool> setBatteryTempCelsius(double tempC) {
    return frb.setBatteryTempCelsius(tempC: tempC);
  }

  @override
  Future<bool> isThermalThrottled() => frb.isThermalThrottled();

  @override
  Future<void> setDeviceName(String name) => frb.setDeviceName(name: name);

  @override
  Future<void> setAutoAcceptTrusted(bool enabled) =>
      frb.setAutoAcceptTrusted(enabled: enabled);

  @override
  Future<void> pushExternalPeer({
    required String id,
    required String pubkeyHex,
    required String name,
    required String model,
    required List<String> addrs,
  }) {
    return frb.pushExternalPeer(
      id: id,
      pubkeyHex: pubkeyHex,
      name: name,
      model: model,
      addrs: addrs,
    );
  }

  @override
  Future<void> removeExternalPeer(String peerId) =>
      frb.removeExternalPeer(peerId: peerId);

  @override
  Future<void> shutdown() => frb.shutdownEngine();

  PairingPreview _mapPreview(frb.PairingPreviewDto dto) => PairingPreview(
    id: dto.id,
    name: dto.name,
    model: dto.model,
    hotspotSsid: dto.hotspotSsid,
  );

  Peer _mapPeer(frb.PeerDto dto) => Peer(
    id: dto.id,
    pubkeyHex: dto.pubkeyHex,
    name: dto.name,
    model: dto.model,
    addrs: dto.addrs,
    trusted: dto.trusted,
  );

  KnownDevice _mapDevice(frb.KnownDeviceDto dto) => KnownDevice(
    id: dto.id,
    pubkeyHex: dto.pubkeyHex,
    name: dto.name,
    model: dto.model,
    trusted: dto.trusted,
    lastSeenEpochSec: dto.lastSeen.toInt(),
  );

  TransferRecord _mapTransfer(frb.TransferRecordDto dto) => TransferRecord(
    id: dto.id,
    peerId: dto.peerId,
    peerName: dto.peerName,
    direction: dto.direction,
    status: dto.status,
    createdAtEpochSec: dto.createdAt.toInt(),
    finishedAtEpochSec: dto.finishedAt?.toInt(),
    totalBytes: dto.totalBytes.toInt(),
    files: dto.files
        .map(
          (f) => TransferFile(
            transferId: f.transferId,
            fileId: f.fileId,
            name: f.name,
            size: f.size.toInt(),
            path: f.path,
            bytesDone: f.bytesDone.toInt(),
            status: f.status,
          ),
        )
        .toList(growable: false),
  );

  EngineEvent _mapEvent(frb.EngineEventDto dto) {
    return switch (dto.kind) {
      frb.EngineEventKind.peerFound => PeerFoundEvent(_mapPeer(dto.peer!)),
      frb.EngineEventKind.peerLost => PeerLostEvent(dto.peerId ?? ''),
      frb.EngineEventKind.sasRequired => SasRequiredEvent(
        SasPrompt(
          sessionId: dto.sessionId ?? '',
          peerId: dto.peerId ?? '',
          peerName: dto.peerName ?? 'Unknown',
          sasCode: dto.sasCode ?? '000 000',
          isInitiator: dto.isInitiator ?? false,
        ),
      ),
      frb.EngineEventKind.incomingOffer => IncomingOfferEvent(
        IncomingOffer(
          transferId: dto.transferId ?? '',
          peerId: dto.peerId ?? '',
          peerName: dto.peerName ?? 'Unknown',
          files: dto.files
              .map(
                (f) => FileOfferItem(
                  id: f.id,
                  name: f.name,
                  size: f.size.toInt(),
                  mime: f.mime,
                ),
              )
              .toList(growable: false),
          totalBytes: dto.totalBytes.toInt(),
          peerTrusted: dto.peerTrusted,
        ),
      ),
      frb.EngineEventKind.transferStarted => TransferStartedEvent(
        transferId: dto.transferId ?? '',
        peerName: dto.peerName ?? ActiveTransfer.unknownPeer,
        isSend: dto.isSend,
      ),
      frb.EngineEventKind.transferProgress => TransferProgressEvent(
        transferId: dto.transferId ?? '',
        bytesDone: dto.bytesDone.toInt(),
        totalBytes: dto.totalBytes.toInt(),
        filesDone: dto.filesDone,
        totalFiles: dto.totalFiles,
        speedBps: dto.speedBps.toInt(),
      ),
      frb.EngineEventKind.transferFinished => TransferFinishedEvent(
        transferId: dto.transferId ?? '',
        status: dto.status ?? 'failed',
        error: dto.error,
      ),
      frb.EngineEventKind.peerPaired => PeerPairedEvent(
        peerId: dto.peerId ?? '',
        peerName: dto.peerName ?? 'Peer',
      ),
    };
  }
}
