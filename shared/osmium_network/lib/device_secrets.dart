import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';

class DeviceSecrets {
  const DeviceSecrets(this._storage);

  final FlutterSecureStorage _storage;

  FlutterSecureStoragePlatform? get _harmony =>
      Platform.operatingSystem == 'ohos'
      ? FlutterSecureStoragePlatform.instance
      : null;

  Future<String?> read({required String key}) =>
      _harmony?.read(key: key, options: const {}) ?? _storage.read(key: key);

  Future<bool> containsKey({required String key}) =>
      _harmony?.containsKey(key: key, options: const {}) ??
      _storage.containsKey(key: key);

  Future<void> write({required String key, required String value}) =>
      _harmony?.write(key: key, value: value, options: const {}) ??
      _storage.write(key: key, value: value);

  Future<void> delete({required String key}) =>
      _harmony?.delete(key: key, options: const {}) ??
      _storage.delete(key: key);
}
