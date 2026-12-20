import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

const desktopId = 'app.messagebridge.desktop';

/// A platform keyring only. A locked or missing keyring must not trigger a
/// cleartext fallback, and account names must not appear in keyring labels.
final class SecureStore implements KeyValueStore {
  SecureStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(
      mOptions: MacOsOptions(
        accountName: '$desktopId.v1',
        usesDataProtectionKeychain: false,
        accessibility: KeychainAccessibility.first_unlock_this_device,
        synchronizable: false,
      ),
    ),
  }) : _storage = storage;
  final FlutterSecureStorage _storage;

  String _key(String key) =>
      '$desktopId.v1.${sha256.convert(utf8.encode(key))}';

  @override
  Future<String?> read(String key) => _storage.read(key: _key(key));

  @override
  Future<void> write(String key, String value) async {
    final name = _key(key);
    await _storage.write(key: name, value: value);
    if (await _storage.read(key: name) != value) {
      throw StateError('系统安全存储写入失败。');
    }
  }

  @override
  Future<void> delete(String key) async {
    final name = _key(key);
    await _storage.delete(key: name);
    if (await _storage.read(key: name) != null) {
      throw StateError('系统安全存储清理失败。');
    }
  }
}

/// Non-sensitive settings only. Sessions, hooks and favorite IDs use SecureStore.
final class PreferenceStore implements KeyValueStore {
  final _preferences = SharedPreferencesAsync();
  String _key(String key) => '$desktopId.${sha256.convert(utf8.encode(key))}';

  @override
  Future<String?> read(String key) => _preferences.getString(_key(key));

  @override
  Future<void> write(String key, String value) =>
      _preferences.setString(_key(key), value);

  @override
  Future<void> delete(String key) => _preferences.remove(_key(key));
}
