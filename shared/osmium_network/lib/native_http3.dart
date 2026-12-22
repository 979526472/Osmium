import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Receive = Void Function(
  Uint64,
  Int32,
  Pointer<Uint8>,
  IntPtr,
  Pointer<Void>,
);
typedef _Open = Uint64 Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<NativeFunction<_Receive>>,
);
typedef _OpenDart = int Function(
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<NativeFunction<_Receive>>,
);

final class _Api {
  _Api(DynamicLibrary lib)
    : open = lib.lookupFunction<_Open, _OpenDart>('osmium_h3_open'),
      send = lib
          .lookupFunction<
            Int32 Function(Uint64, Pointer<Uint8>, IntPtr, Uint64),
            int Function(int, Pointer<Uint8>, int, int)
          >('osmium_h3_send'),
      close = lib.lookupFunction<Void Function(Uint64), void Function(int)>(
        'osmium_h3_close',
      ),
      release = lib
          .lookupFunction<
            Void Function(Pointer<Void>),
            void Function(Pointer<Void>)
          >('osmium_h3_release');

  final _OpenDart open;
  final int Function(int, Pointer<Uint8>, int, int) send;
  final void Function(int) close;
  final void Function(Pointer<Void>) release;

  static _Api? load() {
    try {
      if (Platform.isIOS) return _Api(DynamicLibrary.process());
      final path = Platform.isWindows
          ? 'osmium_h3.dll'
          : Platform.isMacOS
          ? '@executable_path/../Frameworks/libosmium_h3.dylib'
          : 'libosmium_h3.so';
      return _Api(DynamicLibrary.open(path));
    } catch (_) {
      return null;
    }
  }
}

final class NativeHttp3 {
  static final _api = _Api.load();
  final _stream = StreamController<List<int>>();
  final _ready = Completer<bool>();
  late final NativeCallable<_Receive> _callback;
  int _id = 0;
  bool _closed = false;
  Stream<List<int>> get input => _stream.stream;

  static Future<NativeHttp3?> connect(
    Uri url,
    String? ip,
    String? version,
    String? auth,
  ) async {
    final api = _api;
    if (api == null || (version == null && auth?.startsWith('Bearer ') != true))
      return null;
    final connection = NativeHttp3();
    final callback = connection._callback = NativeCallable<_Receive>.listener(
      connection._receive,
    );
    callback.keepIsolateAlive = false;
    connection._id = using(
      (arena) => api.open(
        url.toString().toNativeUtf8(allocator: arena),
        (ip ?? '').toNativeUtf8(allocator: arena),
        (version ?? '').toNativeUtf8(allocator: arena),
        (auth?.substring(7) ?? '').toNativeUtf8(allocator: arena),
        callback.nativeFunction,
      ),
    );
    if (connection._id == 0) {
      callback.close();
      return null;
    }
    if (await connection._ready.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () => false,
    ))
      return connection;
    connection.close();
    return null;
  }

  void _receive(
    int id,
    int kind,
    Pointer<Uint8> bytes,
    int length,
    Pointer<Void> owner,
  ) {
    if (kind == 0) {
      _closed = true;
      if (!_ready.isCompleted) _ready.complete(false);
      unawaited(_stream.close());
      _callback.close();
    } else if (kind == 1) {
      if (!_ready.isCompleted) _ready.complete(true);
    } else {
      try {
        if (!_closed)
          _stream.add(Uint8List.fromList(bytes.asTypedList(length)));
      } finally {
        _api!.release(owner);
      }
    }
  }

  bool send(Uint8List bytes, int ack) {
    if (_closed) return false;
    final ptr = malloc<Uint8>(bytes.length);
    try {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
      return _api!.send(_id, ptr, bytes.length, ack) != 0;
    } finally {
      malloc.free(ptr);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _api!.close(_id);
  }
}
