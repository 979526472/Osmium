import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/account_models.dart';
import 'package:osmium_mac/core/models/touch_layout_models.dart';
import 'package:osmium_mac/services/account/account_service.dart';
import 'package:osmium_mac/services/storage/secure_storage_service.dart';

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

AccountService _makeAuthedAccount(_FakeAdapter adapter) {
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://example.invalid',
      validateStatus: (_) => true,
    ),
  )..httpClientAdapter = adapter;
  final futureExpiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  return AccountService(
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
}

void main() {
  test('TouchLayoutButtonLabels extracts, validates, and deep-copies labels', () {
    final original = <dynamic>[
      {'x': 0.2, 'y': 0.4, 'size': 0.12, 'label': 'Jump', 'keyLabel': 'Space'},
      {'x': 0.8, 'y': 0.6, 'size': 0.14, 'label': '   ', 'keyLabel': 'Fire'},
    ];

    final labels = TouchLayoutButtonLabels.extractEditableLabels(original);
    expect(labels, ['Jump', 'Fire']);

    expect(TouchLayoutButtonLabels.extractEditableLabels(const []), isNull);
    expect(TouchLayoutButtonLabels.extractEditableLabels(['bad']), isNull);
    expect(
      TouchLayoutButtonLabels.extractEditableLabels(
        List.generate(101, (i) => {'label': 'B$i'}),
      ),
      isNull,
    );

    expect(TouchLayoutButtonLabels.isValidLabel('Attack'), isTrue);
    expect(TouchLayoutButtonLabels.isValidLabel('  '), isFalse);
    expect(TouchLayoutButtonLabels.isValidLabel('a' * 33), isFalse);
    expect(TouchLayoutButtonLabels.isValidLabel('bad\nlabel'), isFalse);
    expect(TouchLayoutButtonLabels.isValidLabel('bad\x7flabel'), isFalse);

    final invalid = TouchLayoutButtonLabels.applyLabels(original, ['Jump', '']);
    expect(invalid.buttons, isNull);
    expect(invalid.invalidIndex, 1);

    final applied = TouchLayoutButtonLabels.applyLabels(original, [
      '  Dodge  ',
      'Shoot',
    ]);
    expect(applied.invalidIndex, isNull);
    expect(applied.buttons, isNotNull);
    expect((applied.buttons![0] as Map)['label'], 'Dodge');
    expect((applied.buttons![0] as Map)['x'], 0.2);
    expect((applied.buttons![1] as Map)['label'], 'Shoot');
    // Original map was not mutated.
    expect((original[0] as Map)['label'], 'Jump');
  });

  test('AccountService touch layout endpoints match server protocol', () async {
    final adapter = _FakeAdapter((options) {
      if (options.method == 'GET' &&
          options.path == '/api/account/touch-layouts?version=2') {
        return _jsonResponse({
          'ok': true,
          'data': {
            'revision': 7,
            'next_cursor': 'cur-2',
            'presets': [
              {
                'id': 'p1',
                'name': 'FPS',
                'builtIn': false,
                'buttons': [
                  {'x': 0.5, 'y': 0.5, 'label': 'Fire'},
                ],
              },
            ],
          },
        });
      }
      if (options.method == 'POST' &&
          options.path == '/api/account/touch-layouts') {
        final body = options.data as Map<String, dynamic>;
        if (body['revision'] == 1) {
          return _jsonResponse({
            'ok': false,
            'code': 4003,
            'message': 'conflict',
          }, statusCode: 409);
        }
        return _jsonResponse({'ok': true, 'data': {}});
      }
      if (options.method == 'GET' &&
          options.path ==
              '/api/account/layout-exchange?view=market&cursor=c1&q=fps&game=g1') {
        return _jsonResponse({
          'ok': true,
          'data': {
            'next': 'c2',
            'items': [
              {
                'id': 's1',
                'name': 'Pro FPS',
                'game': 'Apex',
                'uses': 120,
                'shares': 15,
              },
            ],
          },
        });
      }
      if (options.method == 'GET' &&
          options.path == '/api/account/layout-exchange?view=mine&id=s1') {
        return _jsonResponse({
          'ok': true,
          'data': {
            'id': 's1',
            'name': 'Pro FPS',
            'game': 'Apex',
            'description': 'Fast layout',
            'uses': 120,
            'shares': 15,
            'status': 'published',
            'layout': {
              'id': 's1',
              'name': 'Pro FPS',
              'builtIn': false,
              'buttons': [
                {'x': 0.3, 'y': 0.7, 'keyLabel': 'W'},
              ],
            },
          },
        });
      }
      if (options.method == 'GET' &&
          options.path ==
              '/api/account/layout-exchange?view=games&q=apex') {
        return _jsonResponse({
          'ok': true,
          'data': {
            'next': null,
            'items': [
              {'id': 'g1', 'name': 'Apex'},
            ],
          },
        });
      }
      if (options.method == 'POST' &&
          options.path == '/api/account/layout-exchange/import') {
        return _jsonResponse({'ok': true, 'data': {}});
      }
      if (options.method == 'POST' &&
          options.path == '/api/account/layout-exchange/delete') {
        return _jsonResponse({'ok': true, 'data': {}});
      }
      return _jsonResponse({'ok': false, 'message': 'not found'}, statusCode: 404);
    });

    final account = _makeAuthedAccount(adapter);
    addTearDown(account.dispose);

    final layouts = await account.getTouchLayouts();
    expect(layouts.ok, isTrue);
    expect(layouts.data!.revision, 7);
    expect(layouts.data!.nextCursor, 'cur-2');
    expect(layouts.data!.presets.single.name, 'FPS');
    expect(adapter.requests.last.headers['X-LToken'], 'ltoken-1');

    final conflict = await account.changeTouchLayout(revision: 1, removed: 'p1');
    expect(conflict.ok, isFalse);
    expect(conflict.code, 4003);

    final updated = await account.changeTouchLayout(
      revision: 7,
      layout: layouts.data!.presets.single.copyWith(name: 'FPS v2'),
    );
    expect(updated.ok, isTrue);
    expect((adapter.requests.last.data as Map)['revision'], 7);
    expect(((adapter.requests.last.data as Map)['upserts'] as List).length, 1);
    expect(((adapter.requests.last.data as Map)['removes'] as List), isEmpty);

    final feed = await account.getLayoutExchange(
      view: 'market',
      cursor: 'c1',
      search: 'fps',
      game: 'g1',
    );
    expect(feed.ok, isTrue);
    expect(feed.data!.next, 'c2');
    expect(feed.data!.items.single.uses, 120);

    final detail = await account.getSharedTouchLayout(view: 'mine', id: 's1');
    expect(detail.ok, isTrue);
    expect(detail.data!.status, 'published');
    expect(detail.data!.layout?.buttons.length, 1);

    final games = await account.getTouchLayoutGames(search: 'apex');
    expect(games.ok, isTrue);
    expect(games.data!.items.single.id, 'g1');

    final imp = await account.importTouchLayout(view: 'inbox', id: 's1');
    expect(imp.ok, isTrue);
    expect(adapter.requests.last.data, {'view': 'inbox', 'id': 's1'});

    final del = await account.deletePublishedTouchLayout('s1');
    expect(del.ok, isTrue);
    expect(adapter.requests.last.data, {'id': 's1'});

    final loggedOut = AccountService(SecureStorageService(), dio: Dio());
    addTearDown(loggedOut.dispose);
    final denied = await loggedOut.getTouchLayouts();
    expect(denied.ok, isFalse);
    expect(denied.httpStatusCode, 401);
  });
}
