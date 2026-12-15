import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:osmium_network/lan_native.dart';
import 'package:osmium_network/lan_network.dart';

import '../../core/strings.dart';

String lanErrorText(Object error) => switch (error) {
  LanError.address => appStrings.lanInvalidAddress,
  LanError.identity => appStrings.lanIdentityMismatch,
  LanError.pairingClosed => appStrings.lanPairClosed,
  LanError.declined => appStrings.lanDenied,
  LanError.revoked => appStrings.lanRevoked,
  LanError.busy => appStrings.lanBusy,
  LanError.pairingRateLimited => appStrings.lanPairingRateLimited,
  LanError.invalidPairingCode => appStrings.lanInvalidPairingCode,
  LanError.full => appStrings.lanFull,
  LanError.storage => appStrings.lanStorage,
  LanError.media => appStrings.lanMedia,
  TimeoutException() => appStrings.lanTimeout,
  _ => appStrings.lanUnavailable,
};

final class LanMedia {
  static final _create = LanNative.library
      .lookupFunction<
        Pointer<Void> Function(Uint32, Pointer<Uint16>),
        Pointer<Void> Function(int, Pointer<Uint16>)
      >('OsmiumMobile_CreateLanTransport');
  static final _connect = LanNative.library
      .lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, Uint16, Pointer<Uint8>),
        int Function(Pointer<Void>, int, int, Pointer<Uint8>)
      >('OsmiumMobile_ConnectLanTransport');

  static (Pointer<Void>, int) create(int address) {
    final port = calloc<Uint16>();
    try {
      final handle = _create(address, port);
      if (handle == nullptr) throw LanError.media;
      return (handle, port.value);
    } finally {
      calloc.free(port);
    }
  }

  static Uint8List connect(Pointer<Void> transport, int address, int port, Uint8List key) {
    if (port == 0 || key.length != 32) throw LanError.media;
    final buffer = calloc<Uint8>(32);
    try {
      buffer.asTypedList(32).setAll(0, key);
      if (_connect(transport, address, port, buffer) != 1) throw LanError.media;
      return Uint8List.fromList(
        Hmac(sha256, key).convert(ascii.encode('Osmium LAN encrypted media v1')).bytes,
      );
    } finally {
      buffer.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(buffer);
    }
  }
}
