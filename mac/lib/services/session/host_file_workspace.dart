import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'aux_channel.dart';
import 'workspace_file_sink.dart';
import 'workspace_partial.dart';
import 'workspace_mounts.dart';

Future<bool> canAccessStandaloneFileDirectory(String path) async {
  if (!path.startsWith('/')) return false;
  final directory = Directory(path);
  try {
    if (await directory.resolveSymbolicLinks() != path) return false;
    await directory.list(followLinks: false).take(1).drain<void>();
    return true;
  } on FileSystemException {
    return false;
  }
}

/// Exposes the selected directory to the authenticated controller.
class HostFileWorkspace {
  HostFileWorkspace(
    this.channel, {
    required this.direct,
    required this.fileAllowed,
    required this.roots,
  }) {
    channel.workspaceControlReceived = _receive;
    channel.openWorkspaceFile = _open;
  }

  static const int _parallelFiles = 8;
  static const int _pageSize = 24;
  final AuxTransferChannel channel;
  final bool Function() direct;
  final bool Function() fileAllowed;
  final List<String> roots;
  final _jobs = <int, _WorkspaceJob>{};
  _DirectorySnapshot? _snapshot;
  bool _listing = false;
  bool _closed = false;

  bool get _ready => !_closed && direct();
  bool get _canTransfer => _ready && fileAllowed() && channel.canSendFile;

  void _receive(Uint8List packet) {
    if (!_ready) return;
    try {
      final request = jsonDecode(utf8.decode(packet));
      if (request is! Map<String, dynamic>) return;
      final id = request['id'];
      final op = request['op'];
      if (id is! int || id < 1 || id > 0xffffffff || op is! String) return;
      if (op == 'cancel') {
        _jobs.remove(id)?.cancelled = true;
      } else {
        unawaited(_serve(id, op, request));
      }
    } on FormatException {
      // Ignore invalid control messages.
    }
  }

  Future<void> _serve(int id, String op, Map<String, dynamic> request) async {
    _WorkspaceJob? job;
    RandomAccessFile? stream;
    var error = 'target';
    try {
      if (!_canTransfer) throw const _WorkspaceError('denied');
      if (op == 'upload' || op == 'download') {
        final upload = op == 'upload';
        final size = request['size'];
        if (size is! int || size < 0) throw const _WorkspaceError('size');
        final now = DateTime.now();
        _jobs.removeWhere(
          (_, item) =>
              item.waiting && now.difference(item.created).inSeconds > 25,
        );
        if (_jobs.length >= _parallelFiles || _jobs.containsKey(id))
          throw const _WorkspaceError('busy');
        _jobs[id] = job = _WorkspaceJob(size, upload);
      }
      if (!_ready || job?.cancelled == true) return;
      if (op == 'roots') {
        await _reply(id, {
          'volumes': [
            for (final path in roots)
              if (await canAccessStandaloneFileDirectory(path))
                {'label': workspaceVolumeLabel(path), 'path': path},
          ],
        });
        return;
      }
      final path = request['path'];
      if (path is! String || (path.isEmpty && op != 'list')) {
        throw const _WorkspaceError('target');
      }
      final root = _rootForPath(path);
      switch (op) {
        case 'list':
          var end = path.length;
          while (end > root.length && path[end - 1] == '/') {
            end--;
          }
          final directory = _resolve(root, path.substring(0, end));
          final offset = request['offset'] ?? 0;
          if (offset is! int || offset < 0) {
            throw const _WorkspaceError('target');
          }
          await _reply(id, await _list(root, directory, offset));
          return;
        case 'mkdir':
          _resolve(root, path, createDirectories: true);
          await _reply(id, {});
          return;
        case 'upload':
          final destination = _availableName(
            _resolve(root, path, file: true, createDirectories: true),
          );
          if (!WorkspaceFileSink.canPublish(destination)) {
            throw const _WorkspaceError('volume');
          }
          job!.destination = destination;
          job.verify = () => _resolve(root, destination, file: true);
          final ticket = request['ticket'];
          job.ticket = ticket is String && ticket.length == 64 ? ticket : null;
          final resume = await WorkspacePartial.inspect(job.ticket, destination, job.size);
          job.start = resume.start;
          if (_canTransfer && !job.cancelled &&
              await _reply(id, {'path': destination, 'start': resume.start, 'prefix': resume.prefix})) {
            return;
          }
          break;
        case 'download':
          final source = _resolve(root, path, file: true);
          if (FileSystemEntity.typeSync(source, followLinks: false) !=
              FileSystemEntityType.file) {
            throw const _WorkspaceError('source');
          }
          stream = await File(source).open();
          if (await stream.length() != job!.size)
            throw const _WorkspaceError('changed');
          final start = await WorkspacePartial.verify(stream, job.size, request['start'],
              request['prefix'], () => _canTransfer && !job!.cancelled);
          if (await _reply(id, {'path': source, 'start': start}) &&
              _canTransfer &&
              !job.cancelled) {
            job.waiting = false;
            final outgoing = stream;
            stream = null;
            await channel.sendWorkspaceFile(
              outgoing,
              job.size - start,
              id,
              () => _canTransfer && !job!.cancelled,
            );
          }
          return;
        default:
          throw const _WorkspaceError('unsupported');
      }
    } on _WorkspaceError catch (exception) {
      error = exception.code;
    } on FileSystemException {
      error = 'target';
    } on ArgumentError {
      error = 'target';
    } finally {
      if (stream != null) await stream.close();
      if (job != null && (!job.upload || job.destination == null)) {
        _removeJob(id, job);
      }
    }
    if (job != null) _removeJob(id, job);
    await _reply(id, {'error': error});
  }

