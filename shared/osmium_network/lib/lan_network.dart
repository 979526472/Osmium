import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

import 'lan_native.dart';
import 'lan_socket.dart';

enum LanError {
  address,
  unavailable,
  identity,
  pairingClosed,
  pairingRateLimited,
  invalidPairingCode,
  declined,
  revoked,
  busy,
  full,
  storage,
  media,
}

class LanPeer {
  const LanPeer(this.fingerprint, this.name, this.address, this.port);

  final String fingerprint;
  final String name;
  final String address;
  final int port;

  String get id => 'lan:$fingerprint';
  String get endpoint => '$address:$port';

  LanPeer withName(String value) => LanPeer(fingerprint, value, address, port);

  Map<String, Object> toJson() => {
    'fingerprint': fingerprint,
    'name': name,
    'address': address,
    'port': port,
  };
}

final class LanPairingCode {
  LanPairingCode._(this.fingerprint, this.port, this.addresses, this._secret);

  static const lifetime = Duration(minutes: 1);
  static const proofSize = 32;
  static const _prefix = 'OSMIUM:LAN:2:';
  static const _legacyPrefix = 'OSMIUM:LAN:1:';
  static final _hex32 = RegExp(r'^[0-9A-F]{64}$');
  final String fingerprint;
  final int port;
  final List<String> addresses;
  final Uint8List? _secret;
  final _age = Stopwatch()..start();
  final _expires = DateTime.now().add(lifetime);
  bool _discarded = false;

  bool get hasCredential => _secret != null;
  bool get valid => !_discarded && hasCredential && _age.elapsed < lifetime && DateTime.now().isBefore(_expires);

  static LanPairingCode? issue(String fingerprint, int port, Iterable<LanNetwork> networks) {
    final addresses = {
      for (final network in networks)
        if (LanNetwork._private(network.local)) network.localAddress.address,
    };
    if (addresses.isEmpty || addresses.length > LanNetwork.maxInterfaces ||
        !_hex32.hasMatch(fingerprint) || port < 1024 || port > 65535) {
      return null;
    }
    return LanPairingCode._(fingerprint, port, List.unmodifiable(addresses), LanNetwork.randomBytes(32));
  }

  String? get payload {
    if (!valid) return null;
    return '$_prefix$fingerprint:$port:${addresses.join(',')}:${LanNetwork.hex(_secret!)}';
  }

  Uint8List _proof(String controller, List<int> name) {
    final input = [...ascii.encode('Osmium LAN QR v2:$fingerprint:$controller:'), ...name];
    return Uint8List.fromList(Hmac(sha256, _secret!).convert(input).bytes);
  }

  Uint8List request(String controller, String deviceName) {
    if (!valid || controller == fingerprint || !_hex32.hasMatch(controller)) throw LanError.invalidPairingCode;
    final name = LanNetwork.encodeName(deviceName);
    return Uint8List.fromList([..._proof(controller, name), ...name]);
  }

  bool verify(String controller, Uint8List request) {
    if (!valid || controller == fingerprint || !_hex32.hasMatch(controller) ||
        request.length <= proofSize || request.length > proofSize + 64) {
      return false;
    }
    final expected = _proof(controller, Uint8List.sublistView(request, proofSize));
    var mismatch = 0;
    for (var i = 0; i < proofSize; i++) {
      mismatch |= expected[i] ^ request[i];
    }
    return mismatch == 0;
  }

  void discard() {
    _discarded = true;
    _secret?.fillRange(0, 32, 0);
  }

