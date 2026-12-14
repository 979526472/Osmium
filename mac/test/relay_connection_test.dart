import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/services/session/community_relay_connection.dart';

void main() {
  test(
    'openVerifiedRelaySocket falls back to legacy socket when pinned address is non-IPv4',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      unawaited(
        server.forEach((req) async {
          final ws = await WebSocketTransformer.upgrade(req);
          await ws.close();
        }),
      );

      final uri = Uri.parse('ws://127.0.0.1:${server.port}/relay');
      final socket = await openVerifiedRelaySocket(
        uri,
        '::1',
        () => WebSocket.connect(uri.toString()),
        null,
      );
      await socket.close();
    },
  );

  test(
    'openVerifiedRelaySocket falls back to legacy socket when pinned IPv4 fails',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      unawaited(
        server.forEach((req) async {
          final ws = await WebSocketTransformer.upgrade(req);
          await ws.close();
        }),
      );

      // Find an unused local port so direct pinned connect fails fast with ECONNREFUSED.
      final unused = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final unusedPort = unused.port;
      await unused.close();

      final pinnedUri = Uri.parse('wss://127.0.0.1:$unusedPort/relay');
      final fallbackUri = Uri.parse('ws://127.0.0.1:${server.port}/relay');
      var legacyCalled = false;
      final socket = await openVerifiedRelaySocket(
        pinnedUri,
        '127.0.0.1',
        () {
          legacyCalled = true;
          return WebSocket.connect(fallbackUri.toString());
        },
        null,
      );
      expect(legacyCalled, isTrue);
      await socket.close();
    },
  );
}
