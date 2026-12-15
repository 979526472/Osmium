import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart'
    show Scrollbar, ScrollbarTheme, ScrollbarThemeData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_ui/macos_ui.dart';

import '../../core/strings.dart';
import '../../core/models/osmium_settings.dart';
import '../../services/session/remote_session_controller.dart';
import '../../services/session/standalone_workspace_client.dart';
import '../../services/session/workspace_partial.dart';
import '../../services/session/workspace_mounts.dart'
    show linuxWorkspaceVolumes;
import '../../state/app_controller.dart';
import 'file_transfer_windows.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';

class StandaloneFilePage extends ConsumerStatefulWidget {
  const StandaloneFilePage({
    super.key,
    required this.request,
    required this.window,
    required this.settings,
  });

  final SessionConnectRequest request;
  final FileTransferWindowClient window;
  final OsmiumSettings settings;

  @override
  ConsumerState<StandaloneFilePage> createState() => _StandaloneFilePageState();
}

class _StandaloneFilePageState extends ConsumerState<StandaloneFilePage> {
  late final RemoteSessionController _connection;
  StreamSubscription<void>? _closeRequest;
  StandaloneWorkspaceClient? _workspace;
  Future<void>? _workspaceCleanup;
  final _localPath = TextEditingController();
  final _remotePath = TextEditingController();
  Directory? _local;
  List<WorkspaceVolume> _localVolumes = const [];
  List<WorkspaceVolume> _remoteVolumes = const [];
  List<WorkspaceEntry> _localEntries = const [];
  bool _localLimited = false;
  WorkspaceEntry? _localSelected;
  RemoteWorkspaceDirectory? _remote;
  WorkspaceEntry? _remoteSelected;
  String? _message;
  bool _busy = false;
  bool _closing = false;
  Completer<StandaloneWorkspaceClient?>? _nextWorkspace;

  @override
  void initState() {
    super.initState();
    _connection = RemoteSessionController(
      engine: ref.read(osmiumEngineProvider),
      platformBridge: ref.read(platformBridgeProvider),
      signaling: widget.window.signaling,
      initialSettings: widget.settings,
      refreshAuthToken: () => widget.window.call<String>('token'),
      recoveryToken: () => widget.window.call<String>('token'),
    )..addListener(_onConnectionChanged);
    _closeRequest = widget.window.closeRequests.stream.listen((_) {
      unawaited(_close());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.window.ready();
      unawaited(_run(_start));
    });
  }

  @override
  void dispose() {
    unawaited(_closeRequest?.cancel());
    _releaseWorkspace();
    _completeWorkspace(null);
    _connection.removeListener(_onConnectionChanged);
    _connection.dispose();
    _localPath.dispose();
    _remotePath.dispose();
    super.dispose();
  }

  void _releaseWorkspace() {
    final workspace = _workspace;
    if (workspace == null) return;
    _workspace = null;
    _workspaceCleanup = workspace.dispose();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _completeWorkspace(null);
    _releaseWorkspace();
    try {
      await _connection
          .disconnect(resetState: false)
          .timeout(const Duration(seconds: 4));
    } on TimeoutException {
      // The owning broker also ends any session still attached to this window.
    } finally {
      await _workspaceCleanup;
      widget.window.close();
    }
  }

  void _completeWorkspace(StandaloneWorkspaceClient? workspace) {
    final ready = _nextWorkspace;
    _nextWorkspace = null;
    ready?.complete(workspace);
  }

  Future<StandaloneWorkspaceClient?> _readyWorkspace() async {
    if (!mounted || _closing || !_connection.reconnecting) return _workspace;
    return (_nextWorkspace ??= Completer<StandaloneWorkspaceClient?>()).future;
  }

  Future<void> _transfer(Future<void> Function(StandaloneWorkspaceClient, String) send) async {
    final ticket = WorkspacePartial.ticket();
    while (mounted && !_closing) {
      await _workspaceCleanup;
      final workspace = await _readyWorkspace();
      if (workspace == null || _closing || !mounted) return;
      try {
        await send(workspace, ticket);
        return;
      } on FileSystemException {
        if (!_connection.reconnecting && identical(workspace, _workspace)) rethrow;
      }
    }
  }

  void _onConnectionChanged() {
    if (!mounted || _closing) return;
    if (_connection.reconnecting) {
      _releaseWorkspace();
      _message = null;
    }
    final channel = _connection.standaloneWorkspace;
    if (_connection.phase == SessionPhase.streaming && channel != null && _workspace == null) {
      _workspace = StandaloneWorkspaceClient(channel);
      _completeWorkspace(_workspace);
    }
    if (_connection.phase == SessionPhase.ended ||
        _connection.phase == SessionPhase.failed) {
      _releaseWorkspace();
      _completeWorkspace(null);
      _remotePath.clear();
      _remote = null;
      _remoteVolumes = const [];
      _remoteSelected = null;
    }
    setState(() {});
  }