  Future<bool> _reply(int id, Map<String, Object?> fields) {
    if (!_ready) return Future.value(false);
    return channel.sendWorkspaceControl(
      Uint8List.fromList(
        utf8.encode(jsonEncode({'id': id, 'op': 'reply', ...fields})),
      ),
    );
  }

  void _removeJob(int id, _WorkspaceJob job) {
    if (identical(_jobs[id], job)) _jobs.remove(id);
  }

  AuxWorkspaceFile? _open(int id, int size) {
    final job = _jobs[id];
    if (!_canTransfer ||
        job == null ||
        !job.upload ||
        !job.waiting ||
        job.cancelled ||
        job.size - job.start != size ||
        job.destination == null ||
        DateTime.now().difference(job.created).inSeconds > 25) {
      return null;
    }
    job.waiting = false;
    try {
      job.verify!();
      return WorkspaceFileSink(
        job.destination!,
        job.verify!,
        () => _canTransfer && !job.cancelled,
        (_) => _removeJob(id, job),
        ticket: job.ticket,
        size: job.size,
        start: job.start,
      );
    } on Exception {
      _removeJob(id, job);
      return null;
    }
  }

  String _rootForPath(String path) {
    if (path.isEmpty && roots.isNotEmpty) return roots.first;
    String? selected;
    for (final root in roots) {
      if ((path == root || path.startsWith(root == '/' ? root : '$root/')) &&
          (selected == null || root.length > selected.length)) {
        selected = root;
      }
    }
    if (selected == null) throw const _WorkspaceError('target');
    return selected;
  }

  static String _resolve(
    String root,
    String absolute, {
    bool file = false,
    bool createDirectories = false,
  }) {
    if (Directory(root).resolveSymbolicLinksSync() != root ||
        (Platform.isLinux && linuxVirtualWorkspacePath(absolute))) {
      throw const _WorkspaceError('target');
    }
    if ((absolute.isEmpty || absolute == root) && !file) return root;
    final prefix = root == '/' ? root : '$root/';
    if (!absolute.startsWith(prefix)) throw const _WorkspaceError('target');
    final relative = absolute.substring(prefix.length);
    final parts = relative.split('/');
    if (utf8.encode(relative).length > 2048 ||
        parts.any((part) => !_portableName(part))) {
      throw const _WorkspaceError('target');
    }
    _ensureDirectory(root);
    var path = root;
    for (var index = 0; index < parts.length; index++) {
      path = path == '/' ? '/${parts[index]}' : '$path/${parts[index]}';
      if (file && index == parts.length - 1) {
        if (FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.link) {
          throw const _WorkspaceError('target');
        }
      } else {
        _ensureDirectory(path, create: createDirectories);
      }
    }
    return path;
  }

