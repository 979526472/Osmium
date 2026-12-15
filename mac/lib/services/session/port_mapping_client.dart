import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/strings.dart';
import '../../core/models/port_rule.dart';
import 'aux_channel.dart';

/// Session-owned counterpart of HostPortMapping. Only the local machine
/// can use a listener, and the peer must approve each start separately.
class PortMappingClient {
  PortMappingClient(this.channel, this.changed) {
    channel.portPacketReceived = _receive;
  }
  final AuxTransferChannel channel;
  final void Function() changed;
  final _rules = <String, _Listener>{};
  final _streams = <int, _Stream>{};
  final errors = <String, String>{};
  int _next = 0;
  bool _disposed = false;

  Map<String, String> get states => {
    ...errors,
    for (final entry in _rules.entries)
      entry.key: entry.value.socket == null ? '等待确认' : '已启用',
  };

  static const _allow = 1,
      _allowed = 2,
      _stop = 3,
      _open = 4,
      _opened = 5,
      _data = 6,
      _end = 7,
      _reset = 8;

  Future<bool> _send(int op, int id, [List<int> data = const []]) async {
    if (_disposed) return false;
    final packet = Uint8List(5 + data.length)
      ..[0] = op
      ..setAll(5, data);
    ByteData.sublistView(packet).setUint32(1, id, Endian.little);
    return channel
        .sendPortPacket(packet)
        .timeout(const Duration(seconds: 15), onTimeout: () => false);
  }

  Future<void> start(PortRule rule) async {
    final key = rule.key;
    if (_disposed || !rule.valid || _rules.containsKey(key)) return;
    final listener = _rules[key] = _Listener(++_next);
    errors.remove(key);
    changed();
    bool current() => _rules[key] == listener;
    void fail(String message) {
      if (!current()) return;
      errors[key] = message;
      stop(key);
    }

    try {
      final bytes = utf8.encode(rule.address);
      final payload = Uint8List(2 + bytes.length)..setAll(2, bytes);
      ByteData.sublistView(payload).setUint16(0, rule.target, Endian.little);
      if (!await _send(_allow, listener.id, payload)) {
        fail(appStrings.portMappingUnsupported);
        return;
      }
      final result = await listener.approved.future.timeout(
        const Duration(seconds: 60),
      );
      if (!current()) return;
      if (result != 0) {
        fail(result == 1 ? appStrings.theRemoteDeviceDeclinedThisMapping : appStrings.portMappingUnavailable);
        return;
      }
      final socket = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        rule.local,
        backlog: 16,
      );
      if (!current()) {
        await socket.close();
        return;
      }
      listener.socket = socket;
      socket.listen(
        (client) {
          if (!current() || _streams.length >= 16) {
            client.destroy();
            return;
          }
          unawaited(_forward(listener, client));
        },
        onError: (Object e) => fail(appStrings.localListenerFailed),
        onDone: () => fail(appStrings.localListenerClosed),
      );
      changed();
    } on TimeoutException {
      fail(appStrings.confirmationTimedOut);
    } on SocketException {
      fail(appStrings.localPortListenFailed);
    }
  }

  void stop(String key) {
    final rule = _rules.remove(key);
    if (rule == null) return;
    if (!rule.approved.isCompleted) rule.approved.complete(2);
    unawaited(rule.socket?.close());
    for (final id in _streams.keys.toList()) {
      if (_streams[id]?.listener == rule) _close(id);
    }
    unawaited(_send(_stop, rule.id));
    changed();
  }

  void _close(int id) {
    final stream = _streams.remove(id);
    if (stream == null) return;
    if (!stream.ready.isCompleted) stream.ready.complete(false);
    if (!stream.ended.isCompleted) stream.ended.complete(false);
    stream.client.destroy();
  }

  Future<void> _forward(_Listener listener, Socket client) async {
    final id = ++_next;
    final stream = _streams[id] = _Stream(listener, client);
    var clean = false;
    try {
      final rule = ByteData(4)..setUint32(0, listener.id, Endian.little);
      if (!await _send(_open, id, rule.buffer.asUint8List()) ||
          !await stream.ready.future.timeout(const Duration(seconds: 15))) {
        return;
      }
      const limit = AuxTransferChannel.maxPortPacketBytes - 5;
      await for (final data in client) {
        for (var offset = 0; offset < data.length; offset += limit) {
          final end = (offset + limit).clamp(0, data.length);
          if (!_streams.containsKey(id) ||
              !await _send(
                _data,
                id,
                Uint8List.sublistView(data, offset, end),
              )) {
            return;
          }
        }
      }
      if (_streams.containsKey(id) && await _send(_end, id)) {
        clean = await stream.ended.future;
      }
    } on StateError {
      // A stop can close the socket while the open response is in flight.
    } on Exception {
      // A broken stream must not terminate the other mappings.
    } finally {
      if (!clean && _streams.containsKey(id)) unawaited(_send(_reset, id));
      _close(id);
    }
  }

  Future<bool> _receive(Uint8List packet) async {
    if (_disposed || packet.length < 5) return false;
    final id = ByteData.sublistView(packet).getUint32(1, Endian.little);
    final op = packet[0];
    if (op == _allowed && packet.length == 6) {
      for (final rule in _rules.values) {
        if (rule.id == id && !rule.approved.isCompleted) {
          rule.approved.complete(packet[5]);
        }
      }
      return true;
    }
    final stream = _streams[id];
    if (stream == null) return op == _reset;
    if (op == _reset) {
      _close(id);
      return true;
    }
    if (op == _opened && packet.length == 6 && !stream.ready.isCompleted) {
      stream.accepted = packet[5] == 0;
      stream.ready.complete(stream.accepted);
      return true;
    }
    if (!stream.accepted || stream.ended.isCompleted) return false;
    try {
      if (op == _data && packet.length > 5) {
        stream.client.add(Uint8List.sublistView(packet, 5));
        await stream.client.flush().timeout(const Duration(seconds: 12));
        return true;
      }
      if (op == _end && packet.length == 5) {
        await stream.client.close().timeout(const Duration(seconds: 12));
        if (!stream.ended.isCompleted) stream.ended.complete(true);
        return true;
      }
    } on IOException {
      _close(id);
    } on TimeoutException {
      _close(id);
    } on StateError {
      _close(id);
    }
    return false;
  }

  void dispose() {
    if (_disposed) return;
    channel.portPacketReceived = null;
    for (final key in _rules.keys.toList()) {
      stop(key);
    }
    _disposed = true;
  }
}

class _Listener {
  _Listener(this.id);
  final int id;
  final approved = Completer<int>();
  ServerSocket? socket;
}

class _Stream {
  _Stream(this.listener, this.client);
  final _Listener listener;
  final Socket client;
  bool accepted = false;
  final ready = Completer<bool>();
  final ended = Completer<bool>();
}