  Future<void> _start() async {
    _releaseWorkspace();
    await _workspaceCleanup;
    if (!mounted || _closing) return;
    setState(() {
      _remote = null;
      _remoteVolumes = const [];
      _remoteSelected = null;
    });
    if (_local == null) {
      final volumes = Platform.isLinux
          ? await linuxWorkspaceVolumes()
          : workspaceVolumes(
              await ref.read(platformBridgeProvider).mountedFileVolumes(),
            );
      if (!mounted || _closing) return;
      _localVolumes = volumes.isEmpty
          ? const [(label: '/', path: '/')]
          : volumes;
      final home = Platform.environment['HOME'];
      try {
        await _loadLocal(home ?? '/');
      } on FileSystemException {
        try {
          await _loadLocal('/');
        } on FileSystemException {
          // A typed path or chosen volume can still initialize the local pane.
        }
      }
    }
    if (!mounted || _closing) return;
    final token = await widget.window.call<String>('token');
    if (!mounted || _closing) return;
    await _connection.connect(widget.request, ltoken: token ?? '');
    if (!mounted || _closing) return;
    final workspace = await _readyWorkspace();
    if (workspace == null || !mounted || _closing) return;
    final volumes = await workspace.roots();
    if (!mounted || !identical(_workspace, workspace)) return;
    setState(() => _remoteVolumes = volumes);
    await _loadRemote('');
  }

