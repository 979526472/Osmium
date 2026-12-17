import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/constants/osmium_strings.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/permissions/file_permission_service.dart';
import 'package:osmium_mobile/services/storage/touch_layout_store.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

/// Full-screen in-session Control Scheme overlay for instant 1-tap hot-switching
/// of virtual touch key layouts, with Official/Built-in & My Schemes tabs,
/// inline search, JSON import, quick create, and per-scheme Miuix action sheets.
class TouchSchemePickerOverlay extends StatefulWidget {
  const TouchSchemePickerOverlay({
    super.key,
    required this.visible,
    required this.presets,
    required this.activeId,
    required this.enabled,
    required this.onSelectPreset,
    required this.onChanged,
    required this.onOpenEditor,
    required this.onStartEditing,
    required this.onEditNewPreset,
    this.onImportLocal,
    this.onImportCloud,
    required this.onClose,
    this.syncBusy = false,
    this.cloudTotal,
  });

  final bool visible;
  final List<TouchLayoutPreset> presets;
  final String activeId;
  final bool enabled;

  /// One-tap instant hot-switch to [presetId] (also turns key mapping on).
  final ValueChanged<String> onSelectPreset;

  /// Persists preset mutations (create / duplicate / rename / delete / import).
  final Future<bool> Function(
    List<TouchLayoutPreset> presets,
    String activeId, {
    bool? enabled,
    bool? gameMode,
  })
  onChanged;

  /// Opens the detailed [TouchLayoutEditorSheet] for layout editing.
  final VoidCallback onOpenEditor;
  final VoidCallback onStartEditing;
  final VoidCallback onEditNewPreset;
  final VoidCallback? onImportLocal;
  final ValueChanged<bool>? onImportCloud;

  final VoidCallback onClose;
  final bool syncBusy;
  final int? cloudTotal;

  @override
  State<TouchSchemePickerOverlay> createState() =>
      _TouchSchemePickerOverlayState();
}

