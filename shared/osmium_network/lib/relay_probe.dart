import 'dart:convert';
import 'dart:io';
import 'dart:math';

Future<List<int>> measureRelayPath(dynamic candidate, Duration timeout) async {
  final samples = [0, 0];
  if (candidate is! Map ||
      candidate['url'] is! String ||
      candidate['address'] is! String) {
    return samples;
  }
  final url = Uri.tryParse(candidate['url'] as String);
  final ip = InternetAddress.tryParse(candidate['address'] as String);
  if (url == null ||
      url.scheme != 'https' ||
      url.host.isEmpty ||
      url.path != '/relay' ||
      url.hasQuery ||
      url.hasFragment ||
      url.userInfo.isNotEmpty ||
      ip == null ||
      ip.type != InternetAddressType.IPv4) {
    return samples;
  }
  final bytes = ip.rawAddress;
  final a = bytes[0], b = bytes[1];
  if (a == 0 ||
      a == 10 ||
      a == 127 ||
      a >= 224 ||
      a == 169 && b == 254 ||
      a == 192 && b == 168 ||
      a == 172 && b >= 16 && b <= 31 ||
      a == 100 && b >= 64 && b <= 127) {
    return samples;
  }
  for (var i = 0; i < samples.length; i++) {
    samples[i] = await probeRelaySample(ip, url, timeout);
  }
  return samples;
}

/// Measure one previously validated relay endpoint.
Future<int> probeRelaySample(
  InternetAddress ip,
  Uri url,
  Duration timeout,
) async {
  // SecureSocket.secure detaches its TCP socket before TLS completes.
  // Keep the raw handle so even a stalled handshake can be closed.
  RawSocket? socket;
  RawSecureSocket? secure;
  final clock = Stopwatch()..start();
  try {
    socket = await RawSocket.connect(ip, url.port, timeout: timeout);
    final tcpRtt = clock.elapsedMilliseconds.clamp(1, 2500);
    socket.setOption(SocketOption.tcpNoDelay, true);
    secure = await RawSecureSocket.secure(
      socket,
      host: url.host,
    ).timeout(timeout);
    final random = Random.secure();
    final nonce = List.generate(
      8,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    clock.reset();
    final request = ascii.encode(
      'HEAD /relay-ping?n=$nonce HTTP/1.1\r\n'
      'Host: ${url.authority}\r\nConnection: close\r\n\r\n',
    );
    var sent = 0;
    final headers = StringBuffer();
    var size = 0;
    await for (final event in secure.timeout(timeout)) {
      if (clock.elapsed >= timeout) break;
      if (event == RawSocketEvent.write) {
        sent += secure.write(request, sent);
        secure.writeEventsEnabled = sent < request.length;
        continue;
      }
      if (event != RawSocketEvent.read) break;
      final chunk = secure.read();
      if (chunk == null) continue;
      size += chunk.length;
      if (size > 2048) break;
      headers.write(latin1.decode(chunk));
      final text = headers.toString();
      final end = text.indexOf('\r\n\r\n');
      if (end < 0) continue;
      final lines = text.substring(0, end).split('\r\n');
      if (lines.first.startsWith('HTTP/1.1 404 ')) {
        return tcpRtt;
      } else if (lines.first.startsWith('HTTP/1.1 204 ') &&
          lines
              .skip(1)
              .any((line) => line.toLowerCase() == 'x-osmium-pong: $nonce')) {
        return clock.elapsedMilliseconds.clamp(1, 2500);
      }
      break;
    }
  } catch (_) {
    // Failed and timed-out samples are reported as zero.
  } finally {
    await (secure ?? socket)?.close();
  }
  return 0;
}
