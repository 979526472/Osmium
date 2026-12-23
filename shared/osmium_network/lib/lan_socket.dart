import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'lan_native.dart';

final class LanSocket {
  static final _mobile = _supportsRouting();

  static bool _supportsRouting() {
    if (!(Platform.isAndroid ||
        Platform.isIOS ||
        Platform.operatingSystem == 'ohos')) {
      return false;
    }
    try {
      return const [
        'OsmiumMobile_SetLanProxyBypass',
        'OsmiumMobile_NeedsLanRoute',
        'OsmiumMobile_BindLanDatagram',
        'OsmiumMobile_OpenLanTcp',
      ].every(LanNative.library.providesSymbol);
    } on ArgumentError {
      return false;
    }
  }

  static final _random = Random.secure();
  static bool? _bypass;

  static void setBypassLocalProxy(bool enabled) {
    if (!_mobile || _bypass == enabled) return;
    _bypass = enabled;
    LanNative.setLanProxyBypass(enabled ? 1 : 0);
  }

  static int _ipv4(InternetAddress address) =>
      ByteData.sublistView(address.rawAddress).getUint32(0);

  static bool needsRoute(InternetAddress local) =>
      _mobile &&
      _bypass != false &&
      local.type == InternetAddressType.IPv4 &&
      LanNative.needsLanRoute(_ipv4(local)) != 0;

  static bool bindDatagram(RawDatagramSocket socket) {
    if (!needsRoute(socket.address)) return false;
    try {
      final handle = ResourceHandle.fromRawDatagramSocket(socket);
      final bytes = SocketControlMessage.fromHandles([handle]).data;
      if (bytes.length != 4) return false;
      final fd = ByteData.sublistView(bytes).getInt32(0, Endian.host);
      return LanNative.bindLanDatagram(fd, _ipv4(socket.address)) != 0;
    } on UnsupportedError {
      return false;
    }
  }

  static Future<RawSocket> connect(
    InternetAddress local,
    InternetAddress host,
    int port,
    Duration timeout,
  ) async {
    if (needsRoute(local)) {
      final socket = await _connectBound(
        _ipv4(local),
        _ipv4(host),
        port,
        timeout,
      );
      if (socket != null) return socket;
    }
    return RawSocket.connect(
      host,
      port,
      sourceAddress: local,
      timeout: timeout,
    );
  }

  static Future<int> _dial(
    int local,
    int peer,
    int port,
    int timeoutMs,
    String path,
  ) => Isolate.run(() {
    final name = path.toNativeUtf8();
    try {
      return LanNative.openLanTcp(local, peer, port, timeoutMs, name);
    } finally {
      malloc.free(name);
    }
  });

  static Future<RawSocket?> _connectBound(
    int local,
    int peer,
    int port,
    Duration timeout,
  ) async {
    final suffix = List.generate(
      6,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final path = '${Directory.systemTemp.path}/o$suffix';
    RawServerSocket? listener;
    RawSocket? channel;
    final int error;
    try {
      final address = InternetAddress(path, type: InternetAddressType.unix);
      listener = await RawServerSocket.bind(address, 0, backlog: 1);
      final status = await _dial(
        local,
        peer,
        port,
        timeout.inMilliseconds,
        path,
      );
      if (status == 0) return null;
      if (status > 0) {
        channel = await listener.first.timeout(const Duration(seconds: 1));
        final message = channel.readMessage(1);
        if (message == null || message.controlMessages.length != 1) return null;
        return message.controlMessages.single
            .extractHandles()
            .single
            .toRawSocket();
      }
      error = -status;
    } on UnsupportedError {
      return null;
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    } finally {
      await channel?.close();
      await listener?.close();
      if (listener != null) {
        try {
          await File(path).delete();
        } on FileSystemException {}
      }
    }
    if (error == (Platform.isIOS ? 60 : 110)) {
      throw TimeoutException('LAN connection timed out', timeout);
    }
    throw SocketException(
      'LAN connection failed',
      osError: OSError('connect', error),
      port: port,
    );
  }
}
