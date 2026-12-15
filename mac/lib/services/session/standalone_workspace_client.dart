import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/strings.dart';
import 'aux_channel.dart';
import 'workspace_file_sink.dart';
import 'workspace_partial.dart';
import 'workspace_mounts.dart';

export 'workspace_mounts.dart' show WorkspaceVolume, workspaceEntryLimit;

typedef WorkspaceEntry = ({String name, bool directory, int size});

class RemoteWorkspaceDirectory {
  RemoteWorkspaceDirectory._(this.path, this.parent);

  final String path;
  final String? parent;
  final _entries = <WorkspaceEntry>[];
  final _names = <String>{};
  late final entries = UnmodifiableListView(_entries);
  int? _next;
  bool _limited = false;
  bool _canUpload = false;
  bool _canDownload = false;

  int? get next => _next;
  bool get limited => _limited;
  bool get canUpload => _canUpload;
  bool get canDownload => _canDownload;
}

bool workspaceEntryName(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    utf8.encode(name).length <= 255 &&
    !RegExp(r'[/\\\x00-\x1f]').hasMatch(name);

String workspaceChildPath(String directory, String name) =>
    directory.endsWith('/') ? '$directory$name' : '$directory/$name';

bool _absoluteWorkspacePath(String path) =>
    path.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(path);

List<WorkspaceVolume> workspaceVolumes(Object? value) => [
  if (value is List)
    for (final entry in value)
      if (entry case {'label': final String label, 'path': final String path}
          when label.isNotEmpty && _absoluteWorkspacePath(path))
        (label: label, path: path),
];

class StandaloneWorkspaceClient {
  StandaloneWorkspaceClient(this._aux) {
    _aux.workspaceControlReceived = _receive;
    _aux.openWorkspaceFile = _openDownload;
  }

  final AuxTransferChannel _aux;
  final _replies = <int, Completer<Map<String, dynamic>>>{};
  final _downloads = <int, _Download>{};
  var _serial = 0;
  bool _closed = false;

  int _next() => ++_serial;

  void _receive(Uint8List data) {
    try {
      final reply = jsonDecode(utf8.decode(data));
      if (reply is! Map<String, dynamic> || reply['op'] != 'reply') return;
      final id = reply['id'];
      if (id is! int) return;
      final done = _replies.remove(id);
      if (done != null && !done.isCompleted) done.complete(reply);
    } on FormatException {
      // Ignore malformed replies.
    }
  }

  Future<Map<String, dynamic>> _request(
    int id,
    String operation,
    Map<String, Object> fields,
  ) async {
    if (_closed) throw FileSystemException(appStrings.fileChannelDisconnected);
    final reply = _replies[id] = Completer<Map<String, dynamic>>();
    final payload = Uint8List.fromList(
      utf8.encode(jsonEncode({'id': id, 'op': operation, ...fields})),
    );
    try {
      unawaited(
        _aux.sendWorkspaceControl(payload).then((sent) {
          if (!sent && !reply.isCompleted) {
            reply.complete({'error': 'disconnected'});
          }
        }),
      );
      final data = await reply.future.timeout(const Duration(seconds: 20));
      if (data['error'] case final String code) {
        throw FileSystemException(switch (code) {
          'denied' => appStrings.theTargetDeviceDidNotAuthorizeThisAction,
          'volume' => appStrings.unsafeDestinationVolume,
          'directoryChanged' => appStrings.directoryListingExpired,
          'limit' => appStrings.remoteFileLimitReached,
          'source' || 'changed' => appStrings.sourceFileChangedRefreshAndTryAgain,
          'busy' => appStrings.theDeviceIsBusyWithAnotherFile,
          'disconnected' => appStrings.fileChannelDisconnected,
          _ => appStrings.thisDeviceCannotHandleTheFilePath,
        });
      }
      return data;
    } finally {
      _replies.remove(id);
    }
  }

  Future<List<WorkspaceVolume>> roots() async =>
      workspaceVolumes((await _request(_next(), 'roots', {}))['volumes']);

  Future<RemoteWorkspaceDirectory> list(
    String path, {
    RemoteWorkspaceDirectory? previous,
  }) async {
    if (previous != null && previous.next == null) return previous;
    final offset = previous?.next ?? 0;
    final page = await _request(_next(), 'list', {
      'path': path,
      'offset': offset,
    });
    final directory = page['path'];
    final parent = page['parent'];
    final items = page['entries'];
    final next = page['next'];
    final changed = FileSystemException(appStrings.refreshRemoteFolderHint);
    if (directory is! String ||
        !_absoluteWorkspacePath(directory) ||
        (parent != null &&
            (parent is! String || !_absoluteWorkspacePath(parent))) ||
        (previous != null &&
            (previous.path != directory ||
                previous.parent != parent ||
                previous.next != offset)) ||
        items is! List ||
        (offset > 0 && items.isEmpty) ||
        (next != null &&
            (next is! int || items.isEmpty || next != offset + items.length))) {
      throw changed;
    }

    // Validate the entire page before changing any rows already on screen.
    final result = previous ?? RemoteWorkspaceDirectory._(directory, parent);
    final entries = <WorkspaceEntry>[];
    final names = <String>{};
    for (final item in items) {
      if (item
          case {
            'name': final String name,
            'directory': final bool folder,
            'size': final int size,
          }
          when workspaceEntryName(name) &&
              size >= 0 &&
              !result._names.contains(name) &&
              names.add(name)) {
        entries.add((name: name, directory: folder, size: size));
      } else {
        throw changed;
      }
    }
    final remaining = workspaceEntryLimit - offset;
    final clipped =
        entries.length > remaining ||
        (entries.length == remaining && next != null);
    result._entries.addAll(entries.take(remaining));
    result._names.addAll(names.take(remaining));
    result._next = clipped ? null : next as int?;
    result._limited = clipped || page['limited'] == true;
    result._canUpload = page['canUpload'] == true;
    result._canDownload = page['canDownload'] == true;
    return result;
  }

  Future<void> upload(File source, String path, {String? ticket, int? expectedSize}) async {
    if (await FileSystemEntity.type(source.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FileSystemException(appStrings.onlyRegularFilesCanBeUploaded);
    }
    RandomAccessFile? file = await source.open();
    try {
      final size = await file.length();
      final id = _next();
      if (expectedSize != null && size != expectedSize) throw FileSystemException(appStrings.sourceFileChanged);
      final reply = await _request(id, 'upload', {
        'path': path, 'size': size, 'ticket': ?ticket,
      });
      final start = await WorkspacePartial.verify(file, size, reply['start'], reply['prefix'], () => !_closed);
      final selected = file;
      // AUX owns the descriptor after this call.
      file = null;
      if (!await _aux.sendWorkspaceFile(selected, size - start, id, () => !_closed)) {
        throw FileSystemException(appStrings.uploadIncomplete);
      }
    } finally {
      await file?.close();
    }
  }

  Future<void> download(String path, int size, File target, {String? ticket}) async {
    final root = await target.parent.resolveSymbolicLinks();
    if (_closed) throw FileSystemException(appStrings.fileChannelDisconnected);
    if (!WorkspaceFileSink.canPublish(target.path)) {
      throw FileSystemException(appStrings.unsafeFileDestination);
    }
    final id = _next();
    final resume = await WorkspacePartial.inspect(ticket, target.path, size);
    if (_closed) throw FileSystemException(appStrings.fileChannelDisconnected);
    final job = _downloads[id] = _Download(size, target, root, ticket, resume.start);
    try {
      await _request(id, 'download', {
        'path': path, 'size': size, 'start': resume.start, 'prefix': resume.prefix,
      });
      // The AUX transfer has its own receive timeout after the remote grants it.
      // A grant that never opens is removed after the handshake deadline.
      if (!await job.opened.future.timeout(
            const Duration(seconds: 20),
            onTimeout: () => false,
          ) ||
          !await job.done.future) {
        throw FileSystemException(appStrings.downloadIncompleteOrFileAlreadyExists);
      }
    } finally {
      await job.abort();
      _downloads.remove(id);
    }
  }

  AuxWorkspaceFile? _openDownload(int id, int size) {
    final job = _downloads[id];
    if (_closed || job == null || job.opened.isCompleted ||
        (size != job.size && size != job.size - job.start)) {
      return null;
    }
    try {
      if (job.target.parent.resolveSymbolicLinksSync() != job.root ||
          FileSystemEntity.typeSync(job.target.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
        throw FileSystemException(appStrings.destinationExistsOrFolderChanged);
      }
      final sink = job.sink = WorkspaceFileSink(
        job.target.path,
        () {
          if (job.target.parent.resolveSymbolicLinksSync() != job.root) {
            throw FileSystemException(appStrings.destinationFolderChanged);
          }
        },
        () => !_closed && identical(_downloads[id], job),
        (committed) {
          if (!job.done.isCompleted) job.done.complete(committed);
        },
        ticket: job.ticket,
        size: job.size,
        start: job.size - size,
      );
      job.opened.complete(true);
      return sink;
    } on FileSystemException {
      job.opened.complete(false);
      return null;
    }
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _aux.workspaceControlReceived = null;
    _aux.openWorkspaceFile = null;
    for (final reply in _replies.values) {
      if (!reply.isCompleted) reply.complete({'error': 'disconnected'});
    }
    _replies.clear();
    await Future.wait(_downloads.values.map((job) => job.abort()));
    _downloads.clear();
  }
}

class _Download {
  _Download(this.size, this.target, this.root, this.ticket, this.start);
  final String? ticket;
  final int start;
  final int size;
  final File target;
  final String root;
  final opened = Completer<bool>();
  final done = Completer<bool>();
  WorkspaceFileSink? sink;

  Future<void> abort() async {
    if (!opened.isCompleted) opened.complete(false);
    final file = sink;
    if (file == null || done.isCompleted) return;
    await file.abort();
    // AUX may already be aborting or committing. Only finished runs after cleanup.
    await done.future;
  }
}
