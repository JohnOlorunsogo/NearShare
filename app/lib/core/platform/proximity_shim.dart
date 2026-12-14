import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import '../engine/engine_models.dart';
import '../engine/engine_providers.dart';
import '../engine/engine_repository.dart';

/// Platform capabilities for BLE proximity discovery and NFC tap-to-pair.
@immutable
class ProximityCapabilities {
  const ProximityCapabilities({
    required this.supportsBle,
    required this.supportsNfcRead,
    required this.supportsNfcHce,
  });

  const ProximityCapabilities.none()
    : supportsBle = false,
      supportsNfcRead = false,
      supportsNfcHce = false;

  final bool supportsBle;
  final bool supportsNfcRead;
  final bool supportsNfcHce;

  bool get hasAny => supportsBle || supportsNfcRead || supportsNfcHce;
}

/// Platform channel bridge to Android (`ProximityController` + `NearShareHceService`)
/// and iOS (`IosProximityShim` CoreBluetooth + CoreNFC + thermalState).
class ProximityShim {
  ProximityShim(this._repo);

  static const _channel = MethodChannel('dev.nearshare.app/proximity');
  final EngineRepository _repo;
  final _log = Logger('ProximityShim');

  VoidCallback? onBleScanStopped;
  void Function(String peerName, String source)? onPeerDiscovered;

  void attachHandlers() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onBootstrapReceived':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final bytes = args['cbor'] as Uint8List;
          final source = (args['source'] as String?) ?? 'proximity';
          try {
            final outcome = await _repo.ingestProximityBootstrap(
              cbor: bytes,
              // NFC requires physical contact (<4cm), safe to trust; BLE still uses SAS.
              trust: source == 'nfc',
            );
            onPeerDiscovered?.call(outcome.peer.name, source);
          } catch (e) {
            _log.warning('Failed to ingest $source bootstrap: $e');
          }
        case 'onBatteryTempChanged':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final tempC = (args['tempC'] as num).toDouble();
          try {
            await _repo.setBatteryTempCelsius(tempC);
          } catch (e) {
            _log.fine('Thermal telemetry update skipped: $e');
          }
        case 'onBleScanStopped':
          onBleScanStopped?.call();
      }
      return null;
    });
  }

  Future<ProximityCapabilities> capabilities() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'capabilities',
      );
      if (raw == null) return const ProximityCapabilities.none();
      return ProximityCapabilities(
        supportsBle: raw['supportsBle'] == true,
        supportsNfcRead: raw['supportsNfcRead'] == true,
        supportsNfcHce: raw['supportsNfcHce'] == true,
      );
    } on MissingPluginException {
      return const ProximityCapabilities.none();
    }
  }

  Future<void> syncBootstrapPayload() async {
    final cbor = await _repo.encodeProximityBootstrap(ttlSecs: 300);
    try {
      await _channel.invokeMethod<void>('updateBootstrapPayload', {
        'cbor': Uint8List.fromList(cbor),
      });
    } on MissingPluginException {
      // Desktop platforms without BLE/NFC shim.
    }
  }

  Future<void> startBleProximity() async {
    attachHandlers();
    await syncBootstrapPayload();
    final c = _repo.proximityConstants();
    await _channel.invokeMethod<void>('startBleProximity', {
      'serviceUuid': c.bleServiceUuid,
      'charUuid': c.bleBootstrapCharUuid,
      'rssiThreshold': c.defaultRssiThresholdDbm,
      'timeoutSecs': c.bleScanTimeoutSecs,
    });
  }

  Future<void> stopBleProximity() async {
    try {
      await _channel.invokeMethod<void>('stopBleProximity');
    } on MissingPluginException {
      // Nothing to stop on desktop.
    }
  }

  Future<void> startNfcRead() async {
    attachHandlers();
    await syncBootstrapPayload();
    await _channel.invokeMethod<void>('startNfcRead');
  }

  Future<void> stopNfcRead() async {
    try {
      await _channel.invokeMethod<void>('stopNfcRead');
    } on MissingPluginException {
      // Nothing to stop on desktop.
    }
  }
}

final proximityShimProvider = Provider<ProximityShim>(
  (ref) => ProximityShim(ref.watch(engineRepositoryProvider)),
);
