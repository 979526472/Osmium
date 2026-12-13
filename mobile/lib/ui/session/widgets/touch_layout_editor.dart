import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/constants/osmium_strings.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/permissions/file_permission_service.dart';
import 'package:osmium_mobile/services/storage/touch_layout_store.dart';
import 'package:osmium_mobile/ui/session/widgets/session_panel_widgets.dart';
import 'package:osmium_mobile/ui/session/widgets/session_rail.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_binding_palette.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';

/// Editor for the virtual touch buttons (#11).
///
/// It manages the presets, the bindings, the size and the opacity of every
/// button. Position is edited by dragging the button on the picture.
///
/// The panel is a sibling of the control panel: it stays mounted and slides
/// out of the rail edge, so the rail's 键位 button toggles it instead of a
/// close icon inside the panel. Tapping empty picture also closes it (see
/// [TouchKeyOverlay]).
class TouchLayoutEditorSheet extends StatefulWidget {
  const TouchLayoutEditorSheet({
    super.key,
    required this.presets,
    required this.activeId,
    required this.editing,
    required this.enabled,
    required this.gameMode,
    required this.onChanged,
    required this.onEditingChanged,
    required this.onEditNewPreset,
    required this.onEnabledChanged,
    required this.onGameModeChanged,
    required this.onClose,
    this.visible = true,
    this.focusButtonId,
    this.onApply,
    this.syncBusy = false,
    this.syncNotice,
    this.onSync,
    this.onImportLocal,
    this.cloudTotal,
    this.onPreviousCloudPage,
    this.onNextCloudPage,
  });

  final List<TouchLayoutPreset> presets;
  final String activeId;
  final bool editing;

  /// Whether the buttons are drawn on the remote picture.
  final bool enabled;

  /// Right finger turns the view by dragging and clicks by tapping.
  final bool gameMode;
  final Future<bool> Function(
    List<TouchLayoutPreset> presets,
    String activeId, {
    bool? enabled,
    bool? gameMode,
  })
  onChanged;
  final ValueChanged<bool> onEditingChanged;
  final VoidCallback onEditNewPreset;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<bool> onGameModeChanged;
  final VoidCallback onClose;

  /// False keeps the panel mounted only to animate it away.
  final bool visible;

  /// Set by the page when a button is long-pressed while this editor is open;
  /// the editor then shows its detail (level-2) view for that button.
  final String? focusButtonId;

  /// Commits the staged drag positions; used by the drag toggle's second tap.
  /// The commit control itself lives in the rail, where it cannot cover the
  /// buttons being placed.
  final VoidCallback? onApply;
  final bool syncBusy;
  final String? syncNotice;
  final VoidCallback? onSync;
  final VoidCallback? onImportLocal;
  final int? cloudTotal;
  final Future<void> Function()? onPreviousCloudPage;
  final Future<void> Function()? onNextCloudPage;

  @override
  State<TouchLayoutEditorSheet> createState() => _TouchLayoutEditorSheetState();
}

