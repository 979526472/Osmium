import 'dart:io';

class LocalProxyPolicy {
  bool bypass = true;
  Map<String, String> systemProxy = const {};

  String findProxy(Uri uri) {
    if (bypass) return 'DIRECT';
    final secure = uri.scheme == 'https';
    final key = secure ? 'https' : 'http';
    return systemProxy['$key://${uri.host}:${uri.hasPort ? uri.port : (secure ? 443 : 80)}'] ??
        HttpClient.findProxyFromEnvironment(uri.replace(scheme: key));
  }

  HttpClient createClient() => HttpClient()..findProxy = findProxy;
}
