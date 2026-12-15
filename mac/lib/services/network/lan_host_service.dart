import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:osmium_network/lan_channel.dart';
import 'package:osmium_network/lan_client.dart';
import 'package:osmium_network/lan_network.dart';

import '../session/host_session_controller.dart';
import 'lan_media.dart';
import 'lan_tls.dart';

typedef LanPairingApproval = Future<bool> Function(
  String name,
  String address,
  String code,
  Future<void> closed,
);

class LanHostService extends ChangeNotifier {
  LanHostService(this.host, this._name, this._approve);

  static const _enabledKey = 'osmium_lan_host_enabled_v1';
  static const _controllersKey = 'osmium_lan_authorized_controllers_v1';
  final HostSessionController host;
  final String Function() _name;
  final LanPairingApproval _approve;
  final _controllers = <String, String>{};
  final _clients = <LanTls>{};
  final _links = <LanChannel>{};
  final _connections = _Limit(24, 6, 10000);
  final _prompts = _PairingPromptLimit();
  final _queries = _Limit(96, 8, 10000);
  ServerSocket? _listener;
  String? _fingerprint;
  LanPairingCode? _invitation;
  Timer? _qrRefresh;
  RawDatagramSocket? _discovery;
  bool _enabled = false, _busy = true, _pairing = false, _disposed = false;
  int _generation = 0;
  String? error;
  bool get enabled => _enabled;
  bool get busy => _busy || _pairing;
  Map<String, String> get controllers => Map.unmodifiable(_controllers);
  bool get _accepting => !_disposed && _enabled && host.enabled && _listener != null;
  bool get canShowPairingCode => _accepting && !_busy && host.canAcceptConnection;

  String? get pairingCode {
    final fingerprint = _fingerprint;
    final listener = _listener;
    if (!canShowPairingCode || fingerprint == null || listener == null) return null;
    final networks = LanNetwork.interfaces();
    final current = _invitation;
    final addresses = networks.map((network) => network.localAddress.address).toSet().toList();
    if (current != null && current.valid && listEquals(current.addresses, addresses)) {
      return current.payload;
    }
    hidePairingCode();
    final next = LanPairingCode.issue(fingerprint, listener.port, networks);
    if (next == null) return null;
    _invitation = next;
    _qrRefresh = Timer(LanPairingCode.lifetime, () {
      hidePairingCode();
      if (!_disposed) notifyListeners();
    });
    return next.payload;
  }

  void hidePairingCode() {
    _qrRefresh?.cancel();
    _qrRefresh = null;
    _invitation?.discard();
    _invitation = null;
  }

