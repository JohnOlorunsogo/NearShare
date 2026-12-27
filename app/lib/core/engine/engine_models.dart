import 'package:flutter/foundation.dart';

/// Start-up metadata returned by the Rust core engine.
@immutable
class EngineStartInfo {
  const EngineStartInfo({
    required this.deviceId,
    required this.pubkeyHex,
    required this.port,
  });

  final String deviceId;
  final String pubkeyHex;
  final int port;
}

/// A nearby peer discovered over mDNS or an external platform shim.
@immutable
class Peer {
  const Peer({
    required this.id,
    required this.pubkeyHex,
    required this.name,
    required this.model,
    required this.addrs,
    required this.trusted,
  });

  final String id;
  final String pubkeyHex;
  final String name;
  final String model;
  final List<String> addrs;
  final bool trusted;

  Peer copyWith({bool? trusted, String? name, List<String>? addrs}) {
    return Peer(
      id: id,
      pubkeyHex: pubkeyHex,
      name: name ?? this.name,
      model: model,
      addrs: addrs ?? this.addrs,
      trusted: trusted ?? this.trusted,
    );
  }
}

/// A single file entry inside an incoming transfer offer.
@immutable
class FileOfferItem {
  const FileOfferItem({
    required this.id,
    required this.name,
    required this.size,
    this.mime,
  });

  final int id;
  final String name;
  final int size;
  final String? mime;
}

/// A known or trusted peer stored in SQLite.
@immutable
class KnownDevice {
  const KnownDevice({
    required this.id,
    required this.pubkeyHex,
    required this.name,
    required this.model,
    required this.trusted,
    required this.lastSeenEpochSec,
  });

  final String id;
  final String pubkeyHex;
  final String name;
  final String model;
  final bool trusted;
  final int lastSeenEpochSec;
}

/// A persisted file record belonging to a transfer.
@immutable
class TransferFile {
  const TransferFile({
    required this.transferId,
    required this.fileId,
    required this.name,
    required this.size,
    required this.path,
    required this.bytesDone,
    required this.status,
  });

  final String transferId;
  final int fileId;
  final String name;
  final int size;
  final String path;
  final int bytesDone;
  final String status;
}

/// A persisted transfer history record.
@immutable
class TransferRecord {
  const TransferRecord({
    required this.id,
    required this.peerId,
    required this.peerName,
    required this.direction,
    required this.status,
    required this.createdAtEpochSec,
    this.finishedAtEpochSec,
    required this.totalBytes,
    required this.files,
  });

  final String id;
  final String peerId;
  final String peerName;
  final String direction;
  final String status;
  final int createdAtEpochSec;
  final int? finishedAtEpochSec;
  final int totalBytes;
  final List<TransferFile> files;
}

/// Active SAS verification prompt requiring user confirmation.
@immutable
class SasPrompt {
  const SasPrompt({
    required this.sessionId,
    required this.peerId,
    required this.peerName,
    required this.sasCode,
    required this.isInitiator,
  });

  final String sessionId;
  final String peerId;
  final String peerName;
  final String sasCode;
  final bool isInitiator;
}

/// Incoming file offer awaiting user Accept or Decline.
@immutable
class IncomingOffer {
  const IncomingOffer({
    required this.transferId,
    required this.peerId,
    required this.peerName,
    required this.files,
    required this.totalBytes,
    required this.peerTrusted,
  });

  final String transferId;
  final String peerId;
  final String peerName;
  final List<FileOfferItem> files;
  final int totalBytes;
  final bool peerTrusted;
}

/// Live transfer progress state shown in the Transfers screen.
@immutable
class ActiveTransfer {
  const ActiveTransfer({
    required this.transferId,
    required this.peerName,
    required this.bytesDone,
    required this.totalBytes,
    required this.filesDone,
    required this.totalFiles,
    required this.speedBps,
    required this.status,
    this.isSend = true,
    this.speedSamples = const [],
    this.error,
  });

  /// A transfer about which nothing but its ID is known yet.
  const ActiveTransfer.unknown(String transferId)
    : this(
        transferId: transferId,
        peerName: unknownPeer,
        bytesDone: 0,
        totalBytes: 0,
        filesDone: 0,
        totalFiles: 0,
        speedBps: 0,
        status: 'in_progress',
      );

