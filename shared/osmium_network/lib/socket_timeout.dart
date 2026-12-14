import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'tls_socket.dart';

// Future.timeout stops waiting, but the handshake can still return a live socket.
Future<T> withSocketTimeout<T extends Object>(
  Future<T> opening,
  Duration timeout,
  void Function(T) close,
) => opening.timeout(
  timeout,
  onTimeout: () {
    opening.then<void>(close).ignore();
    throw TimeoutException('Socket handshake timed out', timeout);
  },
);

Future<WebSocket> connectSignalingSocket(
  String url,
  Duration timeout, {
  String Function(Uri) findProxy = HttpClient.findProxyFromEnvironment,
}) async {
  final endpoint = Uri.parse(url);
  final client = HttpClient();
  final clock = Stopwatch()..start();
  if (endpoint.isScheme('wss')) {
    // Own the TCP connection through CONNECT and TLS. HttpClient otherwise
    // detaches the proxy socket before the TLS handshake can be cancelled.
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (request, _, _) async {
      // WebSocket.connect can pass the original implicit WSS port as zero.
      final uri = request.port == 0 ? request.replace(port: HttpClient.defaultHttpsPort) : request;
      if (uri.scheme != 'https') throw const HttpException('Expected HTTPS');
      RawSocket? pending;
      var cancelled = false;
      Future<Socket> open() async {
        final routes = findProxy(uri)
            .split(';')
            .map((r) => r.trim())
            .where((r) => r.isNotEmpty)
            .iterator;
        if (!routes.moveNext()) throw const HttpException('No proxy route');
        while (!cancelled) {
          final route = routes.current;
          final proxy = route == 'DIRECT' ? null : _proxyAddress(route);
          final remaining = timeout - clock.elapsed;
          if (remaining <= Duration.zero) break;
          try {
            final tcp = pending = await RawSocket.connect(
              proxy?.host ?? uri.host,
              proxy?.port ?? uri.port,
              timeout: remaining,
            );
            if (cancelled) throw const SocketException.closed();
            final subscription = proxy == null ? null : await _tunnel(tcp, uri, proxy);
            return await secureWithTimeout(tcp, uri.host, timeout, subscription: subscription);
          } catch (_) {
            await pending?.close();
            pending = null;
            if (!routes.moveNext()) rethrow;
          }
        }
        throw const SocketException.closed();
      }

      return ConnectionTask.fromSocket(open(), () {
        cancelled = true;
        pending?.close();
      });
    };
  } else {
    client.findProxy = findProxy;
  }
  try {
    return await withSocketTimeout(
      WebSocket.connect(url, customClient: client),
      timeout,
      (socket) => socket.close().ignore(),
    );
  } finally {
    client.close(force: true);
  }
}

Uri _proxyAddress(String route) {
  if (!route.startsWith('PROXY ')) throw const HttpException('Invalid proxy');
  final value = route.substring(6).trim();
  final proxy = Uri.tryParse('http://$value');
  if (proxy == null ||
      proxy.host.isEmpty ||
      !RegExp(r':\d+$').hasMatch(value) ||
      proxy.hasQuery ||
      proxy.hasFragment ||
      proxy.path.isNotEmpty) {
    throw const HttpException('Invalid proxy');
  }
  return proxy;
}

Future<StreamSubscription<RawSocketEvent>> _tunnel(RawSocket tcp, Uri uri, Uri proxy) async {
  final target = Uri(host: uri.host, port: uri.port).authority;
  final auth = proxy.userInfo.isEmpty
      ? ''
      : 'Proxy-Authorization: Basic ${base64Encode(utf8.encode(proxy.userInfo))}\r\n';
  final request = ascii.encode('CONNECT $target HTTP/1.1\r\nHost: $target\r\n$auth\r\n');
  final reply = StringBuffer();
  final ready = Completer<void>();
  var sent = 0;
  void fail([Object? error]) {
    if (!ready.isCompleted) {
      ready.completeError(error ?? const HttpException('Proxy CONNECT failed'));
    }
  }

  void onEvent(RawSocketEvent event) {
    if (ready.isCompleted) return;
    if (event == RawSocketEvent.write) {
      sent += tcp.write(request, sent);
      tcp.writeEventsEnabled = sent < request.length;
    } else if (event == RawSocketEvent.read) {
      final bytes = tcp.read();
      if (bytes == null) return;
      reply.write(latin1.decode(bytes));
      if (reply.length > 16384) return fail();
      final text = reply.toString();
      if (!text.contains('\r\n\r\n')) return;
      if (!RegExp(r'^HTTP/1\.[01] 200(?: |\r)').hasMatch(text)) return fail();
      ready.complete();
    } else {
      fail();
    }
  }

  final sub = tcp.listen(
    (event) {
      try {
        onEvent(event);
      } on SocketException catch (error) {
        fail(error);
      }
    },
    onDone: fail,
    onError: fail,
  );
  await ready.future;
  return sub;
}
