import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Local shell credential archive store, matching Windows `ShellCredentialStore`.
class ShellCredentialStore {
  ShellCredentialStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? _defaultDirectory;

  static final ShellCredentialStore instance = ShellCredentialStore();

  static final RegExp _deviceIdPattern = RegExp(r'^[0-9]{6,12}$');

  final Future<Directory> Function() _directoryProvider;

  static Future<Directory> _defaultDirectory() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}ShellCredentials');
  }

  /// Strips whitespace and validates a 6–12 digit Osmium device ID.
  static String normalizeDeviceId(String input) {
    final id = input.replaceAll(RegExp(r'\s+'), '');
    if (!_deviceIdPattern.hasMatch(id)) {
      throw ArgumentError.value(input, 'input', 'Invalid device identifier');
    }
    return id;
  }

  Future<List<String>> listDevices() async {
    final dir = await _directoryProvider();
    if (!await dir.exists()) return const [];
    final ids = <String>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      if (!name.toLowerCase().endsWith('.bin')) continue;
      final id = name.substring(0, name.length - 4);
      if (_deviceIdPattern.hasMatch(id)) {
        ids.add(id);
      }
    }
    ids.sort();
    return ids;
  }

  Future<void> delete(String deviceId) async {
    final id = normalizeDeviceId(deviceId);
    final dir = await _directoryProvider();
    if (!await dir.exists()) return;
    final file = File('${dir.path}${Platform.pathSeparator}$id.bin');
    if (await file.exists()) {
      await file.delete();
    }
  }
}