class _TouchSchemePickerOverlayState extends State<TouchSchemePickerOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  /// 0 = 官方方案 (built-in), 1 = 我的方案 (custom)
  int _tabIndex = 1;
  bool _searching = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 160),
      value: widget.visible ? 1 : 0,
    );
    _pickInitialTab();
  }

  void _pickInitialTab() {
    final active = _findPreset(widget.activeId);
    final hasCustom = widget.presets.any((p) => !p.builtIn);
    if (active != null) {
      _tabIndex = active.builtIn ? 0 : 1;
    } else {
      _tabIndex = hasCustom ? 1 : 0;
    }
  }

  TouchLayoutPreset? _findPreset(String id) {
    for (final p in widget.presets) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  void didUpdateWidget(covariant TouchSchemePickerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (widget.visible) {
        _searching = false;
        _query = '';
        _searchCtrl.clear();
        _pickInitialTab();
        if (OsmiumMotion.reduced(context)) {
          _fade.value = 1;
        } else {
          _fade.forward();
        }
      } else {
        _searchFocus.unfocus();
        if (OsmiumMotion.reduced(context)) {
          _fade.value = 0;
        } else {
          _fade.reverse();
        }
      }
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  int get _customCount =>
      widget.cloudTotal ?? widget.presets.where((p) => !p.builtIn).length;
  int get _presetLimit => widget.cloudTotal == null
      ? TouchLayoutPreset.maxSaved
      : TouchLayoutPreset.maxAccountSaved;

  void _toggleSearch() {
    OsmiumHaptics.selection();
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _query = '';
        _searchCtrl.clear();
        _searchFocus.unfocus();
      }
    });
    if (_searching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  Future<void> _createPreset() async {
    if (widget.syncBusy) return;
    if (_customCount >= _presetLimit) {
      showMiuixToast(context, context.l10n.touchLayoutLimit(_presetLimit));
      return;
    }
    final name = await showMiuixInputDialog(
      context: context,
      title: OsmiumStrings.presetName,
      initialValue:
          '${OsmiumStrings.presetNumberPrefix}${widget.presets.length + 1}',
      hintText: OsmiumStrings.name,
      confirmLabel: OsmiumStrings.confirm,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final preset = TouchLayoutPreset(
      id: TouchLayoutPreset.newId(),
      name: name.trim(),
    );
    final ok = await widget.onChanged(
      [...widget.presets, preset],
      preset.id,
      enabled: true,
    );
    if (ok && mounted) widget.onEditNewPreset();
  }

  Future<void> _chooseImport() async {
    if (widget.syncBusy) return;
    if (widget.onImportCloud == null) return _importConfig();
    final text = context.l10n;
    final choice = await showMiuixModalSheet<int>(
      context: context,
      title: text.importConfig,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MobileListTile(icon: Icons.key_outlined, title: text.layoutCodeImport, onTap: () => Navigator.pop(ctx, 0)),
          MobileListTile(icon: Icons.storefront_outlined, title: text.layoutExchangeMarket, onTap: () => Navigator.pop(ctx, 1)),
          MobileListTile(icon: Icons.folder_outlined, title: text.importDialogTitle, onTap: () => Navigator.pop(ctx, 2)),
        ],
      ),
    );
    if (choice == null || !mounted || !widget.visible || widget.syncBusy) return;
    if (choice == 2) return _importConfig();
    widget.onImportCloud?.call(choice == 1);
  }

  Future<void> _importConfig() async {
    if (widget.syncBusy) return;
    await FilePermissionService.ensureFilePickerAccess();
    if (!mounted || !widget.visible || widget.syncBusy) return;
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: OsmiumStrings.importDialogTitle,
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    final path = result?.files.firstOrNull?.path;
    if (path == null || !mounted) return;
    try {
      final file = File(path);
      if (await file.length() > TouchLayoutStore.maxConfigBytes) {
        if (mounted) showMiuixToast(context, context.l10n.touchLayoutTooLarge);
        return;
      }
      final config = TouchLayoutConfig.decode(await file.readAsString());
      if (!mounted) return;
      final imported = {
        for (final preset in config.presets)
          if (!preset.builtIn) preset.id: preset.duplicate(),
      };
      if (imported.isEmpty) {
        showMiuixToast(context, OsmiumStrings.importFailed);
        return;
      }
      final selected = imported[config.activeId] ?? imported.values.first;
      final ok = await widget.onChanged(
        [...widget.presets, ...imported.values],
        selected.id,
        enabled: true,
        gameMode: config.gameMode,
      );
      if (ok && mounted) {
        setState(() => _tabIndex = 1);
        showMiuixToast(context, OsmiumStrings.importSuccess);
      }
    } catch (_) {
      if (mounted) showMiuixToast(context, OsmiumStrings.importFailed);
    }
  }

  Future<void> _openPresetMenu(TouchLayoutPreset preset) async {
    if (widget.syncBusy) return;
    final l10n = context.l10n;
    OsmiumHaptics.selection();

    final action = await showMiuixModalSheet<String>(
      context: context,
      title: preset.name,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!preset.builtIn) ...[
              MobileListTile(
                icon: Icons.tune_rounded,
                title: l10n.editPictureButtons,
                onTap: () => Navigator.of(ctx).pop('edit'),
              ),
              const MobileDivider(indent: 52),
            ],
            MobileListTile(
              icon: Icons.copy_rounded,
              title: l10n.touchEditorCopyAndEdit,
              onTap: () => Navigator.of(ctx).pop('copy'),
            ),
            if (!preset.builtIn) ...[
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.edit_outlined,
                title: context.l10n.rename,
                onTap: () => Navigator.of(ctx).pop('rename'),
              ),
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.delete_outline_rounded,
                title: context.l10n.actionDelete,
                danger: true,
                onTap: () => Navigator.of(ctx).pop('delete'),
              ),
            ],
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    switch (action) {
      case 'edit':
        final ready = preset.id == widget.activeId && widget.enabled ||
            await widget.onChanged(widget.presets, preset.id, enabled: true);
        if (ready && mounted) {
          widget.onClose();
          widget.onStartEditing();
        }
        break;
      case 'copy':
        if (_customCount >= _presetLimit) {
          showMiuixToast(context, context.l10n.touchLayoutLimit(_presetLimit));
          return;
        }
        final name = await showMiuixInputDialog(
          context: context,
          title: OsmiumStrings.presetName,
          initialValue: context.l10n.copySuffix(preset.name),
          hintText: OsmiumStrings.name,
          confirmLabel: OsmiumStrings.confirm,
        );
        if (name == null || name.trim().isEmpty || !mounted) return;
        final copy = preset.duplicate(name: name.trim());
        final ok = await widget.onChanged(
          [...widget.presets, copy],
          copy.id,
          enabled: true,
        );
        if (ok && mounted) widget.onEditNewPreset();
        break;
      case 'rename':
        final name = await showMiuixInputDialog(
          context: context,
          title: OsmiumStrings.presetName,
          initialValue: preset.name,
          hintText: OsmiumStrings.name,
          confirmLabel: OsmiumStrings.confirm,
        );
        if (name == null || name.trim().isEmpty || !mounted) return;
        await widget.onChanged([
          for (final p in widget.presets)
            p.id == preset.id ? p.copyWith(name: name.trim()) : p,
        ], widget.activeId);
        break;
      case 'delete':
        final confirmed = await showMiuixConfirmDialog(
          context: context,
          title: context.l10n.touchLayoutConfirmDelete,
          message: preset.name,
          confirmLabel: context.l10n.actionDelete,
          destructive: true,
        );
        if (!confirmed || !mounted) return;
        final remaining = widget.presets
            .where((p) => p.id != preset.id)
            .toList();
        final nextActive = preset.id == widget.activeId
            ? remaining.first.id
            : widget.activeId;
        await widget.onChanged(remaining, nextActive);
        break;
    }
  }

  void _hotSwitch(TouchLayoutPreset preset) {
    if (widget.syncBusy) return;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    OsmiumHaptics.confirm();
    widget.onSelectPreset(preset.id);
    showMiuixToast(
      context,
      isZh ? '已切换：${preset.name}' : 'Switched to ${preset.name}',
    );
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pad = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;

    final headerBg = isDark
        ? const Color(0xF5191C24)
        : const Color(0xF7FFFFFF);
    final bodyBg = OsmiumColors.pageBg(isDark).withAlpha(isDark ? 242 : 245);

    final q = _query.trim().toLowerCase();
    final filtered = widget.presets.where((p) {
      if (_searching && q.isNotEmpty) {
        return p.name.toLowerCase().contains(q);
      }
      return _tabIndex == 0 ? p.builtIn : !p.builtIn;
    }).toList();

    return AnimatedBuilder(
      animation: _fade,
      builder: (context, child) {
        final t = _fade.value.clamp(0.0, 1.0);
        if (t <= 0) return const SizedBox.shrink();
        return IgnorePointer(
          ignoring: t < 0.05,
          child: Opacity(opacity: t, child: child),
        );
      },
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          color: bodyBg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Clean white top header matching reference layout
              Container(
                color: headerBg,
                padding: EdgeInsets.fromLTRB(
                  pad.left + (isLandscape ? 28 : 16),
                  pad.top + (isLandscape ? 10 : 12),
                  pad.right + (isLandscape ? 28 : 16),
                  14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Row 1: Close `×` on left + centered bold title "操控方案"
                    SizedBox(
                      height: 40,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: MiuixIconButton(
                              onPressed: widget.onClose,
                              minWidth: 38,
                              minHeight: 38,
                              child: Icon(
                                Icons.close_rounded,
                                size: 24,
                                color: OsmiumColors.textSecondary(isDark),
                              ),
                            ),
                          ),
                          Text(
                            isZh ? '操控方案' : 'Control Schemes',
                            style: TextStyle(
                              fontFamily: OsmiumTheme.fontFamily,
                              fontSize: 18.5,
                              fontWeight: FontWeight.w700,
                              color: OsmiumColors.textPrimary(isDark),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: MiuixIconButton(
                              onPressed: () {
                                widget.onClose();
                                widget.onOpenEditor();
                              },
                              minWidth: 38,
                              minHeight: 38,
                              child: Icon(
                                Icons.tune_rounded,
                                size: 21,
                                color: OsmiumColors.textSecondary(isDark),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Row 2: Left text tabs ("官方方案" | "我的方案") + Right pill buttons ("搜索" / "导入" / "+ 新建")
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _SchemeTextTab(
                              label: isZh ? '官方方案' : 'Built-in',
                              selected: _tabIndex == 0 && !_searching,
                              onTap: () {
                                OsmiumHaptics.selection();
                                setState(() {
                                  _searching = false;
                                  _query = '';
                                  _searchCtrl.clear();
                                  _tabIndex = 0;
                                });
                              },
                            ),
                            const SizedBox(width: 24),
                            _SchemeTextTab(
                              label: isZh ? '我的方案' : 'My Schemes',
                              selected: _tabIndex == 1 && !_searching,
                              onTap: () {
                                OsmiumHaptics.selection();
                                setState(() {
                                  _searching = false;
                                  _query = '';
                                  _searchCtrl.clear();
                                  _tabIndex = 1;
                                });
                              },
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _HeaderPillButton(
                              icon: Icons.search_rounded,
                              label: isZh ? '搜索' : 'Search',
                              primary: false,
                              active: _searching,
                              onTap: _toggleSearch,
                            ),
                            const SizedBox(width: 10),
                            _HeaderPillButton(
                              icon: Icons.download_rounded,
                              label: isZh ? '导入' : 'Import',
                              primary: true,
                              onTap: _chooseImport,
                            ),
                            const SizedBox(width: 10),
                            _HeaderPillButton(
                              icon: Icons.add_rounded,
                              label: isZh ? '新建' : 'New',
                              primary: true,
                              onTap: _createPreset,
                            ),
                          ],
                        ),
                      ],
                    ),

                    if (widget.onImportLocal != null)
                      MobileListTile(
                        icon: Icons.phone_android_rounded,
                        title: context.l10n.touchLayoutsOnDevice,
                        enabled: !widget.syncBusy,
                        onTap: widget.onImportLocal,
                      ),
                    if (_searching) ...[
                      const SizedBox(height: 12),
                      OsmiumTextField(
                        controller: _searchCtrl,
                        focusNode: _searchFocus,
                        hintText: isZh ? '搜索方案名称' : 'Search schemes',
                        cornerRadius: 12,
                        insideMargin: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        onChanged: (v) => setState(() => _query = v),
                        trailingIcon: _query.isNotEmpty
                            ? MiuixIconButton(
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() => _query = '');
                                },
                                minWidth: 32,
                                minHeight: 32,
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                ),
                              )
                            : null,
                      ),
                    ],
                  ],
                ),
              ),

              if (widget.syncBusy)
                const MiuixLinearProgressIndicator(height: 3),

              // 2-column (landscape) / 1-column (portrait) hot-switch grid
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.keyboard_outlined,
                              size: 36,
                              color: OsmiumColors.textMuted(isDark),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              _searching
                                  ? (isZh ? '未找到匹配的方案' : 'No matching schemes')
                                  : (isZh
                                        ? '暂无自定义方案，点击右上角「新建」或「导入」'
                                        : 'No custom schemes yet'),
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 14,
                                color: OsmiumColors.textSecondary(isDark),
                              ),
                            ),
                          ],
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final cols = constraints.maxWidth >= 560 ? 2 : 1;
                          final hPad = isLandscape ? 32.0 : 16.0;
                          return GridView.builder(
                            padding: EdgeInsets.fromLTRB(
                              pad.left + hPad,
                              18,
                              pad.right + hPad,
                              pad.bottom + 24,
                            ),
                            physics: const BouncingScrollPhysics(),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: cols,
                                  crossAxisSpacing: 16,
                                  mainAxisSpacing: 14,
                                  mainAxisExtent: 60,
                                ),
                            itemCount: filtered.length,
                            itemBuilder: (_, index) {
                              final preset = filtered[index];
                              final selected =
                                  widget.enabled &&
                                  preset.id == widget.activeId;
                              return _SchemeCard(
                                preset: preset,
                                selected: selected,
                                onTap: () => _hotSwitch(preset),
                                onMoreTap: () => _openPresetMenu(preset),
                              );
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SchemeTextTab extends StatelessWidget {
  const _SchemeTextTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: OsmiumTheme.fontFamily,
            fontSize: 16.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected
                ? OsmiumColors.brand(isDark)
                : OsmiumColors.textSecondary(isDark),
          ),
        ),
      ),
    );
  }
}