  /// Shown until the peer's real name is known.
  static const String unknownPeer = 'Nearby device';

  /// The [status] while received files move to the user's folder.
  static const String saving = 'saving';

  final String transferId;
  final String peerName;

  /// Whether this device is the sender.
  final bool isSend;
  final int bytesDone;
  final int totalBytes;
  final int filesDone;
  final int totalFiles;
  final int speedBps;
  final String status;
  final List<double> speedSamples;
  final String? error;

  /// Progress in `[0, 1]`. Unknown totals read as 0 until the transfer is done.
  double get fraction => totalBytes > 0
      ? (bytesDone / totalBytes).clamp(0.0, 1.0)
      : (status == 'completed' ? 1 : 0);

  /// Estimated time left, or `null` when it cannot be known yet.
  Duration? get timeLeft {
    if (isTerminal || speedBps <= 0 || totalBytes <= bytesDone) return null;
    return Duration(seconds: ((totalBytes - bytesDone) / speedBps).ceil());
  }

  /// Whether everything has arrived and only needs to be put in place.
  bool get isSaving => status == saving;

  bool get isTerminal =>
      status == 'completed' ||
      status == 'cancelled' ||
      status == 'failed' ||
      status == 'rejected';

  /// This transfer, running again after it had ended.
  ActiveTransfer restarted() => ActiveTransfer(
    transferId: transferId,
    peerName: peerName,
    isSend: isSend,
    bytesDone: bytesDone,
    totalBytes: totalBytes,
    filesDone: filesDone,
    totalFiles: totalFiles,
    speedBps: 0,
    status: isSend ? 'pending' : 'in_progress',
  );

  ActiveTransfer copyWith({
    String? peerName,
    bool? isSend,
    int? bytesDone,
    int? totalBytes,
    int? filesDone,
    int? totalFiles,
    int? speedBps,
    String? status,
    List<double>? speedSamples,
    String? error,
  }) {
    return ActiveTransfer(
      transferId: transferId,
      peerName: peerName ?? this.peerName,
      isSend: isSend ?? this.isSend,
      bytesDone: bytesDone ?? this.bytesDone,
      totalBytes: totalBytes ?? this.totalBytes,
      filesDone: filesDone ?? this.filesDone,
      totalFiles: totalFiles ?? this.totalFiles,
      speedBps: speedBps ?? this.speedBps,
      status: status ?? this.status,
      speedSamples: speedSamples ?? this.speedSamples,
      error: error ?? this.error,
    );
  }
}

/// Sealed union of events emitted by `EngineRepository.events()`.
sealed class EngineEvent {
  const EngineEvent();
}

final class PeerFoundEvent extends EngineEvent {
  const PeerFoundEvent(this.peer);
  final Peer peer;
}

final class PeerLostEvent extends EngineEvent {
  const PeerLostEvent(this.peerId);
  final String peerId;
}

final class SasRequiredEvent extends EngineEvent {
  const SasRequiredEvent(this.prompt);
  final SasPrompt prompt;
}

final class IncomingOfferEvent extends EngineEvent {
  const IncomingOfferEvent(this.offer);
  final IncomingOffer offer;
}

/// A transfer began, or one that had failed is being resumed.
final class TransferStartedEvent extends EngineEvent {
  const TransferStartedEvent({
    required this.transferId,
    required this.peerName,
    required this.isSend,
  });

  final String transferId;
  final String peerName;
  final bool isSend;
}

final class TransferProgressEvent extends EngineEvent {
  const TransferProgressEvent({
    required this.transferId,
    required this.bytesDone,
    required this.totalBytes,
    required this.filesDone,
    required this.totalFiles,
    required this.speedBps,
  });

  final String transferId;
  final int bytesDone;
  final int totalBytes;
  final int filesDone;
  final int totalFiles;
  final int speedBps;
}

final class TransferFinishedEvent extends EngineEvent {
  const TransferFinishedEvent({
    required this.transferId,
    required this.status,
    this.error,
  });

  final String transferId;
  final String status;
  final String? error;
}

final class PeerPairedEvent extends EngineEvent {
  const PeerPairedEvent({required this.peerId, required this.peerName});

