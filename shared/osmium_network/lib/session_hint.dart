import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'lan_channel.dart';
import 'lan_client.dart';
import 'lan_network.dart';

class SessionHint {
  SessionHint._(this.target, this.owner, this.viewOnly, this.peer);

  final String target;
  final String owner;
  final bool viewOnly;
  final LanPeer? peer;
  static const _key = 'osmium_interrupted_session_v1';
  static final _run = '$pid-${LanNetwork.hex(LanNetwork.randomBytes(12))}';
  static final _deviceId = RegExp(r'^[0-9]{9}$');
  static Future<void> _writes = Future.value();

  static String scope(String? user, String server) =>
      sha256.convert(utf8.encode(jsonEncode([user, server]))).toString();

  static Future<SessionHint?> previous(String scope) async {
    try {
      final raw = await LanIdentity.storage.read(key: _key);
      if (raw == null || raw.length > 1024) return null;
      final hint = jsonDecode(raw) as Map<String, dynamic>;
      if (hint['run'] == _run) return null;
      final elapsed = DateTime.now().millisecondsSinceEpoch - (hint['time'] as int);
      if (elapsed < 0 || elapsed > const Duration(minutes: 30).inMilliseconds) return null;
      final target = hint['target'] as String;
      final viewOnly = hint['view'] != false;
      if (target.startsWith('lan:')) {
        final peer = (await LanClient.instance.savedHosts())[target.substring(4)];
        return peer == null ? null : SessionHint._(target, '', viewOnly, peer);
      }
      if (hint['owner'] != scope || !_deviceId.hasMatch(target)) return null;
      return SessionHint._(target, scope, viewOnly, null);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _serialize(Future<void> Function() work) =>
      _writes = _writes.then((_) => work()).catchError((Object _) {});

  final _id = LanNetwork.hex(LanNetwork.randomBytes(16));
  Timer? _refresh;
  bool _closed = false;

  factory SessionHint(String target, String scope, bool viewOnly, LanPeer? peer) =>
      SessionHint._(peer?.id ?? target, scope, viewOnly, peer);

  void begin() {
    if (_closed || _refresh != null || (peer == null && !_deviceId.hasMatch(target))) return;
    void update() {
      final value = jsonEncode({
        'id': _id,
        'run': _run,
        'owner': peer == null ? owner : '',
        'view': viewOnly,
        'target': target,
        'time': DateTime.now().millisecondsSinceEpoch,
      });
      unawaited(_serialize(() => LanIdentity.storage.write(key: _key, value: value)));
    }
    update();
    _refresh = Timer.periodic(const Duration(minutes: 5), (_) => update());
  }

  void finish() {
    if (_closed || _refresh == null) return;
    _closed = true;
    _refresh?.cancel();
    unawaited(_serialize(() async {
      final raw = await LanIdentity.storage.read(key: _key);
      if (raw != null && raw.length < 1024 && jsonDecode(raw)['id'] == _id) {
        await LanIdentity.storage.delete(key: _key);
      }
    }));
  }
}