class _TouchLayoutEditorSheetState extends State<TouchLayoutEditorSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slide;
  int _counter = 0;

  /// Non-null while the level-2 single-button view is shown.
  String? _detailButtonId;

  // The panel outlives the page's open/close flag, so every switch is kept in
  // local state instead of widget.* or it would snap back on the next build.
  late bool _enabled = widget.enabled;
  late bool _gameMode = widget.gameMode;
  late List<TouchLayoutPreset> _presets = List.of(widget.presets);
  late String _activeId = widget.activeId;

  /// Feedback shown inside the panel; a SnackBar would be hidden behind it.
  String? _notice;

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(
      vsync: this,
      duration: OsmiumMotion.pagePush,
      reverseDuration: OsmiumMotion.pagePop,
      value: widget.visible ? 1 : 0,
    );
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TouchLayoutEditorSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      if (widget.visible) {
        // A fresh opening always starts on the preset list, without leftovers,
        // and takes the page's copy of the layout: the panel was closed while
        // the buttons may have been dragged or resized on the picture.
        _notice = null;
        _detailButtonId = null;
        _presets = List.of(widget.presets);
        _activeId = widget.activeId;
        _enabled = widget.enabled;
        _gameMode = widget.gameMode;
        if (OsmiumMotion.reduced(context)) {
          _slide.value = 1;
        } else {
          _slide.forward();
        }
      } else if (OsmiumMotion.reduced(context)) {
        _slide.value = 0;
      } else {
        _slide.reverse();
      }
    }
    final syncEnded = oldWidget.syncBusy && !widget.syncBusy;
    if (syncEnded || oldWidget.enabled != widget.enabled) {
      _enabled = widget.enabled;
    }
    if (syncEnded || oldWidget.gameMode != widget.gameMode) {
      _gameMode = widget.gameMode;
    }
    if (syncEnded || !listEquals(oldWidget.presets, widget.presets)) {
      _presets = List.of(widget.presets);
    }
    if (syncEnded || oldWidget.activeId != widget.activeId) {
      _activeId = widget.activeId;
    }
    if (widget.focusButtonId != null &&
        widget.focusButtonId != oldWidget.focusButtonId &&
        !_active.builtIn) {
      setState(() => _detailButtonId = widget.focusButtonId);
    }
  }

  TouchLayoutPreset get _active {
    for (final preset in _presets) {
      if (preset.id == _activeId) return preset;
    }
    return _presets.isEmpty
        ? TouchLayoutPreset(id: 'default', name: OsmiumStrings.defaultPreset)
        : _presets.first;
  }

  int get _customCount => widget.cloudTotal ??
      _presets.where((preset) => !preset.builtIn).length;
  int get _presetLimit => widget.cloudTotal == null
      ? TouchLayoutPreset.maxSaved
      : TouchLayoutPreset.maxAccountSaved;

  Future<bool> _emit(
    List<TouchLayoutPreset> presets,
    String activeId, {
    bool? enabled,
    bool? gameMode,
  }) {
    if (_notice != null) setState(() => _notice = null);
    return widget.onChanged(
      presets,
      activeId,
      enabled: enabled,
      gameMode: gameMode,
    );
  }

  Future<void> _addButton() async {
    final activeId = _activeId;
    if (_active.builtIn) return;
    if (_active.buttons.length >= TouchLayoutPreset.maxButtons) {
      _showNotice(context.l10n.touchLayoutButtonLimit);
      return;
    }
    final binding = await showMiuixModalSheet<TouchBinding>(
      context: context,
      backgroundColor: const Color(0xFF1B1E26),
      builder: (_) => const SessionDarkTheme(child: _KeyPickerSheet()),
    );
    if (binding == null || !mounted || _activeId != activeId || _active.builtIn) {
      return;
    }
    if (_active.buttons.length >= TouchLayoutPreset.maxButtons) {
      _showNotice(context.l10n.touchLayoutButtonLimit);
      return;
    }

    _counter++;
    final button = TouchButtonSpec(
      id: 'btn-${DateTime.now().microsecondsSinceEpoch}',
      label: binding.label,
      action: binding.action,
      keyLabel: binding.keyLabel,
      comboLabels: binding.comboLabels,
      mouseButton: binding.mouseButton,
      stickLabels: binding.stickLabels,
      // Spread new buttons over a grid so they never stack in one spot.
      x: 0.28 + (_counter % 5) * 0.11,
      y: 0.32 + ((_counter ~/ 5) % 5) * 0.11,
      size: binding.action == TouchButtonAction.joystick ? 0.24 : 0.13,
    );
    final presets = _presets
        .map(
          (p) => p.id == _active.id
              ? p.copyWith(buttons: [...p.buttons, button])
              : p,
        )
        .toList();
    if (!await _emit(presets, _activeId) || !mounted) return;
    widget.onEditingChanged(true);
    _showNotice(OsmiumStrings.placementHint);
  }

  Future<void> _changeBinding(
    TouchButtonSpec current,
    ValueChanged<TouchButtonSpec> apply,
  ) async {
    final activeId = _activeId;
    final binding = await showMiuixModalSheet<TouchBinding>(
      context: context,
      backgroundColor: const Color(0xFF1B1E26),
      builder: (_) => SessionDarkTheme(
        child: _KeyPickerSheet(initialButton: current),
      ),
    );
    if (binding == null || !mounted || activeId != _activeId || widget.syncBusy) {
      return;
    }
    final latest = _active.buttons.where((b) => b.id == current.id).firstOrNull;
    if (latest != null && !_active.builtIn) apply(binding.applyTo(latest));
  }

  Future<void> _renameButton(TouchButtonSpec button) async {
    if (_active.builtIn || widget.syncBusy) return;
    final activeId = _activeId;
    final name = await showTouchButtonNameDialog(context, button);
    if (!mounted || name == null || _activeId != activeId || widget.syncBusy ||
        _active.builtIn) {
      return;
    }
    final current = _active.buttons.where((b) => b.id == button.id).firstOrNull;
    if (current == null || current.label == name) return;
    final updated = _active.copyWith(
      buttons: [
        for (final b in _active.buttons)
          if (b.id == button.id) b.copyWith(label: name) else b,
      ],
    );
    await _emit([
      for (final preset in _presets)
        if (preset.id == activeId) updated else preset,
    ], activeId);
  }

  void _removeButton(String buttonId) {
    final presets = _presets
        .map(
          (p) => p.id == _active.id
              ? p.copyWith(
                  buttons: p.buttons.where((b) => b.id != buttonId).toList(),
                )
              : p,
        )
        .toList();
    unawaited(_emit(presets, _activeId));
  }

  void _updateButton(TouchButtonSpec updated) {
    final presets = _presets
        .map(
          (p) => p.id == _active.id
              ? p.copyWith(
                  buttons: p.buttons
                      .map((b) => b.id == updated.id ? updated : b)
                      .toList(),
                )
              : p,
        )
        .toList();
    setState(() => _presets = presets);
  }

  Future<void> _createPreset() async {
    if (_customCount >= _presetLimit) {
      _showNotice(context.l10n.touchLayoutLimit(_presetLimit));
      return;
    }
    final name = await showMiuixInputDialog(
      context: context,
      title: OsmiumStrings.presetName,
      initialValue: '${OsmiumStrings.presetNumberPrefix}${_presets.length + 1}',
      hintText: OsmiumStrings.name,
      confirmLabel: OsmiumStrings.confirm,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final preset = TouchLayoutPreset(
      id: TouchLayoutPreset.newId(),
      name: name.trim(),
    );
    if (await _emit([..._presets, preset], preset.id) && mounted) {
      widget.onEditNewPreset();
    }
  }

  Future<void> _copyPreset() async {
    if (_customCount >= _presetLimit) {
      _showNotice(context.l10n.touchLayoutLimit(_presetLimit));
      return;
    }
    final source = _active;
    final name = await showMiuixInputDialog(
      context: context,
      title: OsmiumStrings.presetName,
      initialValue: context.l10n.copySuffix(source.name),
      hintText: OsmiumStrings.name,
      confirmLabel: OsmiumStrings.confirm,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final copy = source.duplicate(name: name.trim());
    if (await _emit([..._presets, copy], copy.id) && mounted) {
      widget.onEditNewPreset();
    }
  }

  Future<void> _renamePreset() async {
    final source = _active;
    if (source.builtIn) return;
    final name = await showMiuixInputDialog(
      context: context,
      title: OsmiumStrings.presetName,
      initialValue: source.name,
      hintText: OsmiumStrings.name,
      confirmLabel: OsmiumStrings.confirm,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await _emit([
      for (final preset in _presets)
        preset.id == source.id ? preset.copyWith(name: name.trim()) : preset,
    ], source.id);
  }

  Future<void> _deletePreset() async {
    final source = _active;
    if (source.builtIn) return;
    final confirmed = await showMiuixConfirmDialog(
      context: context,
      title: context.l10n.touchLayoutConfirmDelete,
      message: source.name,
      confirmLabel: context.l10n.actionDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final presets = _presets.where((p) => p.id != source.id).toList();
    await _emit(presets, presets.first.id);
  }

  void _showNotice(String message) {
    if (!mounted) return;
    setState(() => _notice = message);
  }

  /// Writes every preset plus the current switches to a local JSON file.
  Future<void> _exportConfig() async {
    final config = TouchLayoutConfig(
      presets: _presets,
      activeId: _activeId,
      enabled: _enabled,
      gameMode: _gameMode,
    );
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: OsmiumStrings.exportDialogTitle,
        fileName: OsmiumStrings.configFileName,
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: utf8.encode(config.encode()),
      );
      if (path != null) _showNotice(OsmiumStrings.exportSuccess);
    } catch (_) {
      _showNotice(OsmiumStrings.exportFailed);
    }
  }

  /// Restores presets and switches from a JSON file exported by this app.
  Future<void> _importConfig() async {
    await FilePermissionService.ensureFilePickerAccess();
    if (!mounted) return;
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: OsmiumStrings.importDialogTitle,
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    final path = result?.files.firstOrNull?.path;
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.length() > TouchLayoutStore.maxConfigBytes) {
        if (mounted) _showNotice(context.l10n.touchLayoutTooLarge);
        return;
      }
      final config = TouchLayoutConfig.decode(await file.readAsString());
      if (!mounted) return;
      final imported = {
        for (final preset in config.presets)
          if (!preset.builtIn) preset.id: preset.duplicate(),
      };
      final selected = imported[config.activeId] ?? imported.values.firstOrNull;
      final saved = await _emit(
        [..._presets, ...imported.values],
        selected?.id ?? _activeId,
        enabled: config.enabled,
        gameMode: config.gameMode,
      );
      if (saved && mounted) {
        _showNotice(OsmiumStrings.importSuccess);
      }
    } catch (_) {
      _showNotice(OsmiumStrings.importFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final isLandscape = size.width > size.height;
    // The rail is always docked while the editor is open, so the panel parks
    // flush against its inner edge and needs no other gap.
    final railInset = isLandscape
        ? SessionRail.landscapeWidth + pad.right
        : SessionRail.portraitHeight + pad.bottom;
    final panelWidth = math.min(
      348.0,
      math.max(240.0, size.width - railInset - 40),
    );
    final portraitMaxHeight = math.min(
      size.height * 0.72,
      math.max(200.0, size.height - railInset - pad.top - 16),
    );
    final extent = isLandscape ? panelWidth : portraitMaxHeight;

    return AnimatedBuilder(
      animation: _slide,
      builder: (context, child) {
        final t = _slide.value.clamp(0.0, 1.0);
        if (t <= 0) return const SizedBox.shrink();
        final curve = _slide.status == AnimationStatus.reverse
            ? OsmiumMotion.exitCurve
            : OsmiumMotion.pushCurve;
        final eased = curve.transform(t).clamp(0.0, 1.0);
        final travel = (1 - eased) * extent;
        return IgnorePointer(
          ignoring: t < 0.02,
          child: Padding(
            padding: EdgeInsets.only(
              right: isLandscape ? railInset : 0,
              bottom: isLandscape ? 0 : railInset,
            ),
            child: ClipRect(
              child: Align(
                alignment: isLandscape
                    ? Alignment.centerRight
                    : Alignment.bottomCenter,
                child: Transform.translate(
                  offset: isLandscape ? Offset(travel, 0) : Offset(0, travel),
                  child: SizedBox(
                    width: isLandscape ? panelWidth : double.infinity,
                    height: isLandscape ? double.infinity : null,
                    child: ConstrainedBox(
                      constraints: isLandscape
                          ? const BoxConstraints.expand()
                          : BoxConstraints(maxHeight: portraitMaxHeight),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: SessionDarkTheme(
        // The panel is a sibling of the session view, not a child of it, so it
        // needs the dark Miuix theme itself for the sliders and switches.
        child: SessionPanelShell(
          docked: true,
          isLandscape: isLandscape,
          child: AbsorbPointer(
            absorbing: widget.syncBusy,
            child: _detailButtonId != null
                ? _buildDetail(isLandscape, pad)
                : _buildMain(isLandscape, pad),
          ),
        ),
      ),
    );
  }

  Widget _buildMain(bool isLandscape, EdgeInsets pad) {
    final preset = _active;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, isLandscape ? pad.top + 14 : 8, 14, 0),
      child: Column(
        mainAxisSize: isLandscape ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isLandscape) ...[_grabber(), const SizedBox(height: 12)],
          _buildHeader(preset),
          if (widget.syncBusy) const MiuixLinearProgressIndicator(height: 3),
          if (widget.syncNotice != null) Text(widget.syncNotice!),
          const SizedBox(height: 14),
          _buildQuickTiles(preset),
          const SizedBox(height: 12),
          Container(height: 0.75, color: OsmiumColors.sessionGlassHairline),
          if (isLandscape)
            Expanded(child: _buildScroll(preset, isLandscape, pad))
          else
            Flexible(child: _buildScroll(preset, isLandscape, pad)),
        ],
      ),
    );
  }

  Widget _grabber() {
    return Center(
      child: Container(
        width: 32,
        height: 4,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.24),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  Widget _buildHeader(TouchLayoutPreset preset) {
    return Row(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onClose,
          child: const SizedBox(
            width: 30,
            height: 30,
            child: Icon(
              Icons.chevron_left_rounded,
              size: 24,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            OsmiumStrings.touchLayoutTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          context.l10n.buttonCount(preset.buttons.length),
          style: TextStyle(
            fontFamily: OsmiumTheme.fontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: OsmiumColors.accentOnGlass,
          ),
        ),
        if (!preset.builtIn) ...[
          const SizedBox(width: 8),
          SessionIconButton(
            icon: Icons.add_rounded,
            tooltip: context.l10n.addButton,
            onTap: _addButton,
          ),
        ],
      ],
    );
  }

  Widget _buildQuickTiles(TouchLayoutPreset preset) {
    final deletable = !preset.builtIn && _presets.length > 1;
    final tiles = [
      SessionQuickTile(
        icon: _enabled
            ? Icons.visibility_rounded
            : Icons.visibility_off_rounded,
        label: OsmiumStrings.showButtons,
        compact: true,
        active: _enabled,
        onTap: () {
          setState(() => _enabled = !_enabled);
          widget.onEnabledChanged(_enabled);
        },
      ),
      SessionQuickTile(
        icon: Icons.open_with_rounded,
        label: OsmiumStrings.dragLayout,
        compact: true,
        active: widget.editing,
        onTap: preset.builtIn
            ? null
            : () {
                if (widget.editing) {
                  // Second tap commits what was dragged and leaves edit mode.
                  widget.onApply?.call();
                } else {
                  widget.onEditingChanged(true);
                }
                widget.onClose();
              },
      ),
      SessionQuickTile(
        icon: Icons.add_rounded,
        label: OsmiumStrings.newPreset,
        compact: true,
        onTap: _createPreset,
      ),
      SessionQuickTile(
        icon: Icons.copy_all_rounded,
        label: OsmiumStrings.copyPresetShort,
        compact: true,
        onTap: _copyPreset,
      ),
      SessionQuickTile(
        icon: Icons.delete_outline_rounded,
        label: OsmiumStrings.deletePresetShort,
        compact: true,
        danger: true,
        onTap: deletable ? _deletePreset : null,
      ),
    ];
    return Row(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: tiles[i]),
        ],
      ],
    );
  }

  Widget _buildScroll(
    TouchLayoutPreset preset,
    bool isLandscape,
    EdgeInsets pad,
  ) {
    return SingleChildScrollView(
      padding: EdgeInsets.only(
        top: 10,
        bottom: (isLandscape ? pad.bottom : 0) + 14,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SessionSectionTitle(context.l10n.preset, first: true),
          SessionGroup(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Material(
                  type: MaterialType.transparency,
                  child: ListTile(
                    leading: const Icon(Icons.keyboard_alt_outlined),
                    title: Text(
                      preset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      context.l10n.touchLayoutsCount(_customCount, _presetLimit),
                    ),
                    trailing: const Icon(Icons.expand_more_rounded),
                    onTap: _choosePreset,
                  ),
                ),
              ),
              SessionToggleRow(
                label: context.l10n.gameMode,
                value: _gameMode,
                onChanged: (value) {
                  setState(() => _gameMode = value);
                  widget.onGameModeChanged(value);
                },
              ),
              if (preset.builtIn)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    OsmiumStrings.builtInPresetNotice,
                    style: TextStyle(
                      fontFamily: OsmiumTheme.fontFamily,
                      fontSize: 11,
                      height: 1.4,
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ),
            ],
          ),
          SessionSectionTitle(context.l10n.currentKey),
          SessionGroup(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            children: [
              for (final button in preset.buttons)
                _buildButtonCard(button, preset.builtIn),
              if (preset.buttons.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 22),
                  child: Text(
                    OsmiumStrings.emptyPreset,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: OsmiumTheme.fontFamily,
                      fontSize: 11.5,
                      height: 1.5,
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ),
            ],
          ),
          SessionSectionTitle(context.l10n.edit),
          SessionGroup(
            padding: const EdgeInsets.all(8),
            children: [
              if (preset.builtIn)
                SessionGroupButton(
                  icon: Icons.copy_all_rounded,
                  label: OsmiumStrings.copyPreset,
                  onTap: _copyPreset,
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: SessionGroupButton(
                        icon: Icons.edit_outlined,
                        label: context.l10n.rename,
                        onTap: _renamePreset,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SessionGroupButton(
                        icon: Icons.open_with_rounded,
                        label: OsmiumStrings.editPictureButtons,
                        onTap: () {
                          widget.onEditingChanged(true);
                          widget.onClose();
                        },
                      ),
                    ),
                  ],
                ),
            ],
          ),
          SessionSectionTitle(context.l10n.layout),
          SessionGroup(
            padding: const EdgeInsets.all(8),
            children: [
              if (widget.onSync != null) ...[
                SessionGroupButton(
                  icon: Icons.cloud_sync_outlined,
                  label: context.l10n.touchLayoutsSync,
                  onTap: widget.onSync,
                ),
                const SizedBox(height: 8),
              ],
              if (widget.onImportLocal != null) ...[
                SessionGroupButton(
                  icon: Icons.drive_folder_upload_outlined,
                  label: context.l10n.touchLayoutsOnDevice,
                  onTap: widget.onImportLocal,
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(
                    child: SessionGroupButton(
                      icon: Icons.save_outlined,
                      label: OsmiumStrings.exportConfig,
                      onTap: _exportConfig,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SessionGroupButton(
                      icon: Icons.folder_open_outlined,
                      label: OsmiumStrings.importConfig,
                      onTap: _importConfig,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (_notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _notice!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 11.5,
                  color: OsmiumColors.accentOnGlass,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _choosePreset() async {
    var query = '';
    var loadingPage = false;
    final id = await showMiuixModalSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1B1E26),
      builder: (sheetContext) {
        return SessionDarkTheme(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.72,
            child: StatefulBuilder(
                builder: (context, setSearchState) {
                  Future<void> loadPage(Future<void> Function() load) async {
                    setSearchState(() => loadingPage = true);
                    try {
                      await load();
                      await WidgetsBinding.instance.endOfFrame;
                    } finally {
                      if (context.mounted) setSearchState(() => loadingPage = false);
                    }
                  }

                  final previous = widget.onPreviousCloudPage;
                  final next = widget.onNextCloudPage;
                  final navigationEnabled = !loadingPage && !widget.syncBusy && !widget.editing;
                  final labels = MaterialLocalizations.of(context);
                  final matches = _presets
                      .where(
                        (preset) => preset.name.toLowerCase().contains(query),
                      )
                      .toList();
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      TextField(
                        decoration: InputDecoration(
                          labelText: context.l10n.touchLayoutsSearch,
                          prefixIcon: const Icon(Icons.search_rounded),
                        ),
                        onChanged: (value) => setSearchState(
                          () => query = value.trim().toLowerCase(),
                        ),
                      ),
                      if (previous != null || next != null)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            IconButton(
                              tooltip: labels.previousPageTooltip,
                              onPressed: navigationEnabled && previous != null ? () => loadPage(previous) : null,
                              icon: const Icon(Icons.chevron_left_rounded),
                            ),
                            IconButton(
                              tooltip: labels.nextPageTooltip,
                              onPressed: navigationEnabled && next != null ? () => loadPage(next) : null,
                              icon: const Icon(Icons.chevron_right_rounded),
                            ),
                          ],
                        ),
                      const SizedBox(height: 8),
                      if (matches.isEmpty)
                        ListTile(title: Text(context.l10n.touchLayoutsNone)),
                      for (final builtIn in [true, false])
                        if (matches.any(
                          (preset) => preset.builtIn == builtIn,
                        )) ...[
                          SessionSectionTitle(
                            builtIn
                                ? context.l10n.touchLayoutsBuiltIn
                                : context.l10n.touchLayoutsMy,
                          ),
                          for (final preset in matches.where(
                            (preset) => preset.builtIn == builtIn,
                          ))
                            ListTile(
                              leading: const Icon(Icons.keyboard_alt_outlined),
                              title: Text(
                                preset.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              selected: preset.id == _activeId,
                              trailing: preset.id == _activeId
                                  ? const Icon(Icons.check_rounded)
                                  : null,
                              onTap: loadingPage
                                  ? null
                                  : () => Navigator.pop(sheetContext, preset.id),
                            ),
                        ],
                    ],
                  );
                },
              ),
            ),
          );
        },
      );
    if (id != null && mounted && id != _activeId) await _emit(_presets, id);
  }

  Widget _buildButtonCard(TouchButtonSpec button, bool readOnly) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 10, 6, 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: OsmiumColors.sessionGlassHairline,
          width: 0.75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: OsmiumColors.accentOnGlass.withValues(alpha: 0.16),
                  border: Border.all(
                    color: OsmiumColors.accentOnGlass.withValues(alpha: 0.34),
                    width: 0.75,
                  ),
                ),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Text(
                      button.label,
                      maxLines: 1,
                      style: const TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      button.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      describeTouchButton(button),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              if (!readOnly)
                SessionIconButton(
                  size: 30,
                  iconSize: 17,
                  icon: Icons.drive_file_rename_outline_rounded,
                  tooltip: context.l10n.touchButtonName,
                  onTap: widget.syncBusy ? null : () => _renameButton(button),
                ),
              SessionIconButton(
                size: 30,
                iconSize: 17,
                icon: Icons.delete_outline_rounded,
                onTap: readOnly ? null : () => _removeButton(button.id),
              ),
            ],
          ),
          SessionSliderRow(
            label: OsmiumStrings.size,
            valueText: '${(button.size * 100).round()}%',
            value: button.size.clamp(0.06, 0.34).toDouble(),
            min: 0.06,
            max: 0.34,
            enabled: !readOnly,
            onChanged: (v) => _updateButton(button.copyWith(size: v)),
            onChangeFinished: () => unawaited(_emit(_presets, _activeId)),
          ),
          SessionSliderRow(
            label: OsmiumStrings.opacity,
            valueText: '${(button.opacity * 100).round()}%',
            value: button.opacity.clamp(0.2, 1.0).toDouble(),
            min: 0.2,
            max: 1.0,
            enabled: !readOnly,
            onChanged: (v) => _updateButton(button.copyWith(opacity: v)),
            onChangeFinished: () => unawaited(_emit(_presets, _activeId)),
          ),
        ],
      ),
    );
  }

  Widget _buildDetail(bool isLandscape, EdgeInsets pad) {
    final id = _detailButtonId!;
    TouchButtonSpec? found;
    for (final b in _active.buttons) {
      if (b.id == id) {
        found = b;
        break;
      }
    }
    if (found == null) {
      // The button was removed elsewhere; go back to the main view.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _detailButtonId != null) {
          setState(() => _detailButtonId = null);
        }
      });
      return _buildMain(isLandscape, pad);
    }
    final current = found;

    void apply(TouchButtonSpec next) {
      final presets = _presets
          .map(
            (p) => p.id == _activeId
                ? p.copyWith(
                    buttons: p.buttons
                        .map((b) => b.id == next.id ? next : b)
                        .toList(),
                  )
                : p,
          )
          .toList();
      unawaited(_emit(presets, _activeId));
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(14, isLandscape ? pad.top + 14 : 8, 14, 0),
      child: Column(
        mainAxisSize: isLandscape ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isLandscape) ...[_grabber(), const SizedBox(height: 12)],
          Row(
            children: [
              SessionIconButton(
                size: 30,
                iconSize: 17,
                icon: Icons.arrow_back_rounded,
                onTap: () => setState(() => _detailButtonId = null),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  OsmiumStrings.editButton,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (widget.syncBusy) const MiuixLinearProgressIndicator(height: 3),
          if (widget.syncNotice != null) Text(widget.syncNotice!),
          Text(
            describeTouchButton(current),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 12),
          Container(height: 0.75, color: OsmiumColors.sessionGlassHairline),
          if (isLandscape)
            Expanded(
              child: _buildDetailScroll(current, apply, isLandscape, pad),
            )
          else
            Flexible(
              child: _buildDetailScroll(current, apply, isLandscape, pad),
            ),
        ],
      ),
    );
  }

  Widget _buildDetailScroll(
    TouchButtonSpec current,
    ValueChanged<TouchButtonSpec> apply,
    bool isLandscape,
    EdgeInsets pad,
  ) {
    return SingleChildScrollView(
      padding: EdgeInsets.only(
        top: 10,
        bottom: (isLandscape ? pad.bottom : 0) + 14,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SessionGroup(
            children: [
              SessionGroupButton(
                icon: Icons.drive_file_rename_outline_rounded,
                label: context.l10n.touchButtonName,
                onTap: widget.syncBusy ? null : () => _renameButton(current),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: SessionGroupButton(
                  icon: Icons.keyboard_outlined,
                  label: OsmiumStrings.changeBinding,
                  onTap: () => _changeBinding(current, apply),
                ),
              ),
              if (current.action.canHold)
                SessionToggleRow(
                  label: context.l10n.touchLayoutToggle,
                  value: current.toggle,
                  onChanged: (value) => apply(current.copyWith(toggle: value)),
                ),
              if (current.canAimDrag)
                SessionToggleRow(
                  label: context.l10n.touchLayoutAimDrag,
                  value: current.aimDrag,
                  onChanged: (value) => apply(current.copyWith(aimDrag: value)),
                ),
              if (current.action == TouchButtonAction.joystick) ...[
                SessionToggleRow(
                  label: OsmiumStrings.sprintShift,
                  value: current.sprintShift,
                  onChanged: (v) => apply(current.copyWith(sprintShift: v)),
                ),
                SessionToggleRow(
                  label: OsmiumStrings.stickAsWheel,
                  value: current.stickAsWheel,
                  onChanged: (v) => apply(current.copyWith(stickAsWheel: v)),
                ),
                const SizedBox(height: 6),
              ],
            ],
          ),
          SessionSectionTitle(context.l10n.actionDelete),
          SessionGroup(
            padding: const EdgeInsets.all(8),
            children: [
              SessionGroupButton(
                icon: Icons.delete_outline_rounded,
                label: OsmiumStrings.deleteButton,
                danger: true,
                onTap: () {
                  _removeButton(current.id);
                  setState(() => _detailButtonId = null);
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              OsmiumStrings.dragToReposition,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 11,
                color: Colors.white.withValues(alpha: 0.42),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyPickerSheet extends StatelessWidget {
  const _KeyPickerSheet({this.initialButton});

  final TouchButtonSpec? initialButton;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.68,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(OsmiumStrings.pickKey, style: Theme.of(context).textTheme.titleMedium),
              Expanded(
                child: TouchBindingPalette(
                  initialButton: initialButton,
                  onSelected: (binding) => Navigator.of(context).pop(binding),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
