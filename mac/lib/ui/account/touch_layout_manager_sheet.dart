import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:macos_ui/macos_ui.dart';

import '../../core/models/account_models.dart';
import '../../core/models/touch_layout_models.dart';
import '../../core/strings.dart';
import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../../services/account/account_service.dart';

Future<void> showTouchLayoutManagerSheet(
  BuildContext context,
  AccountService accountService,
) {
  return showMacosSheet<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _TouchLayoutManagerSheet(accountService: accountService),
  );
}

enum _TouchLayoutMode { owned, inbox, market, mine }

class _TouchLayoutManagerSheet extends StatefulWidget {
  const _TouchLayoutManagerSheet({required this.accountService});

  final AccountService accountService;

  @override
  State<_TouchLayoutManagerSheet> createState() =>
      _TouchLayoutManagerSheetState();
}

class _TouchLayoutManagerSheetState extends State<_TouchLayoutManagerSheet> {
  late final String _userId = widget.accountService.session?.userId ?? '';
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _buttonNameController = TextEditingController();

  _TouchLayoutMode _mode = _TouchLayoutMode.owned;
  bool _busy = false;
  String _statusText = '';
  bool _statusIsError = false;

  int _revision = 0;
  final List<String?> _previousCursors = [];
  String? _cursor;
  String? _nextCursor;

  String? _query;
  String? _selectedGameId;
  String? _selectedGameName;

  List<CloudTouchLayout> _ownedItems = const [];
  List<SharedTouchLayout> _exchangeItems = const [];

  CloudTouchLayout? _selectedOwned;
  List<String>? _buttonLabels;
  int _selectedButtonIndex = 0;
  bool _confirmDelete = false;

  SharedTouchLayout? _selectedShared;
  String? _selectedSharedView;

  bool get _isCurrentAccount =>
      mounted &&
      widget.accountService.isLoggedIn &&
      (widget.accountService.session?.userId ?? '') == _userId;

  String get _exchangeView => switch (_mode) {
    _TouchLayoutMode.inbox => 'inbox',
    _TouchLayoutMode.mine => 'mine',
    _ => 'market',
  };

  @override
  void initState() {
    super.initState();
    unawaited(_load(0));
  }

