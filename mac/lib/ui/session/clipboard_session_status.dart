import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/cupertino.dart' hide ClipboardStatus;
import 'package:macos_ui/macos_ui.dart';

import '../../services/session/session_clipboard.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';

class ClipboardSessionStatus extends StatefulWidget {
  const ClipboardSessionStatus({
    super.key,
    required this.clipboard,
    required this.paused,
    required this.chooseFileDestination,
  });

  final SessionClipboard clipboard;
  final bool paused;
  final Future<String?> Function() chooseFileDestination;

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
  Object? _shownFiles;
  Timer? _hintTimer;
  bool _details = false;
  bool _hint = false;
  bool _choosing = false;

  @override
  void didUpdateWidget(covariant ClipboardSessionStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    final clipboard = widget.clipboard;
    if (!identical(_shownFiles, clipboard.fileProgress)) {
      _shownFiles = clipboard.fileProgress;
      _folders.clear();
    }
    final content = clipboard.contentStatus;
    if (content == null || content == _lastContent) return;
    _lastContent = content;
    if (_details) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _details || _hint || clipboard.contentStatus != content) return;
      setState(() => _hint = true);
      _portal.show();
      _hintTimer = Timer(const Duration(seconds: 3), () {
        if (!mounted || _details) return;
        setState(() => _hint = false);
        _portal.hide();
      });
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    super.dispose();
  }

  void _toggleDetails() {
    _hintTimer?.cancel();
    setState(() {
      _hint = false;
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
    final running = phase == 'transferring' && progress != null;
    final label = running && progress.total > 0
        ? _sizePair(progress.bytes, progress.total)
        : switch (phase) {
            'synced' => '文件传输完成',
            'failed' => '文件传输失败',
            _ => '剪贴板同步状态',
          };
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
                : IgnorePointer(
                    child: _hint
                        ? _panel(Text(_contentLabel()))
                        : const SizedBox(),
                  ),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _anchor,
        child: TapRegion(
          groupId: _anchor,
          child: Semantics(
            label: '剪贴板同步状态',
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
          const Text('剪贴板同步状态', style: TextStyle(fontWeight: FontWeight.w600)),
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
                                if (!_folders.add(entry.key))
                                  _folders.remove(entry.key);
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
              child: const Text('选择保存位置'),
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
        name == null ? '文件已准备好粘贴' : '文件：$name 已准备好粘贴',
      (phase: 'offered', incoming: false, file: _) => '等待对方粘贴文件',
      (phase: 'transferring', incoming: _, file: _) => '正在传输剪贴板文件',
      (phase: 'synced', incoming: _, file: _) => '文件传输完成',
      (phase: 'failed', incoming: _, file: _) => '文件传输失败',
      _ => null,
    };
  }

  String _contentLabel() {
    if (widget.paused) return '剪贴板同步已暂停';
    if (widget.clipboard.hostClipboardDenied) return '被控端未允许同步剪贴板';
    return switch (widget.clipboard.contentStatus) {
      (phase: 'tooLarge', incoming: _, file: _) => '剪贴板过大，无法粘贴',
      (phase: 'transferring', incoming: _, file: _) => '正在同步剪贴板',
      (phase: 'synced', incoming: true, file: _) => '剪贴板已从被控端同步',
      (phase: 'synced', incoming: false, file: _) => '剪贴板已同步至被控端',
      (phase: 'failed', incoming: _, file: _) => '剪贴板同步失败',
      (phase: 'paused', incoming: _, file: _) => '剪贴板同步已暂停',
      (phase: 'cancelled', incoming: _, file: _) => '剪贴板同步已取消',
      null => widget.clipboard.hostConfirmed ? '剪贴板同步已开启' : '本机已开启，对端未确认',
      _ => '剪贴板未同步',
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