  static LanPairingCode? tryParse(String raw) {
    if (raw.length > 404) return null;
    final legacy = raw.startsWith(_legacyPrefix);
    if (!legacy && !raw.startsWith(_prefix)) return null;
    final fields = raw.substring(_prefix.length).split(':');
    if (fields.length != (legacy ? 3 : 4) || !_hex32.hasMatch(fields.first)) return null;
    if (!legacy && !_hex32.hasMatch(fields.last)) return null;
    final port = int.tryParse(fields[1]);
    if (port == null || port < 1024 || port > 65535 || fields[1] != port.toString()) return null;
    final addresses = fields[2].split(',');
    if (addresses.length > LanNetwork.maxInterfaces || addresses.toSet().length != addresses.length) {
      return null;
    }
    for (final address in addresses) {
      if (address.length < 7 || address.length > 15) return null;
      final ip = InternetAddress.tryParse(address);
      if (ip == null || ip.type != InternetAddressType.IPv4) return null;
      final value = LanNetwork.number(ip);
      if (!LanNetwork._private(value) || LanNetwork.addressOf(value).address != address) return null;
    }
    final secret = legacy ? null : Uint8List.fromList([
      for (var i = 0; i < 64; i += 2) int.parse(fields.last.substring(i, i + 2), radix: 16),
    ]);
    return LanPairingCode._(fields.first, port, List.unmodifiable(addresses), secret);
  }

  Iterable<String> reachable(List<LanNetwork> networks) sync* {
    final local = networks.map((n) => n.local).toSet();
    for (final address in addresses) {
      final ip = LanNetwork.number(InternetAddress(address));
      if (!local.contains(ip) && networks.any((network) => network.reaches(ip))) yield address;
    }
  }
}

class LanNetwork {
  const LanNetwork(this.local, this.mask);
  static const port = 47642;
  static const limit = 32;
  static const maxInterfaces = 16;
  static const _packetSize = 124;
  static final _magic = ascii.encode('OSMLAN01');
  static final _random = Random.secure();
  static final _unsafe = RegExp(r'[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', unicode: true);

  final int local;
  final int mask;
  int get broadcast => local | (0xffffffff ^ mask);
  InternetAddress get localAddress => addressOf(local);

  static Uint8List randomBytes(int count) =>
      Uint8List.fromList(List.generate(count, (_) => _random.nextInt(256)));

  static String hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

  static Uint8List encodeName(String name) {
    final bytes = <int>[];
    for (final rune in name.replaceAll(_unsafe, '').trim().runes) {
      final encoded = utf8.encode(String.fromCharCode(rune));
      if (bytes.length + encoded.length > 64) break;
      bytes.addAll(encoded);
    }
    return bytes.isEmpty ? utf8.encode('Osmium') : Uint8List.fromList(bytes);
  }

