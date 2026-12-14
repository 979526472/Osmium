import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../signaling/signaling_client.dart';

typedef CommitRelay = Future<bool> Function(bool Function() canSwitch);

typedef OpenRelayRoute = Future<bool> Function(
  RelayFallbackEvent route,
  bool Function() cancelled,
  void Function(String reason) connectionLost,
  CommitRelay? commit,
);

/// Follows allocations while keeping the existing native transport and keys.
class CommunityRelayConnection {
  static const int recoveryTimeoutSeconds = 30;

  CommunityRelayConnection(this.signaling, this.open, this.closeSocket);
  final SignalingClient signaling;
  final OpenRelayRoute open;
  final void Function(bool defer) closeSocket;
  final _initial = Completer<bool>();
  final _seen = <String>{};
  StreamSubscription<RelayFallbackEvent>? _subscription;
  StreamSubscription<RelayQueueStatus>? _queueSubscription;
  Timer? _deadline;
  Timer? _recoveryTimer;
  Timer? _recoveryDeadline;
  bool _queueDeadlineExtended = false;
  bool _wasConnected = false;
  bool _recovering = false;
  Object? _activeRoute, _pendingRoute;
  bool _closed = false;

  Future<bool> start(RelayFallbackEvent first, {RelayWaitSink? progress}) {
    var deadlineMs = 0;
    void armDeadline(Duration limit) {
      deadlineMs = relayNowMs + limit.inMilliseconds;
      _deadline?.cancel();
      _deadline = Timer(limit, () {
        if (!_initial.isCompleted) reportRelayWait(progress, RelayWaitPhase.timedOut);
        close();
      });
    }

    final sid = first.sessionId.toUpperCase();
    _subscription = signaling.relayFallbackStream.listen((route) {
      if (route.sessionId.toUpperCase() == sid && route.channel == first.channel &&
          _switch(route) && !_initial.isCompleted) {
        reportRelayWait(progress, RelayWaitPhase.connecting, deadlineMs: deadlineMs);
      }
    });
    _queueSubscription = signaling.relayQueueStream.listen((queue) {
      if (queue.sessionId != sid || queue.channel != first.channel ||
          _initial.isCompleted) {
        return;
      }
      if (!_queueDeadlineExtended) {
        _queueDeadlineExtended = true;
        armDeadline(const Duration(seconds: 135));
      }
      reportRelayWait(progress, RelayWaitPhase.queued, deadlineMs: deadlineMs, queue: queue);
    });
    armDeadline(const Duration(seconds: 40));
    reportRelayWait(progress, RelayWaitPhase.connecting, deadlineMs: deadlineMs);
    _switch(signaling.latestRelayRoute(first));
    return _initial.future;
  }

  void _stopRecovery() {
    _recovering = false;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _recoveryDeadline?.cancel();
    _recoveryDeadline = null;
  }

  void _startRecovery(RelayFallbackEvent failedRoute, String reason) {
    if (_closed || _recovering) return;
    _recovering = true;
    _recoveryDeadline?.cancel();
    _recoveryDeadline = Timer(
      const Duration(seconds: recoveryTimeoutSeconds),
      close,
    );
    void requestReplacement() {
      if (_closed || !_recovering) return;
      if (signaling.state == SignalingConnectionState.connected) {
        signaling.sendRelayRouteStatus(failedRoute, 'failed', reason: reason);
        signaling.sendRelayFallback(
          sessionId: failedRoute.sessionId,
          channel: failedRoute.channel,
        );
      }
    }

    requestReplacement();
    _recoveryTimer?.cancel();
    _recoveryTimer = Timer.periodic(
      const Duration(milliseconds: 2500),
      (_) => requestReplacement(),
    );
  }

  bool _switch(RelayFallbackEvent route) {
    if (_closed) return false;
    if (route.unavailable) {
      if (!_wasConnected) close();
      return false;
    }
    if (route.routeId.isEmpty || !_seen.add(route.routeId)) return false;
    final attempt = Object();
    void activate() {
      _activeRoute = attempt;
      _pendingRoute = null;
      _stopRecovery();
      closeSocket(route.replacement);
    }

    if (route.replacement) {
      _pendingRoute = attempt;
    } else {
      activate();
    }
    bool cancelled() =>
        _closed || (attempt != _activeRoute && attempt != _pendingRoute);
    Future<bool> commit(bool Function() canSwitch) async {
      if (!await signaling.waitForRelaySwitchCommit(route)) return false;
      if (cancelled() || !canSwitch()) return false;
      activate();
      return true;
    }
    var lost = false;
    void failed(String reason) {
      if (cancelled() || lost) return;
      lost = true;
      signaling.sendRelayRouteStatus(route, 'failed', reason: reason);
      if (_pendingRoute == attempt) {
        _pendingRoute = null;
      } else if (_wasConnected) {
        _startRecovery(route, reason);
      }
    }

    unawaited(() async {
      final audio = route.channel == 'audio';
      final endpoint = Uri.tryParse(
        audio ? route.audioRelayPath : route.relayPath,
      );
      bool ready = false;
      if (endpoint?.scheme == 'wss' && endpoint?.hasAuthority == true) {
        try {
          ready = await open(
            route, cancelled, failed, route.replacement ? commit : null,
          );
        } catch (_) {}
      }
      if (cancelled()) return;
      if (!ready || lost) {
        failed('unknown');
        return;
      }
      _wasConnected = true;
      if (route.replacement) signaling.activatePreparedRelay(route);
      signaling.sendRelayRouteStatus(route, 'ready');
      _deadline?.cancel();
      if (!_initial.isCompleted) _initial.complete(true);
    }());
    return true;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _deadline?.cancel();
    _stopRecovery();
    unawaited(_subscription?.cancel());
    unawaited(_queueSubscription?.cancel());
    closeSocket(false);
    if (!_initial.isCompleted) _initial.complete(false);
  }
}

