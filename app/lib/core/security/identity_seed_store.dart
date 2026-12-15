import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persists the device's 32-byte Ed25519 identity seed in OS secure storage
/// (Keychain on Apple platforms, Keystore on Android, libsecret/WinCred on desktop).
class IdentitySeedStore {
  IdentitySeedStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            mOptions: MacOsOptions(usesDataProtectionKeychain: false),
          );

  static const _seedKey = 'near_share_ed25519_seed_v1';
  final FlutterSecureStorage _storage;

  Future<List<int>> loadOrCreateSeed() async {
    final existing = await _storage.read(key: _seedKey);
    if (existing != null) {
      final decoded = base64Decode(existing);
      if (decoded.length == 32) {
        return decoded;
      }
    }
    final rng = Random.secure();
    final seed = List<int>.generate(32, (_) => rng.nextInt(256));
    await _storage.write(key: _seedKey, value: base64Encode(seed));
    return seed;
  }
}
