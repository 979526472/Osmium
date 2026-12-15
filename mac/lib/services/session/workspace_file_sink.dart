import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../core/strings.dart';
import 'aux_channel.dart';
import 'received_file_folders.dart';
import 'workspace_partial.dart';

final _random = Random.secure();

String workspaceFileSuffix() => List.generate(
  5,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

class WorkspaceFileSink implements AuxWorkspaceFile {
  WorkspaceFileSink(this.target, this.verify, this.permission, this.finished,
      {this.ticket, this.size = 0, int start = 0}) {
    final saved = WorkspacePartial.take(ticket, target, size, start);
    if (saved != null) {
      temporary = saved.temporary;
      _file = saved.handle;
      _finishReceipt = ReceivedFileFolders.begin(target);
      return;
    }
    temporary = _temporary(target)..createSync(exclusive: true);
    try {
      _file = temporary.openSync(mode: FileMode.writeOnly);
      _finishReceipt = ReceivedFileFolders.begin(target);
    } on FileSystemException {
      temporary.deleteSync();
      rethrow;
    }
  }

  final String target;
  final void Function() verify;
  final bool Function() permission;
  final void Function(bool committed) finished;
  late final File temporary;
  final String? ticket;
  final int size;
  late final RandomAccessFile _file;
  late final void Function(bool) _finishReceipt;
  Future<void>? _writing;
  bool _active = true;
  bool _committing = false;
  bool _committed = false;
  bool _moved = false;

  static File _temporary(String target) =>
      File('${File(target).parent.path}/.osmium-incoming-${workspaceFileSuffix()}');

  // Probe the actual destination volume before granting a data transfer.
  // Never touch the requested name, even when the directory looks empty.
  static bool canPublish(String target) {
    final source = _temporary(target)..createSync(exclusive: true);
    final destination = _temporary(target);
    var moved = false;
    try {
      moved = _publish(source.path, destination.path);
      destination.deleteSync();
      return true;
    } on FileSystemException {
      return false;
    } finally {
      if (!moved) source.deleteSync();
    }
  }

  @override
  bool get allowed => _active && permission();

  @override
  Future<void> write(Uint8List bytes) {
    if (!allowed) throw FileSystemException(appStrings.fileAccessRevoked);
    return _writing = _file.writeFrom(bytes).then<void>((_) {});
  }

  @override
  Future<void> commit() async {
    if (!allowed) throw FileSystemException(appStrings.fileAccessRevoked);
    _committing = true;
    try {
      await _file.close();
      if (!allowed) throw FileSystemException(appStrings.fileAccessRevoked);
      verify();
      _moved = _publish(temporary.path, target);
      _committed = true;
    } finally {
      _active = false;
      _committing = false;
      _cleanup();
    }
  }

  @override
  Future<void> abort() async {
    if (!_active) return;
    _active = false;
    if (_committing) return; // commit will observe cancellation and clean up
    try {
      await _writing;
      if (ticket != null) {
        final partial = WorkspacePartial(target, temporary, _file, size, await _file.position());
        if (partial.park(ticket)) {
          _finishReceipt(false);
          finished(false);
          return;
        }
      }
    } on Exception {
      // A failed write still needs its temporary file removed.
    }
    try {
      await _file.close();
    } on FileSystemException {
      // The stream may already be closed.
    } finally {
      _cleanup();
    }
  }

  void _cleanup() {
    try {
      if (!_moved) temporary.deleteSync();
    } on FileSystemException {
      // The committed file already has its own name.
    }
    _finishReceipt(_committed);
    finished(_committed);
  }

  // Both rename variants fail if the name already exists. Older libc versions
  // or filesystems may only support link(2), which has the same guarantee.
  static final _libc = DynamicLibrary.process();
  static final _symbol = Platform.isMacOS ? 'renameatx_np' : 'renameat2';
  static final _rename = _libc.providesSymbol(_symbol)
      ? _libc.lookupFunction<
          Int32 Function(Int32, Pointer<Utf8>, Int32, Pointer<Utf8>, Uint32),
          int Function(int, Pointer<Utf8>, int, Pointer<Utf8>, int)
        >(_symbol)
      : null;
  static final _link = _libc
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Utf8>, Pointer<Utf8>)
      >('link');

  // Returns true if the source name was consumed by the rename.
  static bool _publish(String temporary, String target) {
    final from = temporary.toNativeUtf8();
    final to = target.toNativeUtf8();
    try {
      final cwd = Platform.isMacOS ? -2 : -100; // AT_FDCWD
      final exclusive = Platform.isMacOS ? 4 : 1; // RENAME_EXCL / RENAME_NOREPLACE
      if (_rename?.call(cwd, from, cwd, to, exclusive) == 0) return true;
      if (_link(from, to) == 0) return false;
      throw FileSystemException(appStrings.fileSaveConflict);
    } finally {
      calloc.free(from);
      calloc.free(to);
    }
  }
}
