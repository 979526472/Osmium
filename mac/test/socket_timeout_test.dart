import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_network/relay_probe.dart';
import 'package:osmium_network/socket_timeout.dart';

void main() {
  test(
    'a stalled relay handshake releases TCP before the peer closes',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final closed = Completer<void>();
      server.listen((peer) {
        addTearDown(peer.destroy);
        peer.listen(null, onDone: closed.complete);
      });
      final result = await probeRelaySample(
        server.address,
        Uri.https('localhost:${server.port}', '/relay'),
        const Duration(milliseconds: 500),
      );
      expect(result, 0);
      await closed.future.timeout(const Duration(seconds: 2));
    },
  );

  test('only a socket returned after the deadline is discarded', () async {
    final closed = <int>[];
    final lateSocket = Completer<int>();
    await expectLater(
      withSocketTimeout(lateSocket.future, Duration.zero, closed.add),
      throwsA(isA<TimeoutException>()),
    );
    lateSocket.complete(1);
    final next = await withSocketTimeout(
      Future.value(2),
      Duration.zero,
      closed.add,
    );
    expect(next, 2);
    expect(closed, [1]);
  });
}