  static String decodeName(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > 64) throw const FormatException();
    return utf8.decode(encodeName(utf8.decode(bytes)));
  }

  static int number(InternetAddress address) => ByteData.sublistView(address.rawAddress).getUint32(0);

  static InternetAddress addressOf(int ip) =>
      InternetAddress.fromRawAddress((ByteData(4)..setUint32(0, ip)).buffer.asUint8List());

  static bool _private(int ip) => ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8;

  bool reaches(int ip) =>
      _private(ip) &&
      ip != local &&
      (ip & mask) == (local & mask) &&
      (mask == 0xfffffffe || (ip != broadcast && ip != (local & mask)));

  static List<LanNetwork> interfaces() {
    const capacity = maxInterfaces * 8;
    final data = calloc<Uint8>(capacity);
    try {
      final count = LanNative.interfaces(data, capacity);
      final buffer = ByteData.sublistView(data.asTypedList(capacity));
      final result = <LanNetwork>[];
      for (var i = 0; i < count && i < maxInterfaces; ++i) {
        final local = buffer.getUint32(i * 8);
        final mask = buffer.getUint32(i * 8 + 4);
        final suffix = 0xffffffff ^ mask;
        if (_private(local) && mask != 0 && suffix != 0 && (suffix & (suffix + 1)) == 0) {
          result.add(LanNetwork(local, mask));
        }
      }
      return result..sort((a, b) => b.mask.compareTo(a.mask));
    } finally {
      calloc.free(data);
    }
  }

  static (LanNetwork, InternetAddress) endpoint(String address, int port) {
    final (networks, target) = candidates(address, port);
    return (networks.first, target);
  }

  static (List<LanNetwork>, InternetAddress) candidates(String address, int port) {
    if (port < 1024 || port > 65535 || address.length > 15) {
      throw LanError.address;
    }
    final target = InternetAddress.tryParse(address);
    if (target == null || target.type != InternetAddressType.IPv4 || target.address != address) {
      throw LanError.address;
    }
    final networks = interfaces();
    final ip = number(target);
    if (networks.any((n) => n.local == ip)) throw LanError.address;
    final seen = <int>{};
    final matches = networks.where((n) => n.reaches(ip) && seen.add(n.local)).toList();
    if (matches.isEmpty) throw LanError.address;
    return (matches, target);
  }

  static Uint8List? discoveryResponse(Datagram query, Uint8List fingerprint, String name) {
    final data = query.data;
    if (query.port < 1024 || data.length != _packetSize || data[8] != 1 || fingerprint.length != 32) {
      return null;
    }
    for (var i = 0; i < _magic.length; i++) {
      if (data[i] != _magic[i]) return null;
    }
    final encoded = encodeName(name);
    return Uint8List(_packetSize)
      ..setRange(0, 25, data)
      ..[8] = 2
      ..setAll(25, fingerprint)
      ..[57] = port >> 8
      ..[58] = port & 255
      ..[59] = encoded.length
      ..setAll(60, encoded);
  }

  static LanPeer? parseReply(Datagram packet, Uint8List query, List<LanNetwork> networks) {
    final data = packet.data;
    if (query.length != _packetSize ||
        data.length != _packetSize ||
        packet.port != port ||
        packet.address.type != InternetAddressType.IPv4 ||
        data[8] != 2) {
      return null;
    }
    final ip = number(packet.address);
    if (!networks.any((net) => net.reaches(ip)) || networks.any((net) => net.local == ip)) {
      return null;
    }
    for (var i = 0; i < 25; i++) {
      if (i != 8 && query[i] != data[i]) return null;
    }
    final tcpPort = ByteData.sublistView(data).getUint16(57);
    if (tcpPort < 1024 || data[59] == 0 || data[59] > 64) return null;
    try {
      final name = decodeName(data.sublist(60, 60 + data[59]));
      return LanPeer(hex(data.sublist(25, 57)), name, packet.address.address, tcpPort);
    } on FormatException {
      return null;
    }
  }

  static Future<List<LanPeer>> discover({String? untilFingerprint}) async {
    final networks = interfaces();
    if (networks.isEmpty) throw LanError.address;
    final peers = <String, LanPeer>{};
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    var remaining = 128;
    Future<void> searchOn(LanNetwork network) async {
      if (network.mask == 0xfffffffe) return;
      RawDatagramSocket? socket;
      StreamSubscription<RawSocketEvent>? sub;
      try {
        final bound = socket = await RawDatagramSocket.bind(network.localAddress, 0);
        if (done.isCompleted) return;
        final query = Uint8List(_packetSize)
          ..setAll(0, _magic)
          ..[8] = 1
          ..setAll(9, randomBytes(16));
        LanSocket.bindDatagram(bound);
        bound.writeEventsEnabled = false;
        bound.broadcastEnabled = true;
        sub = bound.listen((event) {
          if (event != RawSocketEvent.read) return;
          while (!done.isCompleted) {
            final packet = bound.receive();
            if (packet == null) return;
            if (--remaining == 0) finish();
            final peer = parseReply(packet, query, networks);
            if (peer == null || !network.reaches(number(packet.address))) continue;
            peers.putIfAbsent(peer.fingerprint, () => peer);
            if (peers.length == limit || peer.fingerprint == untilFingerprint) finish();
          }
        }, onError: (Object _) {}, cancelOnError: true);
        bound.send(query, addressOf(network.broadcast), port);
        await done.future;
      } on SocketException {
        return;
      } finally {
        socket?.close();
        await sub?.cancel();
      }
    }

    final timer = Timer(const Duration(milliseconds: 1800), finish);
    try {
      await Future.wait(networks.map(searchOn));
      return peers.values.toList();
    } finally {
      timer.cancel();
    }
  }
}
