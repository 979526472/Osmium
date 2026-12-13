import 'dart:async';
import 'dart:convert';
import 'dart:io';

class RouteIpv4Resolver {
  RouteIpv4Resolver(this.version);

  final String version;
  static const _sources = [
    'https://myip4.ipip.net/s',
    'https://ip.3322.net/',
    'https://ddns.oray.com/checkip',
    'https://ipv4.ddnspod.com/',
    'https://ip9.com.cn/get',
    'https://ip.ustc.edu.cn/myip.php',
    'https://v4.ip.zxinc.org/getip',
    'https://whois.pconline.com.cn/ipJson.jsp?json=true',
  ];
  static const _messages = {
    'register',
    'connect_request',
    'connect_auth',
    'connect_auth_verified',
    'bridge_candidates',
    'p2p_upgrade_signal',
    'relay_fallback',
    'relay_path_request',
  };

  final _age = Stopwatch();
  Future<void>? _pending;
  String? _address;
  bool _refreshSoon = false;

  Map<String, dynamic> attach(Map<String, dynamic> payload) {
    if (!_messages.contains(payload['type'])) return payload;
    final ip = _age.elapsed < const Duration(minutes: 20) ? _address : null;
    return {...payload, 'routeIpv4': ip};
  }

  Future<void> refresh({bool reconnect = false}) {
    if (_pending case final pending?) return pending;
    _refreshSoon = _refreshSoon || reconnect;
    final ttl = _refreshSoon || _address == null ? 1 : 15;
    if (_age.isRunning && _age.elapsed < Duration(minutes: ttl)) {
      return Future.value();
    }
    if (reconnect) _address = null;
    _refreshSoon = false;
    return _pending = _refresh();
  }

  Future<void> _refresh() async {
    try {
      _address = await _resolve();
    } catch (_) {
      _address = null;
    } finally {
      _age
        ..reset()
        ..start();
      _pending = null;
    }
  }

  Future<String?> _resolve() async {
    const budget = Duration(seconds: 2);
    final done = Completer<void>();
    final client = HttpClient()
      ..connectionTimeout = budget
      ..userAgent = 'Osmium/$version'
      ..autoUncompress = false
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (uri, proxyHost, proxyPort) async {
        final addresses = await InternetAddress.lookup(
          uri.host,
          type: InternetAddressType.IPv4,
        ).timeout(budget);
        if (done.isCompleted || addresses.isEmpty || proxyHost != null) {
          throw const SocketException('IPv4 unavailable');
        }
        return SecureSocket.startConnect(addresses.first, uri.port);
      };
    final votes = <String, int>{};
    var remaining = _sources.length;
    Future<void> poll(String source) async {
      final ip = await _query(client, Uri.parse(source));
      if (done.isCompleted) return;
      if (ip != null) votes[ip] = (votes[ip] ?? 0) + 1;
      if (--remaining == 0 || (votes[ip] ?? 0) > _sources.length ~/ 2) {
        done.complete();
      }
    }

    final deadline = Timer(budget, () {
      if (!done.isCompleted) done.complete();
    });
    try {
      for (final source in _sources) {
        unawaited(poll(source));
      }
      await done.future;
      final ranked = votes.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      if (ranked.isEmpty ||
          ranked.length > 1 && ranked.first.value == ranked[1].value) {
        return null;
      }
      return ranked.first.key;
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }

  static Future<String?> _query(HttpClient client, Uri uri) async {
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      if (response.statusCode != 200 || response.contentLength > 4096) {
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 4096) return null;
        bytes.addAll(chunk);
      }
      final body = utf8.decode(bytes, allowMalformed: true).trim();
      final Object? value = switch (uri.host) {
        'ip9.com.cn' => switch (jsonDecode(body)) {
          {'ret': 200, 'data': {'ip': final String ip}} => ip,
          _ => null,
        },
        'ip.ustc.edu.cn' => jsonDecode(body)['myip'],
        'whois.pconline.com.cn' => jsonDecode(body)['ip'],
        'ddns.oray.com' => body.replaceFirst(
          RegExp(r'^Current IP Address:\s*'),
          '',
        ),
        _ => body,
      };
      if (value is! String || value.length > 15) return null;
      final ip = InternetAddress.tryParse(value);
      if (ip == null ||
          ip.type != InternetAddressType.IPv4 ||
          ip.rawAddress.join('.') != value)
        return null;
      return switch (ip.rawAddress) {
        [0 || 10 || 127 || >= 224, _, _, _] ||
        [100, >= 64 && <= 127, _, _] ||
        [169, 254, _, _] ||
        [172, >= 16 && <= 31, _, _] ||
        [192, 168, _, _] ||
        [192, 0, 0 || 2, _] ||
        [192, 88, 99, _] ||
        [198, 18 || 19, _, _] ||
        [198, 51, 100, _] ||
        [203, 0, 113, _] => null,
        _ => value,
      };
    } catch (_) {
      return null;
    }
  }
}
