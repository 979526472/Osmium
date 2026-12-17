import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:osmium_network/device_secrets.dart';

import 'lan_native.dart';
import 'lan_network.dart';
import 'tls_socket.dart';

enum LanMessage {
  invalid,
  probe,
  deviceName,
  pair,
  commitment,
  reveal,
  pairApproved,
  pairSaved,
  connect,
  mediaOffer,
  ready,
  established,
  rejected,
  pairQr,
}

class LanIdentity {
  LanIdentity._(this.context, this.fingerprint);
  final SecurityContext context;
  final Uint8List fingerprint;
  static const storage = DeviceSecrets(FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  ));
  static const _identityKey = 'osmium_lan_controller_identity_v1';
  static const peersKey = 'osmium_lan_hosts_v1';

  static Uint8List _generate() {
    final buffer = calloc<Uint8>(4096);
    try {
      final length = LanNative.generateIdentity(buffer, 4096);
      if (length <= 0 || length > 4096) throw LanError.storage;
      return Uint8List.fromList(buffer.asTypedList(length));
    } finally {
      buffer.asTypedList(4096).fillRange(0, 4096, 0);
      calloc.free(buffer);
    }
  }

  static Future<Uint8List> readCredentials() async {
    final raw = await storage.read(key: _identityKey);
    if (raw == null || raw.length > 6000) throw LanError.storage;
    return base64Decode(raw);
  }

  static Future<LanIdentity> load() async {
    try {
      final raw = await storage.read(key: _identityKey);
      if (raw != null && raw.length > 6000) throw LanError.storage;
      final bytes = raw == null ? _generate() : base64Decode(raw);
      try {
        final length = ByteData.sublistView(bytes).getUint16(0);
        if (length == 0 || length > 2048 || bytes.length <= length + 2) {
          throw LanError.storage;
        }
        final cert = Uint8List.sublistView(bytes, 2, length + 2);
        final encoded = base64Encode(cert);
        final pem = '-----BEGIN CERTIFICATE-----\n$encoded\n-----END CERTIFICATE-----\n';
        final context = SecurityContext(withTrustedRoots: false)
          ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_2
          ..useCertificateChainBytes(ascii.encode(pem))
          ..usePrivateKeyBytes(Uint8List.sublistView(bytes, length + 2));
        if (raw == null) {
          await storage.write(key: _identityKey, value: base64Encode(bytes));
        }
        return LanIdentity._(context, Uint8List.fromList(sha256.convert(cert).bytes));
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    } catch (_) {
      throw LanError.storage;
    }
  }

  bool accepts(X509Certificate cert, String? expected) {
    final der = cert.der;
    final now = DateTime.now();
    if (der.isEmpty ||
        der.length > 2048 ||
        now.isBefore(cert.startValidity) ||
        now.isAfter(cert.endValidity)) {
      return false;
    }
    final hash = LanNetwork.hex(sha256.convert(der).bytes);
    if (hash == LanNetwork.hex(fingerprint) || (expected != null && hash != expected)) {
      return false;
    }
    final buffer = calloc<Uint8>(der.length);
    try {
      buffer.asTypedList(der.length).setAll(0, der);
      return LanNative.checkCertificate(buffer, der.length) == 1;
    } finally {
      calloc.free(buffer);
    }
  }
}

class LanChannel {
  LanChannel(
    Stream<Uint8List> input,
    this._write,
    this._destroy,
    this.fingerprint,
    this.localIp,
    this.remoteIp,
    this.remotePort,
  ) : _reader = StreamIterator(input);
  final Future<void> Function(Uint8List) _write;
  final void Function() _destroy;
  final StreamIterator<Uint8List> _reader;
  final String fingerprint;
  Uint8List _chunk = Uint8List(0);
  int _offset = 0;
  bool _closed = false;

  final int localIp;
  final int remoteIp;
  final int remotePort;
  bool get closed => _closed;

  Future<void> reject(LanError error) => send(LanMessage.rejected, [
    switch (error) {
      LanError.declined => 2,
      LanError.revoked => 3,
      LanError.busy => 4,
      LanError.full => 6,
      LanError.pairingRateLimited => 7,
      LanError.invalidPairingCode => 8,
      _ => 5,
    },
  ]);

