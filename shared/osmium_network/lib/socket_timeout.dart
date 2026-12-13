import 'dart:async';
import 'dart:io';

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

/// The client belongs to this attempt only. Closing it aborts an outstanding
/// HTTP upgrade, but cannot close a WebSocket that has already detached.
Future<WebSocket> connectSignalingSocket(
  String url,
  HttpClient client,
  Duration timeout,
) async {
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