  final String peerId;
  final String peerName;
}

/// Ephemeral Wi-Fi hotspot or Wi-Fi Direct credentials embedded in a QR code.
@immutable
class HotspotCredentials {
  const HotspotCredentials({
    required this.ssid,
    required this.psk,
    required this.gateway,
    required this.port,
  });

  final String ssid;
  final String psk;
  final String gateway;
  final int port;
}

/// Rust-generated QR pairing payload and boolean module matrix.
@immutable
class PairingQrInfo {
  const PairingQrInfo({
    required this.uri,
    required this.qrSize,
    required this.qrModules,
    required this.addrs,
    required this.expiresAtEpochSec,
    this.wifiQrUri,
    this.wifiQrSize,
    this.wifiQrModules,
  });

  final String uri;
  final int qrSize;
  final List<bool> qrModules;
  final List<String> addrs;
  final int expiresAtEpochSec;
  final String? wifiQrUri;
  final int? wifiQrSize;
  final List<bool>? wifiQrModules;
}

/// Result of pairing from a QR URI, including optional hotspot credentials.
@immutable
class QrPairOutcome {
  const QrPairOutcome({required this.peer, this.hotspot});

  final Peer peer;
  final HotspotCredentials? hotspot;
}

/// What a pairing link claims, read before the user agrees to pair.
///
/// [name] and [model] are whatever the link's author chose. Only [id] is
/// checked against the key that pairing would trust.
@immutable
class PairingPreview {
  const PairingPreview({
    required this.id,
    required this.name,
    required this.model,
    this.hotspotSsid,
  });

  final String id;
  final String name;
  final String model;

  /// Wi-Fi network the link asks this device to join, if any.
  final String? hotspotSsid;
}

/// BLE/NFC proximity constants exported from Rust as a single source of truth.
@immutable
class ProximityConstants {
  const ProximityConstants({
    required this.bleServiceUuid,
    required this.bleBootstrapCharUuid,
    required this.nfcAidHex,
    required this.nfcMimeType,
    required this.bleScanTimeoutSecs,
    required this.defaultRssiThresholdDbm,
  });

  final String bleServiceUuid;
  final String bleBootstrapCharUuid;
  final String nfcAidHex;
  final String nfcMimeType;
  final int bleScanTimeoutSecs;
  final int defaultRssiThresholdDbm;
}

/// Active 6-digit PIN pairing window metadata.
@immutable
class PinPairingInfo {
  const PinPairingInfo({
    required this.pin,
    required this.addrs,
    required this.expiresAtEpochSec,
  });

  final String pin;
  final List<String> addrs;
  final int expiresAtEpochSec;
}

/// An open file that only Android could open, handed over as a descriptor.
@immutable
class SharedFdItem {
  const SharedFdItem({
    required this.fd,
    required this.name,
    required this.size,
    this.relPath,
  });

  final int fd;
  final String name;
  final int size;

  /// Path inside a sent folder, starting with the folder's own name.
  final String? relPath;
}

/// A file or folder chosen on this device, waiting to be sent.
///
/// Two of these are equal if they are the same file.
@immutable
class StagedFile {
  const StagedFile({
    required this.location,
    required this.name,
    this.size,
    this.isFolder = false,
  });

  /// A file or folder at a normal filesystem [path].
  StagedFile.path(String path, {bool isFolder = false})
    : this(
        location: path,
        name: path
            .split(RegExp(r'[/\\]'))
            .lastWhere((s) => s.isNotEmpty, orElse: () => path),
        isFolder: isFolder,
      );

  /// A filesystem path, or on Android a `content://` address.
  final String location;
  final String name;
  final int? size;
  final bool isFolder;

  /// Whether only Android itself can open this, rather than the engine.
  bool get isContentUri => location.startsWith('content://');

  @override
  bool operator ==(Object other) =>
      other is StagedFile && other.location == location;

  @override
  int get hashCode => location.hashCode;
}

/// Format a byte count into a concise human-readable string (e.g., `12.4 MB`).
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var idx = 0;
  while (value >= 1024 && idx < units.length - 1) {
    value /= 1024;
    idx++;
  }
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[idx]}';
}
