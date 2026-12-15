import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

class WorkspacePartial {
  WorkspacePartial(this.target, this.temporary, this.handle, this.size, this.start);

  final String target;
  final File temporary;
  final RandomAccessFile handle;
  final int size;
  final int start;
  Timer? _expiry;
  static final _pending = <String, WorkspacePartial>{};
  static final _random = Random.secure();
  static final _valid = RegExp(r'^[a-fA-F0-9]{64}$');

  static String ticket() => List.generate(
    32, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static Future<({int start, String prefix})> inspect(String? key, String target, int size) async {
    final stored = _pending[key];
    if (stored == null || stored.target != target || stored.size != size) {
      return (start: 0, prefix: '');
    }
    final hash = await sha256.bind(stored.temporary.openRead(0, stored.start)).first;
    if (_pending[key] != stored) throw const FileSystemException('临时文件已过期');
    return (start: stored.start, prefix: hash.toString().toUpperCase());
  }

  static WorkspacePartial? take(String? key, String target, int size, int start) {
    final partial = _pending[key];
    if (partial == null || partial.target != target || partial.size != size || partial.start != start) {
      if (start == 0) return null;
      throw const FileSystemException('无法继续上次的传输');
    }
    _pending.remove(key);
    partial._expiry?.cancel();
    return partial;
  }

  bool park(String? key) {
    if (key == null || !_valid.hasMatch(key) || start <= 0 || start >= size ||
        _pending.containsKey(key) || _pending.length >= 8) {
      return false;
    }
    _pending[key] = this;
    _expiry = Timer(const Duration(minutes: 5), () {
      if (_pending[key] != this) return;
      _pending.remove(key);
      try {
        handle.closeSync();
        temporary.deleteSync();
      } on FileSystemException {
        return;
      }
    });
    return true;
  }

  static Future<int> verify(RandomAccessFile file, int size, Object? start,
      Object? prefix, bool Function() allowed) async {
    if (start == null || start == 0) return 0;
    if (start is! int || start < 0 || start >= size || prefix is! String || !_valid.hasMatch(prefix)) {
      throw const FileSystemException('无效的续传请求');
    }
    Stream<List<int>> read() async* {
      var left = start;
      while (left > 0) {
        if (!allowed()) throw const FileSystemException('文件传输授权已撤销');
        final bytes = await file.read(min(128 * 1024, left));
        if (bytes.isEmpty) throw const FileSystemException('源文件已改变');
        left -= bytes.length;
        yield bytes;
      }
    }
    final hash = await sha256.bind(read()).first;
    if (hash.toString() != prefix.toLowerCase()) throw const FileSystemException('源文件已改变');
    return start;
  }
}
