import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import '../engine/engine_models.dart';

/// Receives files shared into Near Share from other apps via OS Share Sheets
/// (Android `ACTION_SEND` / `ACTION_SEND_MULTIPLE` -> detached `content://` FDs).
class ShareIntentShim {
  static const _channel = MethodChannel('dev.nearshare.app/share');
  final _log = Logger('ShareIntentShim');

  void listen(void Function(List<SharedFdItem> items) onShared) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedFds') {
        final rawList = (call.arguments as List?) ?? const [];
        final items = rawList
            .map((e) {
              final map = Map<String, dynamic>.from(e as Map);
              return SharedFdItem(
                fd: map['fd'] as int,
                name: map['name'] as String,
                size: (map['size'] as num).toInt(),
              );
            })
            .toList(growable: false);
        if (items.isNotEmpty) {
          onShared(items);
        }
      }
      return null;
    });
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

  /// Fetch any share payload that launched the app cold.
  Future<List<SharedFdItem>> consumeInitialSharedFds() async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'consumeInitialSharedFds',
      );
      if (raw == null) return const [];
      return raw
          .map((e) {
            final map = Map<String, dynamic>.from(e as Map);
            return SharedFdItem(
              fd: map['fd'] as int,
              name: map['name'] as String,
              size: (map['size'] as num).toInt(),
            );
          })
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (e) {
      _log.warning('Failed to consume initial share intent: ${e.message}');
      return const [];
    }
  }
}

final shareIntentShimProvider = Provider<ShareIntentShim>(
  (ref) => ShareIntentShim(),
);