class _HeaderPillButton extends StatelessWidget {
  const _HeaderPillButton({
    required this.icon,
    required this.label,
    required this.primary,
    this.active = false,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool primary;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = primary
        ? OsmiumColors.brandLight
        : (active
              ? OsmiumColors.brand(isDark).withValues(alpha: 0.14)
              : OsmiumColors.pillBg(isDark));
    final fg = primary
        ? OsmiumColors.onBrand
        : (active
              ? OsmiumColors.brand(isDark)
              : OsmiumColors.textPrimary(isDark));

    return MiuixPressable(
      onPressed: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 15),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SchemeCard extends StatelessWidget {
  const _SchemeCard({
    required this.preset,
    required this.selected,
    required this.onTap,
    required this.onMoreTap,
  });

  final TouchLayoutPreset preset;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onMoreTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = OsmiumColors.brand(isDark);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.only(left: 18, right: 6),
        decoration: BoxDecoration(
          color: OsmiumColors.cardBg(isDark),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? brand : Colors.transparent,
            width: 1.6,
          ),
          boxShadow: isDark
              ? null
              : const [
                  BoxShadow(
                    color: Color(0x0B0F172A),
                    blurRadius: 10,
                    offset: Offset(0, 2),
                  ),
                ],
        ),
        child: Row(
          children: [
            Icon(
              Icons.keyboard_rounded,
              size: 21,
              color: selected ? brand : OsmiumColors.textPrimary(isDark),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                preset.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: OsmiumColors.textPrimary(isDark),
                ),
              ),
            ),
            MiuixIconButton(
              onPressed: onMoreTap,
              minWidth: 38,
              minHeight: 38,
              child: Icon(
                Icons.more_vert_rounded,
                size: 20,
                color: OsmiumColors.textSecondary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
