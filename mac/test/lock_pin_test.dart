import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/account_models.dart';
import 'package:osmium_mac/core/models/host_status.dart';
import 'package:osmium_mac/services/account/account_service.dart';
import 'package:osmium_mac/services/session/lock_pin.dart';
import 'package:osmium_mac/services/storage/secure_storage_service.dart';

class _MemorySecrets implements LockPinSecretBackend {
  final Map<String, String> _data = {};

  @override
  Future<bool> containsKey({required String key}) async =>
      _data.containsKey(key);

  @override
  Future<void> delete({required String key}) async => _data.remove(key);

  @override
  Future<String?> read({required String key}) async => _data[key];

  @override
  Future<void> write({required String key, required String value}) async {
    _data[key] = value;
  }
}

AccountService _loggedInAccount() {
  final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return AccountService(
    SecureStorageService(),
    savedSession: AccountSessionData(
      userId: 'user-1',
      email: 'a@b.c',
      username: 'Tester',
      stoken: 'st',
      stokenExpiresAtUnix: nowSec + 3600,
      ltoken: 'lt',
      ltokenExpiresAtUnix: nowSec + 3600,
    ),
  );
}

void main() {
  test('LockPinStore validates, saves, removes, and scopes per device', () async {
    expect(LockPinStore.valid('1234'), isTrue);
    expect(LockPinStore.valid('123'), isFalse);
    expect(LockPinStore.valid('12ab'), isFalse);

    final backend = _MemorySecrets();
    final account = _loggedInAccount();
    final store = LockPinStore(account, '123456789', backend: backend);
    expect(store.current, isTrue);
    expect(await store.hasPin(), isFalse);

    await store.save('246810');
    expect(await store.hasPin(), isTrue);
    expect(await store.isPaused(), isFalse);

    await store.remove();
    expect(await store.hasPin(), isFalse);
  });

  test('LockPinAutofill prepares, sends on readyAt, and resumes on unlock', () async {
    final backend = _MemorySecrets();
    final account = _loggedInAccount();
    final store = LockPinStore(account, '123456789', backend: backend);
    await store.save('135790');

    var prepared = 0;
    int? sentReadyAt;
    String? sentPin;
    final notices = <String>[];

    final autofill = LockPinAutofill(
      store,
      () => true,
      () => prepared++,
      (readyAt, pin) {
        sentReadyAt = readyAt;
        sentPin = pin;
        return true;
      },
      notices.add,
    );

    autofill.update(
      const HostSessionStatusDto(
        screenLocked: true,
        secureDesktopActive: false,
        lockPinSupported: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(prepared, 1);

    autofill.update(
      const HostSessionStatusDto(
        screenLocked: true,
        secureDesktopActive: true,
        lockPinSupported: true,
        lockPinReadyAt: 998877,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(sentReadyAt, 998877);
    expect(sentPin, '135790');
    expect(await store.isPaused(), isTrue);

    autofill.update(
      const HostSessionStatusDto(
        screenLocked: false,
        secureDesktopActive: false,
        lockPinSupported: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(await store.isPaused(), isFalse);
    expect(notices, isEmpty);
  });
}
