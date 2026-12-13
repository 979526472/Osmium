import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_network/relay_probe.dart';
import 'package:osmium_network/socket_timeout.dart';
import 'package:osmium_network/tls_socket.dart';

void main() {
  for (final mode in ['relay', 'LAN', 'WSS', 'WSS via proxy']) {
    test('stalled $mode handshake releases TCP before the peer closes', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final closed = Completer<void>();
      var tunnel = mode == 'WSS via proxy';
      var receivedTls = false;
      server.listen((peer) {
        addTearDown(peer.destroy);
        peer.listen((bytes) {
          if (tunnel) {
            expect(ascii.decode(bytes), startsWith('CONNECT localhost:443 HTTP/1.1'));
            peer.write('HTTP/1.1 200 Connection Established\r\n\r\n');
            tunnel = false;
          } else {
            receivedTls = true;
          }
        }, onDone: closed.complete);
      });
      const timeout = Duration(milliseconds: 500);
      final address = '127.0.0.1:${server.port}';
      if (mode == 'relay') {
        expect(await probeRelaySample(server.address, Uri.https(address, '/relay'), timeout), 0);
      } else if (mode == 'LAN') {
        final socket = await RawSocket.connect(server.address, server.port);
        await expectLater(
          secureWithTimeout(socket, 'osmium-lan', timeout),
          throwsA(isA<TimeoutException>()),
        );
      } else {
        await expectLater(
          connectSignalingSocket(
            mode == 'WSS' ? 'wss://$address' : 'wss://localhost',
            timeout,
            findProxy: (_) => mode == 'WSS' ? 'DIRECT' : 'PROXY $address',
          ),
          throwsA(isA<TimeoutException>()),
        );
      }
      await closed.future.timeout(const Duration(seconds: 2));
      expect(receivedTls, isTrue);
    });
  }

  test('only a socket returned after the deadline is discarded', () async {
    final closed = <int>[];
    final lateSocket = Completer<int>();
    await expectLater(
      withSocketTimeout(lateSocket.future, Duration.zero, closed.add),
      throwsA(isA<TimeoutException>()),
    );
    lateSocket.complete(1);
    final next = await withSocketTimeout(Future.value(2), Duration.zero, closed.add);
    expect(next, 2);
    expect(closed, [1]);
  });
}
