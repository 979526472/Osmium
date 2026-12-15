import 'dart:math' show min;

import 'package:flutter/cupertino.dart' hide ClipboardStatus;
import 'package:macos_ui/macos_ui.dart';

import '../../core/strings.dart';
import '../../services/session/session_clipboard.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';

class ClipboardSessionStatus extends StatefulWidget {
  const ClipboardSessionStatus({
    super.key,
    required this.clipboard,
    required this.paused,
    required this.chooseFileDestination,
    this.syncEnabled = true,
  });

  final SessionClipboard clipboard;
  final bool paused;
  final Future<String?> Function() chooseFileDestination;
  final bool syncEnabled;

  @override
  State<ClipboardSessionStatus> createState() => _ClipboardSessionStatusState();
}

class _ClipboardSessionStatusState extends State<ClipboardSessionStatus> {
  static final _nameControls = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]',
  );
  final _portal = OverlayPortalController();
  final _anchor = LayerLink();
  final _folders = <String>{};
  ClipboardStatus? _lastContent;
  ClipboardStatus? _lastFile;
  Object? _shownFiles;
  bool _lastUpdateWasFile = false;
  bool _details = false;
  bool _choosing = false;

  @override
  void didUpdateWidget(covariant ClipboardSessionStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.syncEnabled != oldWidget.syncEnabled && !widget.syncEnabled) {
      _lastContent = null;
      _lastFile = null;
      _shownFiles = null;
      _lastUpdateWasFile = false;
      _folders.clear();
      return;
    }
    final clipboard = widget.clipboard;
    if (!identical(_shownFiles, clipboard.fileProgress)) {
      _shownFiles = clipboard.fileProgress;
      _folders.clear();
    }
    if (clipboard.fileStatus != _lastFile) {
      _lastFile = clipboard.fileStatus;
      if (_lastFile != null) _lastUpdateWasFile = true;
    }
    if (clipboard.contentStatus != _lastContent) {
      _lastContent = clipboard.contentStatus;
      if (_lastContent != null) _lastUpdateWasFile = false;
    }
  }

  void _toggleDetails() {
    setState(() {
      _details = !_details;
    });
    if (_details) {
      _portal.show();
    } else {
      _portal.hide();
    }
  }

  Future<void> _pasteFiles(Object offer) async {
    final clipboard = widget.clipboard;
    if (_choosing || clipboard.pendingFileOfferToken != offer) return;
    setState(() => _choosing = true);
    try {
      final path = await widget.chooseFileDestination();
      if (mounted && path != null && identical(clipboard, widget.clipboard)) {
        await clipboard.pasteFilesToDirectory(path, expectedOfferToken: offer);
      }
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final clipboard = widget.clipboard;
    final progress = clipboard.fileProgress;
    final phase = clipboard.fileStatus?.phase;
    final running = widget.syncEnabled && phase == 'transferring' && progress != null;
    final label = _toolbarLabel(
      running: running,
      progressBytes: progress?.bytes ?? 0,
      progressTotal: progress?.total ?? 0,
    );
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => Positioned.fill(
        child: Align(
          alignment: Alignment.topRight,
          child: CompositedTransformFollower(
            link: _anchor,
            targetAnchor: Alignment.bottomRight,
            followerAnchor: Alignment.topRight,
            offset: const Offset(0, 4),
            showWhenUnlinked: false,
            child: _details
                ? TapRegion(
                    groupId: _anchor,
                    onTapOutside: (_) => _toggleDetails(),
                    child: _panel(_detailsContent()),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _anchor,
        child: TapRegion(
          groupId: _anchor,
          child: Semantics(
            label: label,
            child: OsmiumToolbarButton(
              label: label,
              onPressed: _toggleDetails,
              leading: running
                  ? SizedBox.square(
                      dimension: 14,
                      child: ProgressCircle(
                        radius: 7,
                        value: progress.total == 0
                            ? null
                            : min(100.0, progress.bytes * 100 / progress.total),
                      ),
                    )
                  : const Icon(CupertinoIcons.doc_on_clipboard),
            ),
          ),
        ),
      ),
    );
  }

  String _toolbarLabel({
    required bool running,
    required int progressBytes,
    required int progressTotal,
  }) {
    if (!widget.syncEnabled) return appStrings.clipboardSyncDisabled;
    if (widget.paused) return appStrings.clipboardSyncPaused;
    if (widget.clipboard.hostClipboardDenied) {
      return appStrings.clipboardSyncDenied;
    }
    if (running && progressTotal > 0) {
      return _sizePair(progressBytes, progressTotal);
    }
    final fileLabel = _fileLabel();
    if (_lastUpdateWasFile && fileLabel != null) return fileLabel;
    if (widget.clipboard.contentStatus != null) return _contentLabel();
    return fileLabel ?? _contentLabel();
  }

  Widget _panel(Widget child) => DecoratedBox(
    decoration: BoxDecoration(
      color: MacosTheme.of(context).canvasColor,
      border: Border.all(color: OsmiumMacTheme.divider(context)),
      borderRadius: BorderRadius.circular(8),
      boxShadow: const [
        BoxShadow(
          color: Color(0x24000000),
          blurRadius: 12,
          offset: Offset(0, 4),
        ),
      ],
    ),
    child: Padding(padding: const EdgeInsets.all(12), child: child),
  );

  Widget _detailsContent() {
    final clipboard = widget.clipboard;
    if (widget.paused || clipboard.hostClipboardDenied) return Text(_contentLabel());
    final offer = clipboard.pendingFileOfferToken;
    final progress = clipboard.fileProgress;
    final status = clipboard.fileStatus;
    final entries =
        progress?.manifest.entries.entries.indexed.where((item) {
          final path = item.$2.key;
          for (
            var slash = path.indexOf('/');
            slash >= 0;
            slash = path.indexOf('/', slash + 1)
          ) {
            if (!_folders.contains(path.substring(0, slash))) return false;
          }
          return true;
        }).toList() ??
        [];
    final running = status?.phase == 'transferring';
    return SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(context.l10n.clipboardSync, style: TextStyle(fontWeight: FontWeight.w600)),
          Text(_fileLabel() ?? _contentLabel()),
          if (entries.isNotEmpty)
            SizedBox(
              height: min(entries.length * 27.0, 216.0),
              child: ListView.builder(
                itemCount: entries.length,
                itemBuilder: (context, i) {
                  final (index, entry) = entries[i];
                  final (size, folder) = entry.value;
                  final parts = entry.key.split('/');
                  final bytes = progress!.bytesFor(index);
                  return SizedBox(
                    height: 27,
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: min(parts.length - 1, 5) * 12.0,
                      ),
                      child: Row(
                        spacing: 6,
                        children: [
                          if (folder)
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => setState(() {
                                if (!_folders.add(entry.key)) {
                                  _folders.remove(entry.key);
                                }
                              }),
                              child: Icon(
                                _folders.contains(entry.key)
                                    ? CupertinoIcons.chevron_down
                                    : CupertinoIcons.chevron_right,
                                size: 13,
                              ),
                            )
                          else
                            const Icon(CupertinoIcons.doc, size: 13),
                          Expanded(
                            child: Text(
                              parts.last.replaceAll(_nameControls, ' '),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (!folder && running) Text(_sizePair(bytes, size)),
                          if (!folder &&
                              !running &&
                              bytes == size &&
                              status?.phase == 'synced')
                            const Icon(CupertinoIcons.check_mark, size: 13),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          if (_fileLabel() != null && clipboard.contentStatus != null)
            Text(
              _contentLabel(),
              style: MacosTheme.of(context).typography.footnote,
            ),
          if (offer != null)
            OsmiumButton(
              secondary: true,
              controlSize: ControlSize.small,
              onPressed: _choosing ? null : () => _pasteFiles(offer),
              child: Text(context.l10n.chooseSaveLocation),
            ),
        ],
      ),
    );
  }

  String? _fileLabel() {
    final clipboard = widget.clipboard;
    final name = clipboard.pendingFileOfferName?.replaceAll(_nameControls, ' ');
    return switch (clipboard.fileStatus) {
      (phase: 'offered', incoming: true, file: _) =>
        name == null ? appStrings.fileReadyToPaste : appStrings.clipboardReadyToPaste(name),
      (phase: 'offered', incoming: false, file: _) => appStrings.waitingForTheOtherDeviceToPaste,
      (phase: 'transferring', incoming: _, file: _) => appStrings.transferringClipboardFiles,
      (phase: 'synced', incoming: _, file: _) => appStrings.fileTransferComplete,
      (phase: 'failed', incoming: _, file: _) => appStrings.fileTransferFailed,
      _ => null,
    };
  }

  String _contentLabel() {
    if (!widget.syncEnabled) return appStrings.clipboardSyncDisabled;
    if (widget.paused) return appStrings.clipboardSyncPaused;
    if (widget.clipboard.hostClipboardDenied) {
      return appStrings.clipboardSyncDenied;
    }
    return switch (widget.clipboard.contentStatus) {
      (phase: 'tooLarge', incoming: _, file: _) => appStrings.clipboardTooLargeToPaste,
      (phase: 'transferring', incoming: _, file: _) => appStrings.syncingClipboard,
      (phase: 'synced', incoming: true, file: _) => appStrings.clipboardSyncedFromHost,
      (phase: 'synced', incoming: false, file: _) => appStrings.clipboardSyncedToHost,
      (phase: 'failed', incoming: _, file: _) => appStrings.clipboardSyncFailed,
      (phase: 'paused', incoming: _, file: _) => appStrings.clipboardSyncPaused,
      (phase: 'cancelled', incoming: _, file: _) => appStrings.clipboardSyncCanceled,
      null => widget.clipboard.hostConfirmed
          ? appStrings.clipboardSyncEnabled
          : appStrings.clipboardSyncPending,
      _ => appStrings.clipboardTransferFailed,
    };
  }

  static String _sizePair(int bytes, int total) {
    const units = ['B', 'kB', 'MB', 'GB', 'TB', 'PB', 'EB'];
    var unit = 0;
    var divisor = 1;
    while (unit < units.length - 1 && total / divisor >= 1000) {
      divisor *= 1000;
      unit++;
    }
    final digits = unit == 0 ? 0 : 2;
    return '${(bytes / divisor).toStringAsFixed(digits)} / ${(total / divisor).toStringAsFixed(digits)} ${units[unit]}';
  }
}