  static void _ensureDirectory(String path, {bool create = false}) {
    if (create &&
        FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.notFound) {
      Directory(path).createSync(recursive: true);
    }
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const _WorkspaceError('target');
    }
  }

  Future<Map<String, Object?>> _list(
    String root,
    String path,
    int offset,
  ) async {
    if (_listing) throw const _WorkspaceError('busy');
    if (offset >= workspaceEntryLimit) throw const _WorkspaceError('limit');
    _listing = true;
    try {
      final directory = Directory(path);
      var snapshot = _snapshot;
      if (offset == 0) {
        _snapshot = null;
        snapshot = await _scan(path, directory.statSync().modified);
      }
      if (snapshot == null ||
          snapshot.path != path ||
          snapshot.modified != directory.statSync().modified ||
          snapshot.age.elapsed > const Duration(minutes: 5) ||
          offset > snapshot.entries.length) {
        throw const _WorkspaceError('directoryChanged');
      }
      final page = <Map<String, Object>>[];
      final special = <String>{};
      for (final entry in snapshot.entries.skip(offset)) {
        if (!_canTransfer) throw const _WorkspaceError('denied');
        final child = path == '/' ? '/${entry.name}' : '$path/${entry.name}';
        // Directory.list reports Unix sockets and FIFOs as File. Look ahead
        // past them so the next offset always points to a displayable row.
        final actual = await FileSystemEntity.type(child, followLinks: false);
        if (!entry.directory &&
            (actual == FileSystemEntityType.unixDomainSock ||
                actual == FileSystemEntityType.pipe)) {
          special.add(entry.name);
          continue;
        }
        if (page.length == _pageSize) break;
        final type = entry.directory
            ? FileSystemEntityType.directory
            : FileSystemEntityType.file;
        if (actual != type) {
          throw const _WorkspaceError('directoryChanged');
        }
        final stat = await FileStat.stat(child);
        if (stat.type != type) {
          throw const _WorkspaceError('directoryChanged');
        }
        page.add({
          'name': entry.name,
          'directory': entry.directory,
          'modified': stat.modified.millisecondsSinceEpoch,
          'size': entry.directory ? 0 : stat.size,
        });
      }
      if (!_canTransfer) throw const _WorkspaceError('denied');
      _resolve(root, path);
      if (directory.statSync().modified != snapshot.modified) {
        throw const _WorkspaceError('directoryChanged');
      }
      if (special.isNotEmpty) {
        snapshot.entries.removeWhere((entry) => special.contains(entry.name));
      }
      _snapshot = snapshot..age.reset();
      final end = offset + page.length;
      final hasMore = end < snapshot.entries.length ||
          (snapshot.limited && end == workspaceEntryLimit);
      final atRoot =
          path == root &&
          (!Platform.isLinux || root != roots.first || !roots.contains('/'));
      return {
        'path': path,
        'parent': atRoot || path == '/' ? null : directory.parent.path,
        'entries': page,
        'next': hasMore ? end : null,
        'limited': snapshot.limited,
        'canUpload': _canTransfer,
        'canDownload': _canTransfer,
      };
    } finally {
      _listing = false;
    }
  }

  Future<_DirectorySnapshot> _scan(String path, DateTime modified) async {
    final snapshot = _DirectorySnapshot(path, modified);
    final entries = snapshot.entries;
    await for (final item in Directory(path).list(followLinks: false)) {
      if (!_canTransfer) throw const _WorkspaceError('denied');
      if ((item is! Directory && item is! File) ||
          (Platform.isLinux && linuxVirtualWorkspacePath(item.path))) {
        continue;
      }
      final name = item.path.split('/').last;
      if (!_portableName(name)) continue;
      if (entries.length == workspaceEntryLimit) {
        snapshot.limited = true;
        break;
      }
      entries.add((name: name, directory: item is Directory));
    }
    entries.sort((a, b) {
      if (a.directory != b.directory) return a.directory ? -1 : 1;
      return a.name.compareTo(b.name);
    });
    return snapshot;
  }

  static bool _portableName(String name) =>
      name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.endsWith('.') &&
      !name.endsWith(' ') &&
      !name.toLowerCase().startsWith('.osmium-incoming-') &&
      utf8.encode(name).length <= 255 &&
      !RegExp(r'[<>:"/\\|?*\x00-\x1f]').hasMatch(name) &&
      !RegExp(
        r'^(CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[1-9¹²³]|LPT[1-9¹²³])$',
        caseSensitive: false,
      ).hasMatch(name.split('.').first.trimRight());

  String _availableName(String path) {
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.notFound &&
        !_jobs.values.any((job) => job.destination == path)) {
      return path;
    }
    final slash = path.lastIndexOf('/');
    final parts = path.substring(slash + 1).split('.');
    final ext = parts.length > 1 ? '.${parts.removeLast()}' : '';
    final stem = String.fromCharCodes(parts.join('.').runes.take(32));
    return '${path.substring(0, slash + 1)}$stem (${workspaceFileSuffix()})'
        '${String.fromCharCodes(ext.runes.take(24))}';
  }

  void dispose() {
    _closed = true;
    _snapshot = null;
    channel.workspaceControlReceived = null;
    channel.openWorkspaceFile = null;
    for (final job in _jobs.values) {
      job.cancelled = true;
    }
    _jobs.clear();
  }
}

class _DirectorySnapshot {
  _DirectorySnapshot(this.path, this.modified);

  final String path;
  final DateTime modified;
  final age = Stopwatch()..start();
  final entries = <({String name, bool directory})>[];
  bool limited = false;
}

class _WorkspaceJob {
  _WorkspaceJob(this.size, this.upload);

  final int size;
  final bool upload;
  final created = DateTime.now();
  String? destination;
  String? ticket;
  int start = 0;
  void Function()? verify;
  bool waiting = true;
  bool cancelled = false;
}

class _WorkspaceError implements Exception {
  const _WorkspaceError(this.code);
  final String code;
}