void closeRelaySocket(WebSocket? socket, bool defer) {
  if (socket == null) return;
  // Normally the server retires the old relay after both peers are ready.
  if (defer) {
    unawaited(socket.done.timeout(const Duration(seconds: 7), onTimeout: socket.close));
  } else {
    unawaited(socket.close());
  }
}

Future<WebSocket> openVerifiedRelaySocket(
  Uri endpoint,
  String? address,
  Future<WebSocket> Function() legacy,
  Map<String, dynamic>? headers,
) async {
  if (address == null || address.isEmpty) return openRelaySocket(legacy());
  final target = InternetAddress.tryParse(address);
  if (target == null || target.type != InternetAddressType.IPv4) {
    return openRelaySocket(legacy());
  }
  final port = endpoint.hasPort ? endpoint.port : 443;
  final client = HttpClient();
  client.findProxy = (_) => 'DIRECT';
  client.connectionFactory = (uri, proxyHost, proxyPort) {
    if (proxyHost != null || uri.host != endpoint.host || uri.port != port) {
      throw StateError('Relay endpoint changed');
    }
    return Socket.startConnect(target, port);
  };
  try {
    return await openRelaySocket(WebSocket.connect(
      endpoint.toString(),
      headers: headers,
      customClient: client,
    ));
  } catch (_) {
    // Fall back to the endpoint host name (and configured proxy policy) when
    // connecting directly to the pinned IPv4 node address fails.
  } finally {
    client.close();
  }
  return openRelaySocket(legacy());
}

Future<WebSocket> openRelaySocket(
  Future<WebSocket> opening, {
  RelayWaitSink? progress,
}) async {
  const timeout = Duration(seconds: 8);
  var expired = false;
  try {
    final socket = opening.then((socket) {
      if (expired) unawaited(socket.close());
      return socket;
    }).timeout(timeout);
    reportRelayWait(progress, RelayWaitPhase.connecting,
        deadlineMs: relayNowMs + timeout.inMilliseconds);
    return await socket;
  } finally {
    expired = true;
  }
}

Map<String, dynamic>? relayAdmissionHeaders(RelayFallbackEvent? route, String ticket) =>
    route == null ? null : {'Authorization': 'Bearer $ticket'};

Future<({Stream<dynamic> stream, bool? flowControl})?> openRelayInbound(
  SignalingClient signaling,
  WebSocket socket,
  RelayFallbackEvent? route, {
  Future<bool> Function()? commit,
}) async {
  if (route == null) return (stream: socket, flowControl: null);
  final messages = StreamIterator<dynamic>(socket);
  var accepted = false;
  try {
    if (!await messages.moveNext().timeout(const Duration(seconds: 5))) {
      throw const FormatException('Missing relay proof');
    }
    final raw = messages.current;
    if (raw is! String || raw.length > 512) {
      throw const FormatException('Invalid relay proof');
    }
    final message = jsonDecode(raw) as Map<String, dynamic>;
    final proof = message['proof'];
    if (message['type'] != 'relay_auth_challenge' ||
        message['routeId'] != route.routeId ||
        proof is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(proof) ||
        !await signaling.verifyRelayProof(route, proof)) {
      throw const FormatException('Relay proof rejected');
    }
    bool? flowControl;
    if (commit != null) {
      if (!await messages.moveNext().timeout(const Duration(seconds: 12))) return null;
      final ready = messages.current;
      if (ready is! String || ready.length > 512) return null;
      final status = jsonDecode(ready);
      if (status is! Map || status['type'] != 'relay_peer_ready') return null;
      if (status['routeId'] != route.routeId || !await commit()) return null;
      flowControl = status['flowControl'] == true;
    }
    accepted = true;
    return (stream: _relayMessages(messages), flowControl: flowControl);
  } finally {
    if (!accepted) {
      unawaited(socket.close());
      unawaited(messages.cancel());
    }
  }
}

Stream<dynamic> _relayMessages(StreamIterator<dynamic> messages) async* {
  try {
    while (await messages.moveNext()) {
      yield messages.current;
    }
  } finally {
    await messages.cancel();
  }
}
