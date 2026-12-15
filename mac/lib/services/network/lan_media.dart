import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:osmium_network/lan_native.dart';
import 'package:osmium_network/lan_network.dart';

String lanErrorText(Object error) => switch (error) {
  LanError.address => '请使用同一局域网内的IPv4地址，端口范围为1024至65535。',
  LanError.identity => '设备证书不匹配，请核实对方设备身份。',
  LanError.pairingClosed => '请在旧版被控电脑上允许新设备配对，或更新客户端。',
  LanError.declined => '配对或连接已取消。',
  LanError.revoked => '设备未授权，请移除旧配对后重新配对。',
  LanError.busy => '设备忙，请稍后重试。',
  LanError.full => '配对列表已满，请移除不再使用的设备。',
  LanError.storage => '无法读取或保存配对信息，请检查系统密钥存储。',
  LanError.media => '无法建立加密的局域网串流。',
  TimeoutException() => '局域网请求超时。',
  _ => '连接失败，请检查本地网络权限和对方的局域网设置。',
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
