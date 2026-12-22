import 'dart:ffi';
import 'dart:typed_data';

import '../engine/osmium_engine.dart';
import '../signaling/signaling_client.dart';

Uri buildRelayUri(
  String serverUrl,
  String relayPath,
  String sessionId,
  String relayToken, {
  String role = 'client',
  String? routeId,
}) {
  final trimmed = relayPath.trim();
  final query = {
    'sessionId': sessionId,
    'role': role,
    'routeId': ?routeId,
    'flow': '1',
  };
  if (Uri.parse(trimmed).hasScheme) {
    final parsed = Uri.parse(trimmed);
    if ((!parsed.isScheme('https') && !parsed.isScheme('wss')) ||
        parsed.userInfo.isNotEmpty || parsed.hasFragment || parsed.hasQuery) {
      throw const FormatException('Invalid relay endpoint');
    }
    final normalizedPath = parsed.path.isEmpty || parsed.path == '/'
        ? '/relay'
        : parsed.path;
    return parsed.replace(
      path: normalizedPath,
      queryParameters: query,
    );
  }
  final baseUri = Uri.parse(SignalingClient.normalizeServerUrl(serverUrl));
  final normalizedPath = trimmed.isEmpty
      ? '/relay'
      : (trimmed.startsWith('/') ? trimmed : '/$trimmed');
  return baseUri.replace(path: normalizedPath, queryParameters: query);
}

Uint8List? pollRelayBatch(OsmiumEngine engine, Pointer<Void> transport) {
  final batch = BytesBuilder(copy: false);
  var count = 0;
  while (count < 48) {
    final pkt = engine.pollRelayOutgoing(transport);
    if (pkt == null || pkt.isEmpty) break;
    final hdr = ByteData(2)..setUint16(0, pkt.length, Endian.little);
    batch.add(hdr.buffer.asUint8List());
    batch.add(pkt);
    count++;
    if (batch.length >= 32 * 1024) break;
  }
  return batch.length == 0 ? null : batch.takeBytes();
}
