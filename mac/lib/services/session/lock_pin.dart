import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:osmium_network/device_secrets.dart';

import '../../core/models/host_status.dart';
import '../../core/strings.dart';
import '../account/account_service.dart';

abstract interface class LockPinSecretBackend {
  Future<bool> containsKey({required String key});
  Future<String?> read({required String key});
  Future<void> write({required String key, required String value});
  Future<void> delete({required String key});
}

class _DeviceSecretsBackend implements LockPinSecretBackend {
  const _DeviceSecretsBackend();

  static const _storage = DeviceSecrets(
    FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
      mOptions: MacOsOptions(useDataProtectionKeyChain: false),
    ),
  );

  @override
  Future<bool> containsKey({required String key}) =>
      _storage.containsKey(key: key);

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

class LockPinStore {
  LockPinStore(
    this._account,
    this.deviceId, {
    LockPinSecretBackend? backend,
  }) : _backend = backend ?? const _DeviceSecretsBackend(),
       _baseUrl = _account.apiBaseUrl,
       _userId = _account.session?.userId ?? '';

  final AccountService _account;
  final String deviceId;
  final LockPinSecretBackend _backend;
  final String _baseUrl;
  final String _userId;

  late final String _key = _storageKey();
  String get _pausedKey => '${_key}_paused';

  String _storageKey() {
    final scope = jsonEncode([_baseUrl, _userId, deviceId]);
    return 'lock_pin_v1_${sha256.convert(utf8.encode(scope))}';
  }

  bool get current =>
      _userId.isNotEmpty &&
      _account.isLoggedIn &&
      _account.apiBaseUrl == _baseUrl &&
      _account.session?.userId == _userId;

  static bool valid(String pin) =>
      pin.length >= 4 && pin.length <= 127 && !pin.contains(RegExp('[^0-9]'));

  Future<bool> hasPin() => _backend.containsKey(key: _key);
  Future<bool> isPaused() => _backend.containsKey(key: _pausedKey);

  Future<void> save(String pin) async {
    if (!current || !valid(pin)) throw StateError('Invalid PIN context');
    await _backend.write(key: _key, value: pin);
    await _resume();
  }

  Future<void> remove() async {
    if (!current) return;
    await _backend.delete(key: _key);
    await _resume();
  }

  Future<void> _resume() => _backend.delete(key: _pausedKey);

  Future<String?> _take() async {
    if (!current || await isPaused()) return null;
    await _backend.write(key: _pausedKey, value: '1');
    final pin = await _backend.read(key: _key);
    return current && pin != null && valid(pin) ? pin : null;
  }
}

enum _Stage { initial, checking, preparing, reading, sent, done }

class LockPinAutofill {
  LockPinAutofill(
    this.store,
    this.active,
    this.prepare,
    this.send,
    this.notice,
  );

  final LockPinStore store;
  final bool Function() active;
  final void Function() prepare;
  final bool Function(int, String) send;
  final void Function(String) notice;
  _Stage _stage = _Stage.initial;
  Timer? _deadline;

  void cancelPending() {
    if (_stage != _Stage.sent && _stage != _Stage.done) stop();
  }

  void stop() {
    _deadline?.cancel();
    _stage = _Stage.done;
  }

  void _fail() {
    if (_stage == _Stage.done) return;
    final preparing = _stage == _Stage.preparing;
    stop();
    if (active()) {
      notice(
        preparing
            ? appStrings.lockPinOpenInputFailed
            : appStrings.lockPinAutofillFailed,
      );
    }
  }

  void update(HostSessionStatusDto host) {
    if (_stage == _Stage.done) return;
    if (!host.screenLocked) {
      final sent = _stage == _Stage.sent;
      stop();
      if (sent && store.current) unawaited(_confirmUnlock());
      return;
    }
    if (!active()) {
      stop();
      return;
    }
    if (_stage == _Stage.initial) {
      _stage = _Stage.checking;
      _deadline = Timer(const Duration(seconds: 10), _fail);
      unawaited(_check());
    } else if (host.lockPinReadyAt < 0) {
      _fail();
    } else if (_stage == _Stage.preparing &&
        host.secureDesktopActive &&
        host.lockPinReadyAt > 0) {
      _stage = _Stage.reading;
      unawaited(_fill(host.lockPinReadyAt));
    }
  }

  Future<void> _check() async {
    try {
      if (!await store.hasPin()) return stop();
      if (await store.isPaused()) {
        if (_stage == _Stage.checking && active()) {
          notice(appStrings.lockPinAutofillPausedNotice);
        }
        return stop();
      }
      if (_stage != _Stage.checking || !active()) return stop();
      _stage = _Stage.preparing;
      prepare();
    } catch (_) {
      _fail();
    }
  }

  Future<void> _fill(int readyAt) async {
    try {
      final pin = await store._take();
      if (_stage != _Stage.reading || !active()) return stop();
      if (pin == null || !send(readyAt, pin)) return _fail();
      _stage = _Stage.sent;
    } catch (_) {
      _fail();
    }
  }

  Future<void> _confirmUnlock() async {
    try {
      await store._resume();
    } catch (_) {
      if (active()) notice(appStrings.lockPinStateUpdateFailed);
    }
  }
}