  @override
  void dispose() {
    _searchController.dispose();
    _nameController.dispose();
    _buttonNameController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !_isCurrentAccount) return;
    setState(() {
      _busy = true;
      _statusText = '';
      _statusIsError = false;
    });
    try {
      await action();
    } finally {
      if (mounted) {
        final stillSignedIn = _isCurrentAccount;
        setState(() {
          _busy = false;
          if (!stillSignedIn) {
            _ownedItems = const [];
            _exchangeItems = const [];
            _selectedOwned = null;
            _selectedShared = null;
            _statusText = appStrings.notSignedIn;
            _statusIsError = true;
          }
        });
      }
    }
  }

  void _showError(AccountApiResult<dynamic> result) {
    final l10n = appStrings;
    final message = switch (result.code) {
      4003 => l10n.layoutsConflict,
      4031 => l10n.layoutsButtonTextRejected,
      _ =>
        result.httpStatusCode == 0
            ? l10n.accountServiceUnavailable
            : result.message.isNotEmpty
            ? result.message
            : l10n.operationFailed,
    };
    setState(() {
      _statusText = message;
      _statusIsError = true;
    });
  }

  void _clearDetail() {
    _selectedOwned = null;
    _selectedShared = null;
    _selectedSharedView = null;
    _buttonLabels = null;
    _selectedButtonIndex = 0;
    _confirmDelete = false;
  }

  Future<void> _load(int direction) => _run(() async {
    final cursor = direction > 0
        ? _nextCursor
        : direction < 0 && _previousCursors.isNotEmpty
        ? _previousCursors.last
        : null;

    if (_mode == _TouchLayoutMode.owned) {
      final res = await widget.accountService.getTouchLayouts(cursor: cursor);
      if (!_isCurrentAccount) return;
      if (!res.ok || res.data == null) {
        _showError(res);
        return;
      }
      final data = res.data!;
      setState(() {
        _clearDetail();
        _revision = data.revision;
        _ownedItems = data.presets;
        _exchangeItems = const [];
        _updateCursorStack(direction, cursor, data.nextCursor);
      });
    } else {
      final view = _exchangeView;
      final isMarket = _mode == _TouchLayoutMode.market;
      final res = await widget.accountService.getLayoutExchange(
        view: view,
        cursor: cursor,
        search: isMarket ? _query : null,
        game: isMarket ? _selectedGameId : null,
      );
      if (!_isCurrentAccount) return;
      if (!res.ok || res.data == null) {
        _showError(res);
        return;
      }
      final data = res.data!;
      setState(() {
        _clearDetail();
        _ownedItems = const [];
        _exchangeItems = data.items;
        _updateCursorStack(direction, cursor, data.next);
      });
    }
  });

  void _updateCursorStack(int direction, String? cursor, String? next) {
    if (direction == 0) {
      _previousCursors.clear();
    } else if (direction > 0) {
      _previousCursors.add(_cursor);
    } else if (_previousCursors.isNotEmpty) {
      _previousCursors.removeLast();
    }
    _cursor = cursor;
    _nextCursor = next;
  }

  Future<void> _switchMode(_TouchLayoutMode nextMode) async {
    if (_busy || nextMode == _mode) return;
    setState(() {
      _mode = nextMode;
      _clearDetail();
    });
    await _load(0);
  }

  Future<void> _searchMarket() {
    _query = _searchController.text.trim();
    return _load(0);
  }

  Future<void> _openGamePicker() async {
    if (_busy || !_isCurrentAccount) return;
    final picked = await showMacosSheet<_GamePickResult>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _GamePickerSheet(accountService: widget.accountService),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _selectedGameId = picked.game?.id;
      _selectedGameName = picked.game?.name;
    });
    await _searchMarket();
  }

  void _openOwned(CloudTouchLayout layout) {
    if (_busy || !_isCurrentAccount) return;
    final labels = TouchLayoutButtonLabels.extractEditableLabels(
      layout.buttons,
    );
    _nameController.text = layout.name;
    _buttonNameController.text =
        (labels != null && labels.isNotEmpty) ? labels.first : '';
    setState(() {
      _clearDetail();
      _selectedOwned = layout;
      _buttonLabels = labels;
      _selectedButtonIndex = 0;
      _statusText = '';
      _statusIsError = false;
    });
  }

  Future<void> _openShared(String view, String id) => _run(() async {
    final res = await widget.accountService.getSharedTouchLayout(
      view: view,
      id: id,
    );
    if (!_isCurrentAccount) return;
    if (!res.ok || res.data == null || res.data!.layout == null) {
      _showError(res);
      return;
    }
    setState(() {
      _clearDetail();
      _selectedShared = res.data!;
      _selectedSharedView = view;
    });
  });

  Future<void> _saveOwned(CloudTouchLayout layout) async {
    final title = _nameController.text.trim();
    if (title.isEmpty) return;

    var updatedButtons = layout.buttons;
    final labels = _buttonLabels;
    if (labels != null) {
      final applied = TouchLayoutButtonLabels.applyLabels(
        layout.buttons,
        labels,
      );
      if (applied.invalidIndex != null || applied.buttons == null) {
        final badIndex = applied.invalidIndex ?? 0;
        setState(() {
          _selectedButtonIndex = badIndex;
          _buttonNameController.text = labels[badIndex];
          _statusText = appStrings.layoutsButtonNameInvalid;
          _statusIsError = true;
        });
        return;
      }
      updatedButtons = applied.buttons!;
    }

    await _editOwned(
      layout: layout.copyWith(name: title, buttons: updatedButtons),
    );
  }

  Future<void> _editOwned({CloudTouchLayout? layout, String? removed}) async {
    var edited = false;
    await _run(() async {
      final res = await widget.accountService.changeTouchLayout(
        revision: _revision,
        layout: layout,
        removed: removed,
      );
      if (!_isCurrentAccount) return;
      edited = res.ok;
      if (!edited) _showError(res);
    });
    if (edited && _isCurrentAccount) {
      await _load(0);
    }
  }

  Future<void> _importShared(String view, String id) async {
    var imported = false;
    await _run(() async {
      final res = await widget.accountService.importTouchLayout(
        view: view,
        id: id,
      );
      if (!_isCurrentAccount) return;
      imported = res.ok;
      if (!imported) _showError(res);
    });
    if (!imported || !_isCurrentAccount) return;
    await _load(0);
    if (_isCurrentAccount) {
      setState(() {
        _statusText = appStrings.layoutsImported;
        _statusIsError = false;
      });
    }
  }

  Future<void> _deletePublished(String id) async {
    var deleted = false;
    await _run(() async {
      final res = await widget.accountService.deletePublishedTouchLayout(id);
      if (!_isCurrentAccount) return;
      deleted = res.ok;
      if (!deleted) _showError(res);
    });
    if (!deleted || !_isCurrentAccount) return;
    await _load(0);
    if (_isCurrentAccount) {
      setState(() {
        _statusText = appStrings.layoutsListingDeleted;
        _statusIsError = false;
      });
    }
  }

  String? _exchangeSummary(SharedTouchLayout item) {
    final l10n = context.l10n;
    return switch (_mode) {
      _TouchLayoutMode.market => l10n.layoutsEngagement(
        item.game ?? '',
        item.uses,
        item.shares,
      ),
      _TouchLayoutMode.mine => switch (item.status) {
        'published' => l10n.layoutsPublished,
        'pending' => l10n.layoutsIconPending,
        'icon_rejected' => l10n.layoutsIconUpdateRejected,
        'unavailable' => l10n.layoutsIconUnavailable,
        _ => l10n.layoutsRejected,
      },
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inDetail = _selectedOwned != null || _selectedShared != null;
    final modeOptions = <_TouchLayoutMode, String>{
      _TouchLayoutMode.owned: l10n.layoutsMy,
      _TouchLayoutMode.inbox: l10n.layoutsInbox,
      _TouchLayoutMode.market: l10n.layoutsMarket,
      _TouchLayoutMode.mine: l10n.layoutsMine,
    };

    return OsmiumSheet(
      title: l10n.layoutsTitle,
      width: 580,
      maxHeight: 680,
      actions: [
        OsmiumButton(
          secondary: true,
          onPressed: () => Navigator.of(context).pop(),
          child: OsmiumText(l10n.actionClose),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 8,
            children: [
              OsmiumDropdown<_TouchLayoutMode>(
                value: _mode,
                options: modeOptions,
                onChanged: _busy ? null : _switchMode,
              ),
              OsmiumButton(
                secondary: true,
                onPressed: _busy ? null : () => _load(0),
                child: OsmiumText(l10n.refresh),
              ),
              if (_busy) ...[
                const SizedBox(width: 4),
                const ProgressCircle(radius: 7),
              ],
            ],
          ),
          if (_mode == _TouchLayoutMode.market && !inDetail)
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: OsmiumField(
                    controller: _searchController,
                    enabled: !_busy,
                    placeholder: l10n.layoutsSearch,
                    inputFormatters: [LengthLimitingTextInputFormatter(80)],
                    onSubmitted: (_) => _searchMarket(),
                  ),
                ),
                OsmiumButton(
                  secondary: true,
                  onPressed: _busy ? null : _searchMarket,
                  child: OsmiumText(l10n.layoutsSearchButton),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 165),
                  child: OsmiumButton(
                    secondary: true,
                    onPressed: _busy ? null : _openGamePicker,
                    child: OsmiumText(
                      _selectedGameName ?? l10n.layoutsAllGames,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          if (_statusText.isNotEmpty)
            OsmiumText(
              _statusText,
              style: OsmiumTypography.apply(
                TextStyle(
                  fontSize: 13,
                  color: _statusIsError
                      ? OsmiumMacTheme.danger
                      : OsmiumMacTheme.secondaryText(context),
                ),
              ),
            ),
          if (_selectedOwned != null)
            _buildOwnedDetail(_selectedOwned!)
          else if (_selectedShared != null && _selectedSharedView != null)
            _buildSharedDetail(_selectedShared!, _selectedSharedView!)
          else
            _buildList(),
        ],
      ),
    );
  }

  Widget _buildList() {
    final l10n = context.l10n;
    final rows = <Widget>[];
    if (_mode == _TouchLayoutMode.owned) {
      for (final layout in _ownedItems) {
        rows.add(
          _LayoutListTile(
            title: layout.name,
            onTap: _busy ? null : () => _openOwned(layout),
          ),
        );
      }
    } else {
      final view = _exchangeView;
      for (final item in _exchangeItems) {
        rows.add(
          _LayoutListTile(
            title: item.name,
            summary: _exchangeSummary(item),
            onTap: _busy ? null : () => _openShared(view, item.id),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (rows.isEmpty && !_busy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: OsmiumText(
              l10n.layoutsEmpty,
              textAlign: TextAlign.center,
              style: OsmiumTypography.apply(
                TextStyle(
                  fontSize: 13,
                  color: OsmiumMacTheme.secondaryText(context),
                ),
              ),
            ),
          )
        else
          ...rows,
        if (_previousCursors.isNotEmpty || _nextCursor != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              spacing: 8,
              children: [
                OsmiumButton(
                  secondary: true,
                  onPressed: !_busy && _previousCursors.isNotEmpty
                      ? () => _load(-1)
                      : null,
                  child: OsmiumText(l10n.layoutExchangePrevious),
                ),
                OsmiumButton(
                  secondary: true,
                  onPressed: !_busy && _nextCursor != null
                      ? () => _load(1)
                      : null,
                  child: OsmiumText(l10n.layoutExchangeMore),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildOwnedDetail(CloudTouchLayout layout) {
    final l10n = context.l10n;
    final labels = _buttonLabels;
    final previewButtons = _previewButtonsWithDraft(layout.buttons, labels);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OsmiumButton(
            secondary: true,
            onPressed: _busy ? null : () => _load(0),
            child: OsmiumText(l10n.layoutsBack),
          ),
        ),
        OsmiumText(
          layout.name,
          style: OsmiumTypography.apply(
            const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
        OsmiumText(
          l10n.layoutsIdentifier(layout.id),
          style: OsmiumTypography.apply(
            TextStyle(
              fontSize: 12,
              color: OsmiumMacTheme.secondaryText(context),
            ),
          ),
        ),
        _TouchLayoutPreview(buttons: previewButtons),
        if (!layout.builtIn) ...[
          _LabeledField(
            label: l10n.layoutsName,
            child: OsmiumField(
              controller: _nameController,
              enabled: !_busy,
              inputFormatters: [LengthLimitingTextInputFormatter(48)],
            ),
          ),
          if (labels != null && labels.isNotEmpty) ...[
            _LabeledField(
              label: l10n.layoutsSelectButton,
              child: OsmiumDropdown<int>(
                value: _selectedButtonIndex,
                options: {
                  for (var i = 0; i < labels.length; i++)
                    i: l10n.layoutsButtonChoice(i + 1, labels[i]),
                },
                onChanged: _busy
                    ? null
                    : (index) {
                        setState(() {
                          _selectedButtonIndex = index;
                          _buttonNameController.text = labels[index];
                        });
                      },
              ),
            ),
            _LabeledField(
              label: l10n.layoutsButtonName,
              child: OsmiumField(
                controller: _buttonNameController,
                enabled: !_busy,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(
                    TouchLayoutButtonLabels.maxLabelLength,
                  ),
                ],
                onChanged: (value) {
                  if (_selectedButtonIndex >= 0 &&
                      _selectedButtonIndex < labels.length &&
                      labels[_selectedButtonIndex] != value) {
                    setState(() {
                      labels[_selectedButtonIndex] = value;
                    });
                  }
                },
              ),
            ),
          ],
          Row(
            spacing: 8,
            children: [
              OsmiumButton(
                onPressed: _busy ? null : () => _saveOwned(layout),
                child: OsmiumText(l10n.actionSave),
              ),
              OsmiumButton(
                secondary: true,
                onPressed: _busy
                    ? null
                    : () => setState(() => _confirmDelete = !_confirmDelete),
                child: OsmiumText(
                  l10n.layoutsDelete,
                  style: const TextStyle(color: OsmiumMacTheme.danger),
                ),
              ),
            ],
          ),
          if (_confirmDelete)
            _DeleteConfirmPanel(
              prompt: l10n.layoutsDeletePrompt,
              actionLabel: l10n.layoutsDelete,
              busy: _busy,
              onConfirm: () => _editOwned(removed: layout.id),
            ),
        ],
      ],
    );
  }

  Widget _buildSharedDetail(SharedTouchLayout item, String view) {
    final l10n = context.l10n;
    final layout = item.layout!;
    final isMine = view == 'mine';
    final isInbox = view == 'inbox';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OsmiumButton(
            secondary: true,
            onPressed: _busy ? null : () => _load(0),
            child: OsmiumText(l10n.layoutsBack),
          ),
        ),
        OsmiumText(
          layout.name,
          style: OsmiumTypography.apply(
            const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
        if (item.game != null && item.game!.isNotEmpty)
          OsmiumText(
            item.game!,
            style: OsmiumTypography.apply(
              TextStyle(
                fontSize: 13,
                color: OsmiumMacTheme.secondaryText(context),
              ),
            ),
          ),
        OsmiumText(
          l10n.layoutsIdentifier(item.id),
          style: OsmiumTypography.apply(
            TextStyle(
              fontSize: 12,
              color: OsmiumMacTheme.secondaryText(context),
            ),
          ),
        ),
        _TouchLayoutPreview(buttons: layout.buttons),
        if (item.description != null && item.description!.isNotEmpty)
          OsmiumText(
            item.description!,
            style: OsmiumTypography.apply(const TextStyle(fontSize: 13)),
          ),
        if (isMine) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: OsmiumButton(
              secondary: true,
              onPressed: _busy
                  ? null
                  : () => setState(() => _confirmDelete = !_confirmDelete),
              child: OsmiumText(
                l10n.layoutsDeleteListing,
                style: const TextStyle(color: OsmiumMacTheme.danger),
              ),
            ),
          ),
          if (_confirmDelete)
            _DeleteConfirmPanel(
              prompt: l10n.layoutsDeleteListingPrompt,
              actionLabel: l10n.layoutsDeleteListing,
              busy: _busy,
              onConfirm: () => _deletePublished(item.id),
            ),
        ] else ...[
          if (isInbox)
            OsmiumText(
              l10n.layoutsAcceptPrompt,
              style: OsmiumTypography.apply(
                TextStyle(
                  fontSize: 13,
                  color: OsmiumMacTheme.secondaryText(context),
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OsmiumButton(
              onPressed: _busy ? null : () => _importShared(view, item.id),
              child: OsmiumText(isInbox ? l10n.layoutsAccept : l10n.layoutsAdd),
            ),
          ),
        ],
      ],
    );
  }

  List<dynamic> _previewButtonsWithDraft(
    List<dynamic> original,
    List<String>? draftLabels,
  ) {
    if (draftLabels == null) return original;
    return [
      for (var i = 0; i < original.length; i++)
        if (original[i] is Map && i < draftLabels.length)
          <String, dynamic>{
            ...Map<String, dynamic>.from(original[i] as Map),
            'label': draftLabels[i],
          }
        else
          original[i],
    ];
  }
}

class _LayoutListTile extends StatelessWidget {
  const _LayoutListTile({required this.title, this.summary, this.onTap});

  final String title;
  final String? summary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return OsmiumCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                OsmiumText(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OsmiumTypography.apply(
                    const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                  ),
                ),
                if (summary != null && summary!.isNotEmpty)
                  OsmiumText(
                    summary!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: OsmiumTypography.apply(
                      TextStyle(
                        fontSize: 12,
                        color: OsmiumMacTheme.secondaryText(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          MacosIcon(
            CupertinoIcons.chevron_right,
            size: 13,
            color: OsmiumMacTheme.secondaryText(context),
          ),
        ],
      ),
    );
  }
}

class _LabeledField extends StatelessWidget {
  const _LabeledField({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 5,
      children: [
        OsmiumText(
          label,
          style: OsmiumTypography.apply(
            TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: OsmiumMacTheme.secondaryText(context),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _DeleteConfirmPanel extends StatelessWidget {
  const _DeleteConfirmPanel({
    required this.prompt,
    required this.actionLabel,
    required this.busy,
    required this.onConfirm,
  });

  final String prompt;
  final String actionLabel;
  final bool busy;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return OsmiumCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          OsmiumText(
            prompt,
            style: OsmiumTypography.apply(const TextStyle(fontSize: 13)),
          ),
          OsmiumButton(
            destructive: true,
            onPressed: busy ? null : onConfirm,
            child: OsmiumText(actionLabel),
          ),
        ],
      ),
    );
  }
}

/// 16:9 dark canvas rendering up to 100 circular touch buttons, matching
/// Windows `TouchLayoutManager.Preview`.
class _TouchLayoutPreview extends StatelessWidget {
  const _TouchLayoutPreview({required this.buttons});

  final List<dynamic> buttons;

  static double _number(Map<dynamic, dynamic> item, String key, double fallback) {
    final value = item[key];
    if (value is num) {
      final d = value.toDouble();
      if (d.isFinite) return d;
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final height = constraints.maxHeight;
              final children = <Widget>[];
              final count = math.min(
                buttons.length,
                TouchLayoutButtonLabels.maxButtons,
              );
              for (var i = 0; i < count; i++) {
                final raw = buttons[i];
                if (raw is! Map) continue;
                final diameter =
                    _number(raw, 'size', 0.12).clamp(0.04, 0.4) * height;
                final radius = diameter / 2;
                final left = (_number(raw, 'x', 0.5) * width - radius)
                    .clamp(0.0, math.max(0.0, width - diameter))
                    .toDouble();
                final top = (_number(raw, 'y', 0.5) * height - radius)
                    .clamp(0.0, math.max(0.0, height - diameter))
                    .toDouble();
                final opacity = _number(
                  raw,
                  'opacity',
                  0.8,
                ).clamp(0.2, 1.0).toDouble();
                final label = TouchLayoutButtonLabels.buttonDisplayLabel(raw);

                children.add(
                  Positioned(
                    left: left,
                    top: top,
                    width: diameter,
                    height: diameter,
                    child: Opacity(
                      opacity: opacity,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF4682B4),
                          borderRadius: BorderRadius.circular(radius),
                        ),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: OsmiumText(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: OsmiumTypography.apply(
                            TextStyle(
                              color: const Color(0xFFFFFFFF),
                              fontSize: (diameter / 3).clamp(7.0, 15.0),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }
              return Stack(children: children);
            },
          ),
        ),
      ),
    );
  }
}

class _GamePickResult {
  const _GamePickResult(this.game);
  final TouchLayoutGame? game;
}

class _GamePickerSheet extends StatefulWidget {
  const _GamePickerSheet({required this.accountService});

  final AccountService accountService;

  @override
  State<_GamePickerSheet> createState() => _GamePickerSheetState();
}

class _GamePickerSheetState extends State<_GamePickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  final List<String?> _previousCursors = [];
  String? _cursor;
  String? _nextCursor;
  String _query = '';
  bool _loading = false;
  String _error = '';
  List<TouchLayoutGame> _games = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load(0));
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load(int direction) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final cursor = direction > 0
          ? _nextCursor
          : direction < 0 && _previousCursors.isNotEmpty
          ? _previousCursors.last
          : null;
      final search = direction == 0 ? _searchController.text.trim() : _query;
      final res = await widget.accountService.getTouchLayoutGames(
        cursor: cursor,
        search: search,
      );
      if (!mounted) return;
      if (!res.ok || res.data == null) {
        setState(() {
          _error = res.message.isNotEmpty
              ? res.message
              : appStrings.operationFailed;
        });
        return;
      }
      setState(() {
        if (direction == 0) {
          _previousCursors.clear();
        } else if (direction > 0) {
          _previousCursors.add(_cursor);
        } else if (_previousCursors.isNotEmpty) {
          _previousCursors.removeLast();
        }
        _query = search;
        _cursor = cursor;
        _nextCursor = res.data!.next;
        _games = res.data!.items;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return OsmiumSheet(
      title: l10n.layoutsGame,
      width: 440,
      maxHeight: 540,
      actions: [
        OsmiumButton(
          secondary: true,
          onPressed: () => Navigator.of(context).pop(),
          child: OsmiumText(l10n.actionClose),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: OsmiumField(
                  controller: _searchController,
                  enabled: !_loading,
                  placeholder: l10n.layoutsGame,
                  inputFormatters: [LengthLimitingTextInputFormatter(80)],
                  onSubmitted: (_) => _load(0),
                ),
              ),
              OsmiumButton(
                secondary: true,
                onPressed: _loading ? null : () => _load(0),
                child: OsmiumText(l10n.layoutsSearchButton),
              ),
            ],
          ),
          if (_error.isNotEmpty)
            OsmiumText(
              _error,
              style: OsmiumTypography.apply(
                const TextStyle(fontSize: 12, color: OsmiumMacTheme.danger),
              ),
            ),
          _LayoutListTile(
            title: l10n.layoutsAllGames,
            onTap: () => Navigator.of(context).pop(const _GamePickResult(null)),
          ),
          for (final game in _games)
            _LayoutListTile(
              title: game.name,
              onTap: () => Navigator.of(context).pop(_GamePickResult(game)),
            ),
          if (_previousCursors.isNotEmpty || _nextCursor != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                spacing: 8,
                children: [
                  OsmiumButton(
                    secondary: true,
                    onPressed: !_loading && _previousCursors.isNotEmpty
                        ? () => _load(-1)
                        : null,
                    child: OsmiumText(l10n.layoutExchangePrevious),
                  ),
                  OsmiumButton(
                    secondary: true,
                    onPressed: !_loading && _nextCursor != null
                        ? () => _load(1)
                        : null,
                    child: OsmiumText(l10n.layoutExchangeMore),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
