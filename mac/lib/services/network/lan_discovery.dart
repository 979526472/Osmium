import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../core/strings.dart';

typedef LanPeer = ({String name, String address, int port, String fingerprint});

/// Osmium.Core LanDiscovery v1. A discovery reply is never proof of identity.
class LanDiscovery {
  static const port = 47642;
  static final _signature = ascii.encode('OSMLAN01');
  final _random = Random.secure();
  final _done = Completer<void>();

  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }

  static LanPeer? parse(Uint8List data, List<int> nonce, String address) {
    if (data.length != 124 || data[8] != 2 || nonce.length != 16) return null;
    for (var i = 0; i < 8; i++) {
      if (data[i] != _signature[i]) return null;
    }
    for (var i = 0; i < 16; i++) {
      if (data[9 + i] != nonce[i]) return null;
    }
    final size = data[59];
    final target = ByteData.sublistView(data).getUint16(57);
    if (size == 0 || size > 64 || target == 0) return null;
    try {
      final name = utf8.decode(data.sublist(60, 60 + size)).trim();
      if (name.isEmpty || name.runes.any((c) => c < 32)) return null;
      return (
        name: name,
        address: address,
        port: target,
        fingerprint: data
            .sublist(25, 57)
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join()
            .toUpperCase(),
      );
    } on FormatException {
      return null;
    }
  }

  Future<List<LanPeer>> search() async {
    final nonce = List.generate(16, (_) => _random.nextInt(256));
    final query = Uint8List(124)
      ..setAll(0, _signature)
      ..[8] = 1
      ..setAll(9, nonce);
    final peers = <String, LanPeer>{};
    final local = (await NetworkInterface.list(type: InternetAddressType.IPv4))
        .expand((i) => i.addresses)
        .toSet();
    if (_done.isCompleted) return [];
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      socket.broadcastEnabled = true;
      var count = 0;
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read || _done.isCompleted) return;
          final packet = socket.receive();
          if (++count >= 128) cancel();
          if (packet == null ||
              packet.port != port ||
              local.contains(packet.address)) {
            return;
          }
          final peer = parse(packet.data, nonce, packet.address.address);
          if (peer != null) peers[peer.fingerprint] = peer;
          if (peers.length >= 32) cancel();
        },
        onError: (Object error) {
          if (!_done.isCompleted) _done.completeError(error);
        },
      );
      if (socket.send(query, InternetAddress('255.255.255.255'), port) !=
          query.length) {
        throw SocketException(appStrings.couldNotSendLanDiscoveryRequest);
      }
      await _done.future.timeout(
        const Duration(milliseconds: 1800),
        onTimeout: () {},
      );
      return peers.values.toList();
    } finally {
      socket.close();
    }
  }
}