  Future<void> _run(
    Future<void> Function() action, {
    TextEditingController? submittedPath,
  }) async {
    if (_busy || _closing) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on FileSystemException catch (error) {
      if (mounted && !_closing) setState(() => _message = error.message);
    } on TimeoutException {
      if (mounted && !_closing) setState(() => _message = appStrings.fileOperationTimedOut);
    } finally {
      if (mounted && !_closing) {
        // A failed or same-directory submission only resets its own field.
        if (submittedPath == _localPath) {
          _localPath.text = _local?.path ?? '';
        } else if (submittedPath == _remotePath) {
          _remotePath.text = _remote?.path ?? '';
        }
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _loadLocal(String path) async {
    if (!path.startsWith('/')) {
      throw FileSystemException(appStrings.enterAnAbsoluteLocalFolderPath);
    }
    final directory = Directory(await Directory(path).resolveSymbolicLinks());
    final entries = <WorkspaceEntry>[];
    var limited = false;
    await for (final item in directory.list(followLinks: false)) {
      if (item is! File && item is! Directory) continue;
      final name = item.uri.pathSegments.lastWhere(
        (segment) => segment.isNotEmpty,
      );
      if (workspaceEntryName(name)) {
        if (entries.length == workspaceEntryLimit) {
          limited = true;
          break;
        }
        entries.add((name: name, directory: item is Directory, size: 0));
      }
    }
    entries.sort(
      (a, b) => a.directory == b.directory
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : a.directory
          ? -1
          : 1,
    );
    if (!mounted || _closing) return;
    setState(() {
      _local = directory;
      _localPath.text = directory.path;
      _localEntries = entries;
      _localLimited = limited;
      _localSelected = null;
    });
  }

  Future<void> _loadRemote(
    String path, {
    RemoteWorkspaceDirectory? previous,
  }) async {
    final client = _workspace;
    if (client == null) return;
    final normalized = RegExp(r'^[a-zA-Z]:').hasMatch(path)
        ? path.replaceAll(r'\', '/')
        : path;
    final listing = await client.list(normalized, previous: previous);
    if (!mounted || !identical(client, _workspace)) return;
    setState(() {
      if (_remote?.path != listing.path) _remotePath.text = listing.path;
      _remote = listing;
      if (previous == null) _remoteSelected = null;
    });
  }

  bool get _pathsConfirmed =>
      _localPath.text == _local?.path && _remotePath.text == _remote?.path;

  Future<void> _upload() async {
    if (!_pathsConfirmed) return;
    final local = _local;
    final remote = _remote;
    final selected = _localSelected;
    final workspace = _workspace;
    if (workspace == null ||
        local == null ||
        remote == null ||
        selected == null ||
        selected.directory) {
      return;
    }
    await _transfer((active, ticket) => active.upload(
      File(workspaceChildPath(local.path, selected.name)),
      workspaceChildPath(remote.path, selected.name),
      ticket: ticket,
      expectedSize: selected.size,
    ));
    if (!mounted || _workspace == null || _closing) return;
    setState(() => _message = appStrings.uploadComplete);
    await _loadRemote(remote.path);
  }

  Future<void> _download() async {
    if (!_pathsConfirmed) return;
    final local = _local;
    final remote = _remote;
    final selected = _remoteSelected;
    final workspace = _workspace;
    if (workspace == null ||
        remote == null ||
        local == null ||
        selected == null ||
        selected.directory) {
      return;
    }
    final target = File(workspaceChildPath(local.path, selected.name));
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw FileSystemException(appStrings.fileAlreadyExistsChooseAnotherLocalFolder);
    }
    await _transfer((active, ticket) => active.download(
      workspaceChildPath(remote.path, selected.name),
      selected.size,
      target,
      ticket: ticket,
    ));
    if (!mounted || _workspace == null || _closing) return;
    setState(() => _message = appStrings.downloadComplete);
    await _loadLocal(local.path);
  }

  void _openEntry(WorkspaceEntry entry, {required bool remote}) {
    if (!entry.directory) return;
    final base = remote ? _remote?.path : _local?.path;
    if (base == null) return;
    final child = workspaceChildPath(base, entry.name);
    unawaited(_run(() => remote ? _loadRemote(child) : _loadLocal(child)));
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    final connected = _workspace != null;
    final available = !_busy && !_closing;
    final canRetry =
        _connection.phase == SessionPhase.failed ||
        _connection.phase == SessionPhase.ended ||
        _connection.phase == SessionPhase.idle;
    final remote = _remote;
    final local = _local;
    final canGoUpLocally =
        local != null &&
        local.path != local.parent.path &&
        !_localVolumes.any((volume) => volume.path == local.path);
    return FileTransferLayout(
      busy: _busy,
      status: _message ?? _connection.statusText,
      retry: available && !connected && canRetry ? () => _run(_start) : null,
      local: FilePane(
        title: context.l10n.local,
        path: local?.path,
        controller: _localPath,
        onEdit: (_) => setState(() {}),
        entries: _localEntries,
        limited: _localLimited,
        volumes: _localVolumes,
        selected: _localSelected,
        onSelect: available
            ? (entry) => setState(() => _localSelected = entry)
            : null,
        onOpen: available ? (entry) => _openEntry(entry, remote: false) : null,
        onPath: available
            ? (path) => _run(() => _loadLocal(path), submittedPath: _localPath)
            : null,
        onUp: available && canGoUpLocally
            ? () => _run(() => _loadLocal(local.parent.path))
            : null,
        transferLabel: context.l10n.upload,
        transfer:
            available &&
                _pathsConfirmed &&
                remote?.canUpload == true &&
                _localSelected?.directory == false
            ? () => _run(_upload)
            : null,
      ),
      remote: FilePane(
        title: widget.request.targetDeviceName,
        path: remote?.path,
        controller: _remotePath,
        onEdit: (_) => setState(() {}),
        entries: remote?.entries ?? const [],
        limited: remote?.limited ?? false,
        hasMore: remote?.next != null,
        onMore: available && connected && remote?.next != null
            ? () => _run(() => _loadRemote(remote!.path, previous: remote))
            : null,
        volumes: _remoteVolumes,
        selected: _remoteSelected,
        onSelect: available && connected
            ? (entry) => setState(() => _remoteSelected = entry)
            : null,
        onOpen: available && connected
            ? (entry) => _openEntry(entry, remote: true)
            : null,
        onPath: available && connected
            ? (path) =>
                  _run(() => _loadRemote(path), submittedPath: _remotePath)
            : null,
        onUp: available && remote?.parent != null
            ? () => _run(() => _loadRemote(remote!.parent!))
            : null,
        transferLabel: context.l10n.download,
        transfer:
            available &&
                _pathsConfirmed &&
                remote?.canDownload == true &&
                local != null &&
                _remoteSelected?.directory == false
            ? () => _run(_download)
            : null,
      ),
    );
  }
}

class FileTransferLayout extends StatelessWidget {
  const FileTransferLayout({
    super.key,
    required this.local,
    required this.remote,
    required this.status,
    this.busy = false,
    this.retry,
  });
  final Widget local, remote;
  final String status;
  final bool busy;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.fileTransfer,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    status,
                    maxLines: 2,
                    style: TextStyle(
                      color: OsmiumMacTheme.secondaryText(context),
                    ),
                  ),
                ],
              ),
            ),
            if (busy) const ProgressCircle(radius: 8),
            if (retry != null)
              OsmiumButton(onPressed: retry, child: Text(context.l10n.actionRetry)),
          ],
        ),
        Expanded(
          child: Row(
            spacing: 12,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: local),
              Expanded(child: remote),
            ],
          ),
        ),
      ],
    ),
  );
}

