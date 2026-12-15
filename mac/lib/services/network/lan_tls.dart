import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:osmium_network/lan_channel.dart';
import 'package:osmium_network/lan_native.dart';
import 'package:osmium_network/lan_network.dart';

typedef _TlsOperation = Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32);
typedef _Operation = int Function(Pointer<Void>, Pointer<Uint8>, int);

final class LanTls {
  LanTls(this._socket) : _input = StreamIterator(_socket);

  static const _capacity = 65536;
  static final _newSession = LanNative.library
      .lookupFunction<
        Pointer<Void> Function(Pointer<Uint8>, Int32),
        Pointer<Void> Function(Pointer<Uint8>, int)
      >('OsmiumLan_TlsCreate');
  static final _free = LanNative.library
      .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('OsmiumLan_TlsFree');
  static final _handshake = LanNative.library.lookupFunction<_TlsOperation, _Operation>(
    'OsmiumLan_TlsHandshake',
  );
  static final _feed = LanNative.library.lookupFunction<_TlsOperation, _Operation>('OsmiumLan_TlsFeed');
  static final _drain = LanNative.library.lookupFunction<_TlsOperation, _Operation>('OsmiumLan_TlsDrain');
  static final _read = LanNative.library.lookupFunction<_TlsOperation, _Operation>('OsmiumLan_TlsRead');
  static final _write = LanNative.library.lookupFunction<_TlsOperation, _Operation>('OsmiumLan_TlsWrite');

  final Socket _socket;
  final StreamIterator<Uint8List> _input;
  final _buffer = calloc<Uint8>(_capacity);
  Pointer<Void> _session = nullptr;
  bool _closed = false;

  Future<LanChannel> accept(int localAddress) async {
    final credentials = await LanIdentity.readCredentials();
    try {
      if (_closed || credentials.length > 4096) throw LanError.storage;
      _buffer.asTypedList(credentials.length + 1)
        ..setAll(0, credentials)
        ..[credentials.length] = 0;
      _session = _newSession(_buffer, credentials.length + 1);
      if (_session == nullptr) throw LanError.storage;
    } finally {
      credentials.fillRange(0, credentials.length, 0);
    }
    final certificate = await _next(_handshake, 2048);
    return LanChannel(
      _plaintext(),
      _send,
      close,
      LanNetwork.hex(sha256.convert(certificate).bytes),
      localAddress,
      LanNetwork.number(_socket.remoteAddress),
      _socket.remotePort,
    );
  }

  Future<void> _flush() async {
    final length = _drain(_session, _buffer, _capacity);
    if (length < 0) throw LanError.unavailable;
    if (length == 0) return;
    _socket.add(Uint8List.fromList(_buffer.asTypedList(length)));
    await _socket.flush().timeout(const Duration(seconds: 4));
  }

  Future<Uint8List> _next(_Operation op, int capacity) async {
    while (!_closed) {
      final count = op(_session, _buffer, capacity);
      if (count < 0) throw LanError.unavailable;
      final bytes = count == 0 ? null : Uint8List.fromList(_buffer.asTypedList(count));
      await _flush();
      if (_closed) break;
      if (bytes != null) return bytes;
      if (!await _input.moveNext() || _closed) break;
      final packet = _input.current;
      if (packet.isEmpty || packet.length > _capacity) throw LanError.unavailable;
      _buffer.asTypedList(packet.length).setAll(0, packet);
      if (_feed(_session, _buffer, packet.length) != packet.length) throw LanError.unavailable;
    }
    throw LanError.unavailable;
  }

  Stream<Uint8List> _plaintext() async* {
    while (!_closed) {
      yield await _next(_read, 512);
    }
  }

  Future<void> _send(Uint8List frame) async {
    if (_closed || frame.length > 131) throw LanError.unavailable;
    _buffer.asTypedList(frame.length).setAll(0, frame);
    if (_write(_session, _buffer, frame.length) != frame.length) throw LanError.unavailable;
    await _flush();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _socket.destroy();
    unawaited(_input.cancel());
    if (_session != nullptr) _free(_session);
    _buffer.asTypedList(_capacity).fillRange(0, _capacity, 0);
    calloc.free(_buffer);
  }
}
