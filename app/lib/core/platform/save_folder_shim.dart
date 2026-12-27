import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

/// A folder for received files.
class SaveFolder {
  const SaveFolder({
    required this.label,
    required this.path,
    this.token,
    this.isStaged = false,
  });

  /// What the user knows the folder by.
  final String label;

  /// Where the engine writes.
  final String path;

  /// Finds the folder again after a restart. `null` for the standard folder.
  final String? token;

  /// Whether [path] only holds files until [SaveFolderShim.export] moves them,
  /// because Android does not let apps write to the folder directly.
  final bool isStaged;
}

/// Finds, picks and remembers the folder for received files.
class SaveFolderShim {
  static const _channel = MethodChannel('dev.nearshare.app/save_folder');
  final _log = Logger('SaveFolderShim');

  /// Where files go unless the user chooses a folder: Downloads, or on iOS the
  /// app's folder in the Files app.
  Future<SaveFolder> standard() async {
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final map = await _channel.invokeMapMethod<String, Object?>('standard');
        if (map != null) return _read(map);
      } catch (e) {
        _log.warning('No standard folder: $e');
      }
    }
    Directory? parent;
    try {
      parent = await getDownloadsDirectory();
    } catch (_) {}
    parent ??= await getApplicationDocumentsDirectory();
    final path = '${parent.path}${Platform.pathSeparator}NearShare';
    return SaveFolder(label: path, path: path);
  }

  /// Lets the user pick a folder. Returns `null` if they change their mind.
  Future<SaveFolder?> choose() async {
    if (_hasNativePicker) {
      final map = await _channel.invokeMapMethod<String, Object?>('choose');
      return map == null ? null : _read(map);
    }
    final uri = await FilePicker.pickDirectory();
    return uri == null ? null : _plain(uri.toFilePath());
  }

  /// Finds a folder chosen earlier, or `null` if it cannot be used now.
  Future<SaveFolder?> open(String token) async {
    if (!_hasNativePicker) {
      return await Directory(token).exists() ? _plain(token) : null;
    }
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('open', {
        'token': token,
      });
      return map == null ? null : _read(map);
    } catch (e) {
      _log.warning('Could not open the chosen folder: $e');
      return null;
    }
  }

  /// Gives up access to a folder that is no longer used.
  Future<void> release(String token) async {
    if (!_hasNativePicker) return;
    try {
      await _channel.invokeMethod<void>('release', {'token': token});
    } catch (e) {
      _log.warning('Could not release a folder: $e');
    }
  }

  /// Whether [export] ever has anything to do on this system.
  bool get exports => Platform.isAndroid;

  /// Moves complete files that are still in the app's own storage to [folder],
  /// or to [fallback] if that fails. Returns whether [folder] got them all.
  Future<bool> export(SaveFolder folder, SaveFolder fallback) async =>
      await _channel.invokeMethod<bool>('export', {
        'token': folder.isStaged ? folder.token : null,
        'path': folder.isStaged ? fallback.path : folder.path,
      }) ??
      true;

  bool get _hasNativePicker =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  SaveFolder _plain(String path) =>
      SaveFolder(label: path, path: path, token: path);

  SaveFolder _read(Map<String, Object?> map) => SaveFolder(
    label: map['label']! as String,
    path: map['path']! as String,
    token: map['token'] as String?,
    isStaged: map['staged'] as bool? ?? false,
  );
}

final saveFolderShimProvider = Provider<SaveFolderShim>(
  (ref) => SaveFolderShim(),
);