class FilePane extends StatefulWidget {
  const FilePane({
    super.key,
    required this.title,
    required this.path,
    required this.controller,
    required this.onEdit,
    required this.entries,
    required this.limited,
    this.hasMore = false,
    this.onMore,
    required this.volumes,
    required this.selected,
    required this.onSelect,
    required this.onOpen,
    required this.onPath,
    required this.onUp,
    required this.transferLabel,
    required this.transfer,
  });

  final String title;
  final String? path;
  final TextEditingController controller;
  final ValueChanged<String> onEdit;
  final List<WorkspaceEntry> entries;
  final bool limited;
  final bool hasMore;
  final VoidCallback? onMore;
  final List<WorkspaceVolume> volumes;
  final WorkspaceEntry? selected;
  final ValueChanged<WorkspaceEntry>? onSelect;
  final ValueChanged<WorkspaceEntry>? onOpen;
  final ValueChanged<String>? onPath;
  final VoidCallback? onUp;
  final String transferLabel;
  final VoidCallback? transfer;

  @override
  State<FilePane> createState() => _FilePaneState();
}

class _FilePaneState extends State<FilePane> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(covariant FilePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.path != oldWidget.path && _scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return OsmiumCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            spacing: 6,
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              OsmiumButton(
                secondary: true,
                onPressed: selected?.directory == true && widget.onOpen != null
                    ? () => widget.onOpen!(selected!)
                    : null,
                child: Text(context.l10n.openLabel),
              ),
              OsmiumButton(
                onPressed: widget.transfer,
                child: Text(widget.transferLabel),
              ),
            ],
          ),
          if (widget.volumes.isNotEmpty)
            SizedBox(
              height: 32,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 6,
                  children: [
                    for (final volume in widget.volumes)
                      OsmiumButton(
                        secondary: volume.path != widget.path,
                        onPressed: widget.onPath == null
                            ? null
                            : () => widget.onPath!(volume.path),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 5,
                          children: [
                            const Icon(CupertinoIcons.tray, size: 14),
                            Text(volume.label),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Row(
            spacing: 6,
            children: [
              MacosTooltip(
                message: context.l10n.parentFolder,
                child: MacosIconButton(
                  icon: const Icon(CupertinoIcons.arrow_up, size: 16),
                  onPressed: widget.onUp,
                ),
              ),
              Expanded(
                child: OsmiumField(
                  controller: widget.controller,
                  onChanged: widget.onEdit,
                  placeholder: context.l10n.folderPath,
                  enabled: widget.onPath != null,
                  onSubmitted: widget.onPath,
                ),
              ),
              MacosTooltip(
                message: context.l10n.refreshFolder,
                child: MacosIconButton(
                  icon: const Icon(CupertinoIcons.refresh, size: 16),
                  onPressed: widget.path == null || widget.onPath == null
                      ? null
                      : () => widget.onPath!(widget.path!),
                ),
              ),
            ],
          ),
          Expanded(
            child: ScrollbarTheme(
              data: const ScrollbarThemeData(interactive: true),
              child: Scrollbar(
                controller: _scroll,
                thumbVisibility: true,
                child: ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.only(right: 12),
                  itemCount: widget.entries.length,
                  itemBuilder: (context, index) {
                    final entry = widget.entries[index];
                    return _FileRow(
                      key: ValueKey(entry.name),
                      entry: entry,
                      selected: widget.selected == entry,
                      select: widget.onSelect == null
                          ? null
                          : () => widget.onSelect!(entry),
                      open: !entry.directory || widget.onOpen == null
                          ? null
                          : () => widget.onOpen!(entry),
                    );
                  },
                ),
              ),
            ),
          ),
          if (widget.limited)
            Text(context.l10n.largeFolderLimit(workspaceEntryLimit)),
          if (widget.hasMore)
            OsmiumButton(
              secondary: true,
              onPressed: widget.onMore,
              child: Text(context.l10n.loadMoreCount(widget.entries.length)),
            ),
        ],
      ),
    );
  }
}

class _FileRow extends StatefulWidget {
  const _FileRow({
    super.key,
    required this.entry,
    required this.selected,
    required this.select,
    required this.open,
  });

  final WorkspaceEntry entry;
  final bool selected;
  final VoidCallback? select;
  final VoidCallback? open;

  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final brand = OsmiumMacTheme.brand(context);
    return MouseRegion(
      cursor: widget.select == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Semantics(
        selected: widget.selected,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.select,
          onDoubleTap: widget.open,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(5),
              color: brand.withValues(
                alpha: widget.selected ? 0.22 : (_hovered ? 0.09 : 0),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: Row(
                spacing: 8,
                children: [
                  Icon(
                    widget.entry.directory
                        ? CupertinoIcons.folder
                        : CupertinoIcons.doc,
                    size: 16,
                  ),
                  Expanded(
                    child: Text(
                      widget.entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