  Future<void> initialize() async {
    try {
      final stored = await LanIdentity.storage.read(key: _controllersKey);
      if (stored != null) {
        if (stored.length > 65536) throw LanError.storage;
        final entries = Map<String, String>.from(jsonDecode(stored) as Map);
        if (entries.length > LanNetwork.limit ||
            entries.keys.any((pin) => !RegExp(r'^[0-9A-F]{64}$').hasMatch(pin))) {
          throw LanError.storage;
        }
        _controllers.addAll(entries);
      }
      _enabled = await LanIdentity.storage.read(key: _enabledKey) == '1';
      if (_disposed) return;
      host.addListener(_onHostChanged);
      if (_enabled && host.enabled) await _start();
    } catch (failure) {
      _stop();
      error = lanErrorText(failure);
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setEnabled(bool value) async {
    if (_busy || _disposed || host.streaming) return;
    _busy = true;
    error = null;
    notifyListeners();
    try {
      if (!value) {
        _enabled = false;
        _stop();
      }
      await LanIdentity.storage.write(key: _enabledKey, value: value ? '1' : '0');
      _enabled = value;
      if (value && host.enabled && !_disposed) await _start();
    } catch (failure) {
      _stop();
      error = lanErrorText(failure);
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> revoke(String pin) async {
    if (busy || !_controllers.containsKey(pin)) return;
    _busy = true;
    notifyListeners();
    try {
      final next = {..._controllers}..remove(pin);
      await LanIdentity.storage.write(key: _controllersKey, value: jsonEncode(next));
      _controllers.remove(pin);
      _prompts.clear(pin);
      hidePairingCode();
      for (final link in _links.where((link) => link.fingerprint == pin)) {
        link.close();
      }
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _onHostChanged() {
    if (_disposed || !_enabled) return;
    if (!host.enabled) {
      _stop();
    } else if (_listener == null && !_busy && error == null) {
      unawaited(setEnabled(true));
    }
  }

  Future<void> _start() async {
    if (_listener != null) return;
    final generation = ++_generation;
    final identity = await LanClient.instance.identity();
    if (_disposed || generation != _generation) return;
    final listener = await ServerSocket.bind(InternetAddress.anyIPv4, LanNetwork.port, backlog: 12);
    if (_disposed || generation != _generation || !host.enabled) {
      await listener.close();
      return;
    }
    _listener = listener;
    _fingerprint = LanNetwork.hex(identity.fingerprint);
    listener.listen(
      (socket) => unawaited(_handle(socket, identity)),
      onError: (Object e) {
        if (_listener != listener) return;
        _stop();
        error = lanErrorText(e);
        notifyListeners();
      },
    );
    final udp = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      LanNetwork.port,
      reuseAddress: false,
    );
    if (!_accepting || generation != _generation) {
      udp.close();
      return;
    }
    _discovery = udp;
    udp.writeEventsEnabled = false;
    udp.listen((event) {
      if (event != RawSocketEvent.read || !_accepting || udp != _discovery) return;
      try {
        final query = udp.receive();
        if (query == null || !_queries.allow(query.address.address)) return;
        final reply = LanNetwork.discoveryResponse(query, identity.fingerprint, _name());
        if (reply == null) return;
        LanNetwork.endpoint(query.address.address, query.port);
        udp.send(reply, query.address, query.port);
      } on Object {
        return;
      }
    }, onError: (Object _) {});
  }

  Future<void> _handle(Socket socket, LanIdentity identity) async {
    LanTls? tls;
    LanChannel? link;
    try {
      final ip = socket.remoteAddress.address;
      if (!_accepting || _clients.length >= 6 || !_connections.allow(ip)) return;
      final (candidates, _) = LanNetwork.candidates(ip, socket.remotePort);
      final network = socket.address.address == '0.0.0.0'
          ? candidates.first
          : candidates.firstWhere((n) => socket.address.address == n.localAddress.address);
      socket.setOption(SocketOption.tcpNoDelay, true);
      tls = LanTls(socket);
      _clients.add(tls);
      link = await tls.accept(network.local).timeout(const Duration(seconds: 4));
      if (!_accepting || link.fingerprint == LanNetwork.hex(identity.fingerprint)) return;
      _links.add(link);
      final (type, payload) = await link.readMessage().timeout(const Duration(seconds: 4));
      if (!_accepting) return;
      switch (type) {
        case LanMessage.probe when payload.isEmpty:
          await link.send(LanMessage.deviceName, LanNetwork.encodeName(_name()));
        case LanMessage.pair:
        case LanMessage.pairQr:
          await _pair(link, identity, ip, payload, qr: type == LanMessage.pairQr);
        case LanMessage.connect when payload.length == 2:
          final pin = link.fingerprint;
          final name = _controllers[pin];
          if (name == null) return await link.reject(LanError.revoked);
          final port = ByteData.sublistView(payload).getUint16(0);
          if (port == 0) return;
          if (_pairing) return await link.reject(LanError.busy);
          await host.acceptLan(link, name, ip, port, () => _accepting && _controllers.containsKey(pin));
        default:
          return;
      }
    } catch (_) {
      return;
    } finally {
      _links.remove(link);
      _clients.remove(tls);
      link?.close();
      tls?.close();
      socket.destroy();
    }
  }

  Future<void> _pair(LanChannel link, LanIdentity identity, String address, Uint8List payload,
      {required bool qr}) async {
    if (busy || !host.canAcceptConnection) return link.reject(LanError.busy);
    final invitation = qr ? _invitation : null;
    if (qr && (invitation == null || !invitation.verify(link.fingerprint, payload))) {
      return link.reject(LanError.invalidPairingCode);
    }
    final name = LanNetwork.decodeName(qr ? Uint8List.sublistView(payload, LanPairingCode.proofSize) : payload);
    if (!_controllers.containsKey(link.fingerprint) && _controllers.length >= LanNetwork.limit) {
      return link.reject(LanError.full);
    }
    _pairing = true;
    notifyListeners();
    final LanError? rejection;
    try {
      rejection = await _authorizePairing(link, identity, address, name, invitation);
    } finally {
      _pairing = false;
      if (!_disposed) notifyListeners();
    }
    if (rejection != null) return link.reject(rejection);
    await link.send(LanMessage.pairSaved);
  }

  Future<LanError?> _authorizePairing(LanChannel link, LanIdentity identity, String address, String name,
      LanPairingCode? invitation) async {
    await link.send(LanMessage.deviceName, LanNetwork.encodeName(_name()));
    if (invitation != null) {
      await link.expect(LanMessage.pairApproved);
      if (_invitation != invitation || !invitation.valid) return LanError.invalidPairingCode;
      hidePairingCode();
    } else {
      final code = await LanClient.verificationCode(
        link,
        identity.fingerprint,
        hosting: true,
      ).timeout(const Duration(seconds: 4));
      if (!_accepting || !host.canAcceptConnection) return LanError.busy;
      if (!_prompts.allow(address, link.fingerprint)) return LanError.pairingRateLimited;
      if (!await _confirmPairing(link, name, address, code)) return LanError.declined;
    }
    if (!_accepting || !host.canAcceptConnection || link.closed) return LanError.unavailable;
    final entries = {..._controllers, link.fingerprint: name};
    await LanIdentity.storage.write(key: _controllersKey, value: jsonEncode(entries));
    _controllers[link.fingerprint] = name;
    _prompts.clear(link.fingerprint);
    return null;
  }

  Future<bool> _confirmPairing(LanChannel link, String name, String address, String code) async {
    final closed = Completer<void>();
    try {
      final accepted = _approve(name, address, code, closed.future);
      final peer = link.expect(LanMessage.pairApproved, seconds: 90);
      final allowed = await Future.any([accepted, peer.then((_) => accepted)])
          .timeout(const Duration(seconds: 90), onTimeout: () => false);
      if (!allowed) {
        _prompts.declined(link.fingerprint);
        return false;
      }
      if (!_accepting || !host.canAcceptConnection) return false;
      await link.send(LanMessage.pairApproved);
      await peer;
      return true;
    } finally {
      closed.complete();
    }
  }

  void _stop() {
    ++_generation;
    hidePairingCode();
    _listener?.close();
    _listener = null;
    _fingerprint = null;
    _discovery?.close();
    _discovery = null;
    for (final link in _links) {
      link.close();
    }
    for (final client in _clients) {
      client.close();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    host.removeListener(_onHostChanged);
    _stop();
    super.dispose();
  }
}

class _PairingPromptLimit {
  final _clock = Stopwatch()..start();
  final _recent = <({String address, String pin, int started, bool declined})>[];

  bool allow(String address, String pin) {
    final now = _clock.elapsedMilliseconds;
    _recent.removeWhere((entry) => now - entry.started >= 60000);
    final attempts = _recent.where((entry) =>
        entry.address == address && !(entry.declined && entry.pin == pin));
    if (_recent.length >= 6 || attempts.length >= 2) return false;
    _recent.add((address: address, pin: pin, started: now, declined: false));
    return true;
  }

  void declined(String pin) {
    final last = _recent.last;
    if (last.pin == pin) {
      _recent.last = (address: last.address, pin: pin, started: last.started, declined: true);
    }
  }

  void clear(String pin) => _recent.removeWhere((entry) => entry.pin == pin);
}

class _Limit {
  _Limit(this.total, this.perAddress, this.intervalMs);
  final int total, perAddress, intervalMs;
  final _elapsed = Stopwatch()..start();
  final _counts = <String, int>{};
  int _used = 0;

  bool allow(String address) {
    if (_elapsed.elapsedMilliseconds >= intervalMs) {
      _counts.clear();
      _used = 0;
      _elapsed.reset();
    }
    final count = _counts[address] ?? 0;
    if (_used >= total || count >= perAddress) return false;
    _counts[address] = count + 1;
    _used++;
    return true;
  }
}
