import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/account_models.dart';
import 'package:osmium_mac/services/account/account_service.dart';
import 'package:osmium_mac/services/storage/secure_storage_service.dart';
import 'package:osmium_mac/services/storage/shell_credential_store.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);

  final ResponseBody Function(RequestOptions options) _handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Map<String, Object?> body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

void main() {
  test('ShellCredentialStore validates IDs, lists sorted files, and deletes', () async {
    expect(ShellCredentialStore.normalizeDeviceId(' 123 456 789 '), '123456789');
    expect(() => ShellCredentialStore.normalizeDeviceId('12345'), throwsArgumentError);
    expect(() => ShellCredentialStore.normalizeDeviceId('1234567890123'), throwsArgumentError);
    expect(() => ShellCredentialStore.normalizeDeviceId('../123456'), throwsArgumentError);
    expect(() => ShellCredentialStore.normalizeDeviceId('abc123456'), throwsArgumentError);

    final tempDir = await Directory.systemTemp.createTemp('osmium_shell_creds_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final store = ShellCredentialStore(directoryProvider: () async => tempDir);
    expect(await store.listDevices(), isEmpty);

    await File('${tempDir.path}${Platform.pathSeparator}987654321.bin').writeAsBytes([1]);
    await File('${tempDir.path}${Platform.pathSeparator}123456789.bin').writeAsBytes([2]);
    await File('${tempDir.path}${Platform.pathSeparator}ignored.txt').writeAsBytes([3]);
    await File('${tempDir.path}${Platform.pathSeparator}bad_id.bin').writeAsBytes([4]);

    expect(await store.listDevices(), ['123456789', '987654321']);

    await store.delete('123 456 789');
    expect(await store.listDevices(), ['987654321']);

    // Deleting a non-existent entry is a no-op.
    await store.delete('111222333');
    expect(await store.listDevices(), ['987654321']);
  });

  test('AccountService lists and deletes cloud shell credentials', () async {
    final adapter = _FakeAdapter((options) {
      if (options.method == 'GET' &&
          options.path == '/api/account/shell-credentials') {
        return _jsonResponse({
          'ok': true,
          'data': {
            'devices': ['123456789', ' 987654321 ', ''],
          },
        });
      }
      if (options.method == 'POST' &&
          options.path == '/api/account/shell-credentials/delete') {
        return _jsonResponse({'ok': true, 'data': {}});
      }
      return _jsonResponse({'ok': false, 'message': 'not found'}, statusCode: 404);
    });

    final dio = Dio(
      BaseOptions(
        baseUrl: 'https://example.invalid',
        validateStatus: (_) => true,
      ),
    )..httpClientAdapter = adapter;

    final futureExpiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final account = AccountService(
      SecureStorageService(),
      dio: dio,
      savedSession: AccountSessionData(
        userId: 'u1',
        email: 'user@example.com',
        username: 'user',
        stoken: 'stoken-1',
        stokenExpiresAtUnix: futureExpiry,
        ltoken: 'ltoken-1',
        ltokenExpiresAtUnix: futureExpiry,
      ),
    );
    addTearDown(account.dispose);

    final listRes = await account.listShellCredentials();
    expect(listRes.ok, isTrue);
    expect(listRes.data, ['123456789', '987654321']);
    expect(adapter.requests.last.headers['X-LToken'], 'ltoken-1');

    final delRes = await account.deleteShellCredential('123 456 789');
    expect(delRes.ok, isTrue);
    expect(adapter.requests.last.data, {'device_id': '123456789'});

    final loggedOut = AccountService(SecureStorageService(), dio: dio);
    addTearDown(loggedOut.dispose);
    final denied = await loggedOut.listShellCredentials();
    expect(denied.ok, isFalse);
    expect(denied.httpStatusCode, 401);
  });
}
