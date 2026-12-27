import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import '../engine/engine_models.dart';

/// Receives files shared from other apps, and opens files that only Android can.
class ShareIntentShim {
  static const _channel = MethodChannel('dev.nearshare.app/share');
  final _log = Logger('ShareIntentShim');

  /// Calls [onShared] for the files that launched the app, if any, and for
  /// every later share.
  void listen(void Function(List<StagedFile> files) onShared) {
    Future<void> take() async {
      final files = await _takeShared();
      if (files.isNotEmpty) onShared(files);
    }

    // Android keeps the files until they are taken, so none is lost while the
    // app starts.
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShared') await take();
    });
    unawaited(take());
  }

  Future<List<StagedFile>> _takeShared() async {
    try {
      final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'takeShared',
      );
      return [
        for (final map in raw ?? const <Map<Object?, Object?>>[])
          StagedFile(
            location: map['location']! as String,
            name: map['name']! as String,
            size: (map['size'] as num?)?.toInt(),
          ),
      ];
    } on MissingPluginException {
      // Only Android shares files this way.
    } on PlatformException catch (e) {
      _log.warning('Could not read the shared files: ${e.message}');
    }
    return const [];
  }

  /// The name of a picked `content://` folder, if its provider tells.
  Future<String?> folderName(String location) =>
      _channel.invokeMethod<String>('folderName', {'location': location});

  /// Opens picked `content://` files, every file in picked `content://`
  /// folders, and plain paths among them, for sending.
  /// Throws if any of them can no longer be read.
  Future<List<SharedFdItem>> openFiles(List<String> locations) async {
    final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'openFiles',
      {'locations': locations},
    );
    return [
      for (final map in raw ?? const <Map<Object?, Object?>>[])
        SharedFdItem(
          fd: map['fd']! as int,
          name: map['name']! as String,
          size: (map['size']! as num).toInt(),
          relPath: map['relPath'] as String?,
        ),
    ];
  }

  /// Closes descriptors for items the user decided not to send.
  Future<void> closeFds(List<SharedFdItem> items) async {
    if (items.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('closeFds', {
        'fds': items.map((i) => i.fd).toList(growable: false),
      });
    } on MissingPluginException {
      // Only Android hands out descriptors.
    } on PlatformException catch (e) {
      _log.warning('Failed to close shared files: ${e.message}');
    }
  }
}

final shareIntentShimProvider = Provider<ShareIntentShim>(
  (ref) => ShareIntentShim(),
);