  static Future<LanChannel> open(LanIdentity identity, String address, int port, {String? pin}) async {
    final (networks, host) = LanNetwork.candidates(address, port);
    for (final network in networks) {
      final last = identical(network, networks.last);
      final timeout = last
          ? const Duration(seconds: 4)
          : Duration(milliseconds: (3400 ~/ networks.length).clamp(200, 1200));
      try {
        return await _openOn(identity, network, host, port, pin, timeout);
      } on SocketException catch (error) {
        if (!last) continue;
        final refused = Platform.isIOS || Platform.isMacOS ? 61 : Platform.isWindows ? 10061 : 111;
        if (error.osError?.errorCode == refused) throw LanError.unavailable;
        rethrow;
      } on TimeoutException {
        if (last) rethrow;
      }
    }
    throw LanError.unavailable;
  }

  static Future<LanChannel> _openOn(LanIdentity identity, LanNetwork network,
      InternetAddress host, int port, String? pin, Duration timeout) async {
    const protocol = 'osmium-lan/1';
    final socket = await RawSocket.connect(
      host,
      port,
      sourceAddress: network.localAddress,
      timeout: timeout,
    );
    SecureSocket? tls;
    var mismatch = false;
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      tls = await secureWithTimeout(
        socket,
        'osmium-lan',
        timeout,
        context: identity.context,
        supportedProtocols: const [protocol],
        onBadCertificate: (certificate) {
          final valid = identity.accepts(certificate, pin);
          mismatch = !valid;
          return valid;
        },
      );
      final certificate = tls.peerCertificate;
      if (tls.selectedProtocol != protocol ||
          certificate == null ||
          !identity.accepts(certificate, pin)) {
        throw LanError.identity;
      }
      final secure = tls;
      return LanChannel(
        secure,
        (frame) async {
          secure.add(frame);
          await secure.flush();
        },
        secure.destroy,
        LanNetwork.hex(sha256.convert(certificate.der).bytes),
        network.local,
        LanNetwork.number(host),
        port,
      );
    } catch (_) {
      tls?.destroy();
      await socket.close();
      if (mismatch) throw LanError.identity;
      rethrow;
    }
  }

  Future<void> send(LanMessage kind, [List<int> data = const []]) async {
    if (_closed || data.length > 128) throw LanError.unavailable;
    await _write(Uint8List.fromList([kind.index, 0, data.length, ...data]))
        .timeout(const Duration(seconds: 4));
  }

  Future<Uint8List> _read(int size) async {
    final result = Uint8List(size);
    var pos = 0;
    while (pos < size) {
      if (_offset == _chunk.length) {
        if (!await _reader.moveNext()) throw LanError.unavailable;
        _chunk = _reader.current;
        _offset = 0;
      }
      final count = (size - pos).clamp(0, _chunk.length - _offset);
      result.setRange(pos, pos + count, _chunk, _offset);
      _chunk.fillRange(_offset, _offset + count, 0);
      _offset += count;
      pos += count;
    }
    return result;
  }

  Future<Uint8List> expect(LanMessage kind, {int? size = 0, int seconds = 4}) =>
      _receive(kind, size).timeout(Duration(seconds: seconds));

  Future<Uint8List> _receive(LanMessage kind, int? size) async {
    final (actual, data) = await readMessage();
    if (actual != kind || (size != null && data.length != size)) {
      throw LanError.unavailable;
    }
    return data;
  }

  Future<(LanMessage, Uint8List)> readMessage() async {
    final header = await _read(3);
    final length = ByteData.sublistView(header).getUint16(1);
    if (length > 128) throw LanError.unavailable;
    if (header.first == LanMessage.rejected.index && length == 1) {
      throw switch ((await _read(1)).first) {
        1 => LanError.pairingClosed,
        2 => LanError.declined,
        3 => LanError.revoked,
        4 => LanError.busy,
        6 => LanError.full,
        7 => LanError.pairingRateLimited,
        8 => LanError.invalidPairingCode,
        _ => LanError.unavailable,
      };
    }
    if (header.first >= LanMessage.values.length) throw LanError.unavailable;
    return (LanMessage.values[header.first], await _read(length));
  }

  Future<void> waitForClose() async {
    if (_offset != _chunk.length || await _reader.moveNext()) {
      throw LanError.unavailable;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _destroy();
    unawaited(_reader.cancel());
  }
}
