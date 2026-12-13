import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/services/network/lan_channel.dart';
import 'package:osmium_mobile/services/network/lan_network.dart';

typedef LanConfirmation = Future<bool> Function(
  String name,
  String code,
  Future<void> cancelled,
);

String lanErrorText(Object error) {
  final text = OsmiumI18n.current;
  return switch (error) {
    LanError.address => text.lanInvalidAddress,
    LanError.identity => text.lanIdentityMismatch,
    LanError.pairingClosed => text.lanPairClosed,
    LanError.declined => text.lanDenied,
    LanError.revoked => text.lanRevoked,
    LanError.busy => text.lanBusy,
    LanError.full => text.lanFull,
    LanError.storage => text.lanStorage,
    LanError.media => text.lanMedia,
    TimeoutException() => text.lanTimeout,
    _ => text.lanUnavailable,
  };
}

class LanClient {
  LanClient._();
  static final instance = LanClient._();
  Future<LanIdentity>? _loadingIdentity;
  bool _pairing = false;
  static final _validFingerprint = RegExp(r'^[0-9A-F]{64}$');

  Future<LanIdentity> _identity() async {
    final pending = _loadingIdentity ??= LanIdentity.load();
    try {
      return await pending;
    } catch (_) {
      if (identical(_loadingIdentity, pending)) _loadingIdentity = null;
      rethrow;
    }
  }

  Future<Map<String, LanPeer>> savedHosts() async {
    try {
      final raw = await LanIdentity.storage.read(key: LanIdentity.peersKey);
      if (raw == null) return {};
      if (raw.length > 65536) throw LanError.storage;
      final entries = jsonDecode(raw) as List;
      if (entries.length > LanNetwork.limit) throw LanError.storage;
      final peers = <String, LanPeer>{};
      for (final entry in entries) {
        final fingerprint = entry['fingerprint'] as String;
        final name = entry['name'] as String;
        final address = entry['address'] as String;
        final port = entry['port'] as int;
        if (!_validFingerprint.hasMatch(fingerprint) ||
            utf8.encode(name).length > 64 ||
            address.length > 15 ||
            port < 1024 ||
            port > 65535) {
          throw LanError.storage;
        }
        peers[fingerprint] = LanPeer(fingerprint, name, address, port);
      }
      return peers;
    } catch (_) {
      throw LanError.storage;
    }
  }

  Future<void> _save(Map<String, LanPeer> hosts) async {
    if (hosts.length > LanNetwork.limit) throw LanError.full;
    try {
      await LanIdentity.storage.write(
        key: LanIdentity.peersKey,
        value: jsonEncode(hosts.values.toList()),
      );
    } catch (_) {
      throw LanError.storage;
    }
  }

  Future<void> forget(LanPeer peer) async {
    if (_pairing) throw LanError.busy;
    final hosts = await savedHosts();
    if (hosts.remove(peer.fingerprint) != null) await _save(hosts);
  }

  Future<LanPeer> probe(String address, int port, {String? pin}) async {
    LanNetwork.endpoint(address, port);
    final channel = await LanChannel.open(
      await _identity(),
      address,
      port,
      pin: pin,
    );
    try {
      await channel.send(LanMessage.probe);
      final name = LanNetwork.decodeName(
        await channel.expect(LanMessage.deviceName, size: null),
      );
      return LanPeer(channel.fingerprint, name, address, port);
    } finally {
      channel.close();
    }
  }

  Future<LanPeer> pair(
    LanPeer peer,
    String localName,
    LanConfirmation confirm,
  ) async {
    if (_pairing) throw LanError.busy;
    _pairing = true;
    LanChannel? channel;
    final cancelled = Completer<void>();
    try {
      final hosts = await savedHosts();
      if (hosts.length >= LanNetwork.limit &&
          !hosts.containsKey(peer.fingerprint)) {
        throw LanError.full;
      }
      final identity = await _identity();
      final link = channel = await LanChannel.open(
        identity,
        peer.address,
        peer.port,
        pin: peer.fingerprint,
      );
      await link.send(LanMessage.pair, LanNetwork.encodeName(localName));
      final name = LanNetwork.decodeName(
        await link.expect(LanMessage.deviceName, size: null),
      );
      final code = await _verificationCode(link, identity.fingerprint);
      Future<void> approve() async {
        if (!await confirm(name, code, cancelled.future)) {
          await link.send(LanMessage.rejected, [2]);
          throw LanError.declined;
        }
        await link.send(LanMessage.pairApproved);
      }

      await Future.wait<void>([
        link.expect(LanMessage.pairApproved, seconds: 90).then<void>((_) {}),
        approve(),
      ], eagerError: true).timeout(const Duration(seconds: 90));
      await link.expect(LanMessage.pairSaved);
      final paired = peer.withName(name);
      hosts[peer.fingerprint] = paired;
      await _save(hosts);
      return paired;
    } finally {
      cancelled.complete();
      channel?.close();
      _pairing = false;
    }
  }

  Future<String> _verificationCode(
    LanChannel link,
    Uint8List controller,
  ) async {
    final host = List<int>.generate(
      32,
      (i) => int.parse(link.fingerprint.substring(2 * i, 2 * i + 2), radix: 16),
    );
    final nonce = LanNetwork.randomBytes(32);
    List<int> digest(String label, List<int> bytes) => sha256.convert([
      ...ascii.encode('Osmium LAN $label v1'),
      ...controller,
      ...host,
      ...bytes,
    ]).bytes;
    await link.send(
      LanMessage.commitment,
      digest('controller commitment', nonce),
    );
    final commitment = await link.expect(LanMessage.commitment, size: 32);
    await link.send(LanMessage.reveal, nonce);
    final other = await link.expect(LanMessage.reveal, size: 32);
    final expected = digest('host commitment', other);
    var mismatch = 0;
    for (var i = 0; i < 32; i++) {
      mismatch |= commitment[i] ^ expected[i];
    }
    if (mismatch != 0) throw LanError.identity;
    var number = 0;
    for (final byte in digest('pairing verification', [
      ...nonce,
      ...other,
    ]).take(8)) {
      number = (number * 256 + byte) % 100000000;
    }
    final digits = number.toString().padLeft(8, '0');
    return digits.replaceRange(4, 4, ' ');
  }

  Future<LanChannel> openSession(LanPeer target) async {
    final hosts = await savedHosts();
    final saved = hosts[target.fingerprint];
    if (saved == null) throw LanError.revoked;
    final identity = await _identity();
    Future<LanChannel> open(LanPeer peer) => LanChannel.open(
      identity,
      peer.address,
      peer.port,
      pin: saved.fingerprint,
    );
    try {
      return await open(target);
    } catch (_) {
      if (saved.endpoint == target.endpoint) rethrow;
      return open(saved);
    }
  }

  Future<void> rememberAddress(LanPeer peer) async {
    final hosts = await savedHosts();
    final saved = hosts[peer.fingerprint];
    if (saved == null) throw LanError.revoked;
    if (saved.endpoint == peer.endpoint) return;
    hosts[peer.fingerprint] = peer.withName(saved.name);
    await _save(hosts);
  }
}
