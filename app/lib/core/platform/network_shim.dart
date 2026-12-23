import 'dart:io';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import '../engine/engine_repository.dart';

/// Thin platform channel for OS-specific local networking primitives that Rust
/// cannot access directly:
/// - Android: `WifiManager.MulticastLock` so `mdns-sd` receives multicast packets.
/// - iOS: native `NWBrowser` / `NWListener` Bonjour shim feeding `EngineRepository.pushExternalPeer`.
class NetworkShim {
  NetworkShim(this._repository);

  static const _channel = MethodChannel('dev.nearshare.app/network');
  final EngineRepository _repository;
  final _log = Logger('NetworkShim');
  Map<String, Object>? _announcement;

  /// Lets multicast packets in. Call before the engine starts: replies to its
  /// first discovery queries are otherwise dropped, and later queries are
  /// spaced ever further apart.
  Future<void> prepare() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('acquireMulticastLock');
    } on MissingPluginException {
      _log.fine('MulticastLock handler not registered');
    } on PlatformException catch (e) {
      _log.warning('Failed to acquire MulticastLock: ${e.message}');
    }
  }

  Future<void> start({
    required String deviceId,
    required String pubkeyHex,
    required String deviceName,
    required String deviceModel,
    required int port,
  }) async {
    _channel.setMethodCallHandler(_handleNativeCall);

    if (Platform.isIOS || Platform.isMacOS) {
      await _announce({
        'id': deviceId,
        'fp': pubkeyHex,
        'name': deviceName,
        'model': deviceModel,
        'port': port,
      });
    }
  }

  /// Announces this device again under a new name.
  Future<void> updateDeviceName(String name) async {
    final current = _announcement;
    if (current == null) return;
    await _announce({...current, 'name': name});
  }

  Future<void> _announce(Map<String, Object> details) async {
    _announcement = details;
    try {
      await _channel.invokeMethod<void>('startBonjour', details);
    } on MissingPluginException {
      _log.fine('Apple Bonjour/AWDL shim not registered');
    } on PlatformException catch (e) {
      _log.warning('Failed to start Apple Bonjour/AWDL shim: ${e.message}');
    }
  }

  Future<void> stop() async {
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<void>('releaseMulticastLock');
      } catch (_) {}
    } else if (Platform.isIOS || Platform.isMacOS) {
      try {
        await _channel.invokeMethod<void>('stopBonjour');
      } catch (_) {}
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onPeerFound':
        final args = Map<String, dynamic>.from(call.arguments as Map);
        await _repository.pushExternalPeer(
          id: args['id'] as String,
          pubkeyHex: args['fp'] as String,
          name: args['name'] as String,
          model: args['model'] as String,
          addrs: List<String>.from(args['addrs'] as List),
        );
      case 'onPeerLost':
        final args = Map<String, dynamic>.from(call.arguments as Map);
        await _repository.removeExternalPeer(args['id'] as String);
    }
    return null;
  }
}
