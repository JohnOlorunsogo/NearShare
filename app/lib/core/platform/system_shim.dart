import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

/// Links opened from outside the app, the app's page in system settings, the
/// device's own name, and keeping the device awake.
class SystemShim {
  static const _channel = MethodChannel('dev.nearshare.app/system');
  final _log = Logger('SystemShim');

  /// Calls [onLink] for the link that launched the app, if any, and for every
  /// `nearshare://pair` link opened after that.
  void listenForPairLinks(void Function(String link) onLink) {
    Future<void> take() async {
      final link = await _invoke<String>('takePairLink');
      if (link != null) onLink(link);
    }

    // The platform keeps the link until it is taken, so none is delivered
    // twice and none is lost while the app starts.
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPairLink') await take();
    });
    unawaited(take());
  }

  /// The name the user knows this device by, or `null` where the platform has
  /// no better answer than the host name.
  Future<String?> deviceName() async {
    final name = (await _invoke<String>('deviceName'))?.trim();
    return name == null || name.isEmpty ? null : name;
  }

  Future<void> openAppSettings() => _invoke<void>('openAppSettings');

  /// Tells the system whether files are moving, so it does not put the device
  /// to sleep. Android has a foreground service for this instead.
  Future<void> setTransferring(bool on) =>
      _invoke<void>('setTransferring', {'on': on});

  Future<T?> _invoke<T>(String method, [Map<String, Object>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      _log.warning('$method failed: ${e.message}');
      return null;
    }
  }
}

final systemShimProvider = Provider<SystemShim>((ref) => SystemShim());

/// Whether this device can scan a code with its camera.
final canScanProvider = Provider<bool>(
  (ref) => Platform.isAndroid || Platform.isIOS,
);

/// A pairing link opened from outside the app that nobody has answered yet.
///
/// Anyone can make such a link, so it must be confirmed before it is used.
class PendingPairLink extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(systemShimProvider).listenForPairLinks((link) {
      if (ref.mounted) state = link;
    });
    return null;
  }

  /// Returns the waiting link and clears it.
  String? take() {
    final link = state;
    state = null;
    return link;
  }
}

final pendingPairLinkProvider = NotifierProvider<PendingPairLink, String?>(
  PendingPairLink.new,
);
