import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/layout_exchange.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/services/storage/touch_layout_store.dart';
import 'package:osmium_mobile/ui/layouts/layout_details_page.dart';
import 'package:osmium_mobile/ui/layouts/layout_game_dialog.dart';
import 'package:osmium_mobile/ui/layouts/layout_submission_form.dart';
import 'package:osmium_mobile/ui/layouts/touch_layout_workspace_page.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

class TouchLayoutExchangePage extends StatefulWidget {
  const TouchLayoutExchangePage({
    super.key,
    required this.account,
    this.scope,
    this.inSession = false,
  });

  final bool inSession;
  final AccountService account;
  final AccountRequestScope? scope;

  @override
  State<TouchLayoutExchangePage> createState() =>
      _TouchLayoutExchangePageState();
}

class _TouchLayoutExchangePageState extends State<TouchLayoutExchangePage> {
  final _store = TouchLayoutStore();
  final _searchInput = TextEditingController();
  LayoutExchangeView? _view;
  final _local = <TouchLayoutPreset>[];
  final _cloud = <TouchLayoutPreset>[];
  final _cloudMembership = <String, TouchLayoutPreset?>{};
  final _items = <LayoutExchangeItem>[];
  Timer? _reviewTimer;
  final _history = <String?>[];
  LayoutGameChoice? _game;
  bool _favoritesOnly = false;
  String _search = '';
  String? _cursor;
  String? _next;
  String? _notice;
  bool _loading = false;
  bool _action = false;
  int _generation = 0;
  int? _cloudRevision;
  (int, int)? _cloudQuota;

  @override
  void initState() {
    super.initState();
    if (widget.inSession) _view = LayoutExchangeView.market;
    _load();
  }

  @override
  void dispose() {
    _reviewTimer?.cancel();
    _searchInput.dispose();
    super.dispose();
  }

  void _resetPage() {
    _items.clear();
    _history.clear();
    _cursor = null;
    _next = null;
  }

  void _select(LayoutExchangeView? view) {
    if (_view == view || _action) return;
    setState(() {
      _view = view;
      _resetPage();
    });
    _load();
  }

  void _rememberPage(int direction, String? cursor, String? next) {
    if (direction > 0) _history.add(_cursor);
    if (direction < 0) _history.removeLast();
    _cursor = cursor;
    _next = next;
  }

  void _watchIcons(int generation) {
    if (_view != LayoutExchangeView.mine ||
        !_items.any((item) => item.status == 'pending')) {
      return;
    }
    _reviewTimer = Timer(const Duration(seconds: 12), () {
      if (!mounted || generation != _generation) return;
      if (_action || ModalRoute.of(context)?.isCurrent != true) {
        _watchIcons(generation);
        return;
      }
      unawaited(_load(silent: true));
    });
  }

  Future<void> _load({int direction = 0, bool silent = false}) async {
    _reviewTimer?.cancel();
    final generation = ++_generation;
    final view = _view;
    final cursor = direction > 0
        ? _next
        : direction < 0
        ? _history.last
        : _cursor;
    if (!silent) {
      setState(() {
        _loading = true;
        _notice = null;
      });
    }
    final scope = widget.scope;
    if (view == null) {
      final local = cursor == null
          ? await _store.load().catchError(
              (_) => (
                presets: defaultTouchLayoutPresets(),
                activeId: defaultTouchLayoutId,
                enabled: false,
                gameMode: false,
              ),
            )
          : null;
      if (!mounted || generation != _generation) return;
      if (local != null) {
        setState(() {
          _local
            ..clear()
            ..addAll(local.presets);
        });
      }
      if (scope == null) {
        setState(() => _loading = false);
        return;
      }
      final response = await widget.account.fetchTouchLayouts(scope, cursor: cursor);
      if (!mounted || generation != _generation) return;
      final data = response.data;
      setState(() {
        _loading = false;
        if (data == null) {
          _cloudQuota = null;
          _cloudMembership.clear();
          _notice = layoutExchangeError(context, response);
          return;
        }
        if (cursor != null) _local.clear();
        if (_cloudRevision != data.revision || data.degraded) _cloudMembership.clear();
        _cloudRevision = data.revision;
        _cloudQuota = (
          data.total,
          data.paged ? TouchLayoutPreset.maxAccountSaved : TouchLayoutPreset.maxSaved,
        );
        _cloud
          ..clear()
          ..addAll(data.presets);
        for (final preset in _cloud) {
          _cloudMembership[preset.id] = preset;
        }
        if (cursor == null && data.total == data.presets.length) {
          for (final preset in _local) {
            _cloudMembership.putIfAbsent(preset.id, () => null);
          }
        }
        _rememberPage(direction, cursor, data.nextCursor);
      });
      if (data != null && cursor == null && !data.degraded) {
        unawaited(_checkCloudMembership(scope, data.revision, generation));
      }
      return;
    }
    if (scope == null) {
      setState(() => _loading = false);
      return;
    }
    final response = await widget.account.fetchLayoutExchange(
      scope,
      view,
      cursor: cursor,
      search: view == LayoutExchangeView.market ? _search : null,
      game: view == LayoutExchangeView.market ? _game?.id : null,
      favoritesOnly: view == LayoutExchangeView.market && _favoritesOnly,
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      _loading = false;
      final data = response.data;
      if (data == null) {
        _notice = layoutExchangeError(context, response);
        return;
      }
      _items
        ..clear()
        ..addAll(
          view == LayoutExchangeView.market && _favoritesOnly
              ? data.items.where((item) => item.engagement.favorite)
              : data.items,
        );
      _rememberPage(direction, cursor, data.next);
    });
    if (response.data != null) _watchIcons(generation);
  }

  void _searchMarket() {
    if (_view != LayoutExchangeView.market || _action) return;
    setState(() {
      _search = _searchInput.text.trim();
      _resetPage();
    });
    _load();
  }

  Future<void> _chooseGame() async {
    final scope = widget.scope;
    if (scope == null) return;
    final game = await showMiuixModalDialog<LayoutGameChoice>(
      context: context,
      title: context.l10n.layoutExchangeGameFilter,
      contentBuilder: (_) =>
          LayoutGameDialog(account: widget.account, scope: scope),
    );
    if (game == null || !mounted) return;
    _game = game.id.isEmpty ? null : game;
    _searchMarket();
  }

  void _toggleFavorites() {
    if (_action) return;
    setState(() {
      _favoritesOnly = !_favoritesOnly;
      _resetPage();
    });
    _load();
  }

  Future<void> _submit(
    TouchLayoutPreset preset, {
    required bool market,
  }) async {
    final scope = widget.scope;
    if (scope == null) return;
    setState(() => _action = true);
    try {
      final form = LayoutSubmissionForm(
        account: widget.account,
        scope: scope,
        preset: preset,
        market: market,
        source: preset.builtIn ? null : preset.id,
      );
      final message = market
          ? await Navigator.of(context).push<String>(
              MaterialPageRoute(builder: (_) => form),
            )
          : await showMiuixModalDialog<String>(
              context: context,
              title: context.l10n.layoutExchangeShare,
              contentBuilder: (_) => form,
            );
      if (mounted && message != null) setState(() => _notice = message);
    } finally {
      if (mounted) setState(() => _action = false);
    }
  }

  Future<void> _openItem(LayoutExchangeView view, LayoutExchangeItem item) async {
    final scope = widget.scope;
    if (scope == null || _loading || _action) return;
    setState(() => _action = true);
    try {
      String? importedId;
      var changed = false;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => LayoutDetailsPage(
            account: widget.account,
            scope: scope,
            view: view,
            summary: item,
            onChanged: () => changed = true,
            onImported: widget.inSession ? (id) => importedId = id : null,
            onEditCopy: (preset) => _openWorkspace(preset, copy: true),
          ),
        ),
      );
      if (mounted && importedId != null) {
        Navigator.pop(context, importedId);
      } else if (mounted && changed) {
        _resetPage();
        await _load();
      }
    } finally {
      if (mounted) setState(() => _action = false);
    }
  }

  TouchLayoutPreset? _cloudPreset(String id) =>
      _cloudMembership[id] ?? _cloud.where((preset) => preset.id == id).firstOrNull;

  bool _canChangeCloudMembership(TouchLayoutPreset preset) =>
      !preset.builtIn &&
      widget.scope != null &&
      _cloudQuota != null &&
      (_cloudPreset(preset.id) != null ||
          _cloudMembership.containsKey(preset.id));

  Future<void> _checkCloudMembership(
    AccountRequestScope scope,
    int revision,
    int generation,
  ) async {
    final missing = _local
        .where((preset) => !preset.builtIn && !_cloudMembership.containsKey(preset.id))
        .map((preset) => preset.id)
        .toList();
    for (var start = 0; start < missing.length; start += 4) {
      final results = await Future.wait(
        missing.skip(start).take(4).map((id) async {
          final result = await widget.account.fetchTouchLayoutVersion(scope, id);
          return (id, result.data);
        }),
      );
      if (!mounted || generation != _generation || revision != _cloudRevision) return;
      setState(() {
        for (final (id, snapshot) in results) {
          if (snapshot?.revision == revision) _cloudMembership[id] = snapshot!.preset;
        }
      });
    }
  }

  String _cloudStatus(TouchLayoutPreset preset, AppLocalizations l10n) {
    if (preset.builtIn) return l10n.layoutWorkshopBuiltIn;
    if (_cloudQuota != null && _cloudPreset(preset.id) != null) {
      return l10n.layoutWorkshopOnCloud;
    }
    if (widget.scope == null || _cloudMembership.containsKey(preset.id)) {
      return l10n.layoutWorkshopLocalOnly;
    }
    return l10n.layoutWorkshopCloudStatusUnknown;
  }

  Widget _cloudActionButton(TouchLayoutPreset preset) {
    final l10n = context.l10n;
    final onCloud = _cloudPreset(preset.id) != null;
    return Tooltip(
      message: onCloud
          ? l10n.layoutWorkshopRemoveFromCloud
          : l10n.layoutWorkshopUploadToCloud,
      child: MiuixIconButton(
        minWidth: 44,
        minHeight: 44,
        onPressed: _action || _loading
            ? null
            : () => _setPresetOnCloud(preset, onCloud: !onCloud),
        child: Icon(
          onCloud ? Icons.cloud_off_outlined : Icons.cloud_upload_outlined,
        ),
      ),
    );
  }

  Future<void> _openWorkspace(TouchLayoutPreset? preset, {bool copy = false}) async {
    if (preset?.builtIn == true && !copy) return;
    final l10n = context.l10n;
    final original = preset == null || copy ? null : _cloudPreset(preset.id);
    final revision = _cloudRevision;
    final suggestedName = preset == null ? l10n.newPreset : l10n.copySuffix(preset.name);
    final draft = preset == null
        ? TouchLayoutPreset(id: TouchLayoutPreset.newId(), name: suggestedName)
        : copy
        ? preset.duplicate(name: suggestedName.length <= TouchLayoutPreset.maxNameLength
              ? suggestedName
              : preset.name)
        : preset;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TouchLayoutWorkspacePage(
          initial: draft,
          onSave: (updated) async {
            if (utf8.encode(jsonEncode(updated.toJson())).length > TouchLayoutPreset.maxBytes) {
              return l10n.touchLayoutTooLarge;
            }
            return original == null
                ? _saveLocalPreset(updated, l10n)
                : _changeCloudPreset(original, revision, updated, l10n);
          },
        ),
      ),
    );
    if (!mounted || saved != true) return;
    if (original != null) {
      _resetPage();
      await _load();
    } else {
      final local = await _store.load();
      if (!mounted) return;
      setState(() {
        if (preset == null || copy) _cloudMembership[draft.id] = null;
        _local
          ..clear()
          ..addAll(local.presets);
      });
    }
    if (mounted) showMiuixToast(context, l10n.touchLayoutSaved);
  }

  Future<String?> _saveLocalPreset(
    TouchLayoutPreset preset,
    AppLocalizations l10n, {
    bool keepExisting = false,
  }) async {
    final local = await _store.load(refresh: keepExisting);
    final presets = [...local.presets];
    final index = presets.indexWhere((item) => item.id == preset.id);
    if (keepExisting && index >= 0) return null;
    if (index == -1 && presets.where((item) => !item.builtIn).length >= TouchLayoutPreset.maxSaved) {
      return l10n.touchLayoutLimit(TouchLayoutPreset.maxSaved);
    }
    if (index < 0) {
      presets.add(preset);
    } else {
      presets[index] = preset;
    }
    await _store.save(presets, local.activeId, enabled: local.enabled, gameMode: local.gameMode);
    return null;
  }

  Future<void> _renameSavedPreset(TouchLayoutPreset preset) async {
    if (preset.builtIn || _action) return;
    final l10n = context.l10n;
    setState(() => _action = true);
    try {
      final name = await showMiuixInputDialog(
        context: context,
        title: l10n.rename,
        initialValue: preset.name,
        confirmLabel: l10n.actionApply,
        validator: (name) =>
            name.isEmpty || name.length > TouchLayoutPreset.maxNameLength
            ? l10n.touchEditorNameLength(TouchLayoutPreset.maxNameLength)
            : null,
      );
      if (!mounted || name == null || name == preset.name) return;
      final original = _cloudPreset(preset.id);
      final updated = (original ?? preset).copyWith(name: name);
      if (utf8.encode(jsonEncode(updated.toJson())).length >
          TouchLayoutPreset.maxBytes) {
        showMiuixToast(context, l10n.touchLayoutTooLarge);
        return;
      }
      final error = original == null
          ? await _saveLocalPreset(updated, l10n)
          : await _changeCloudPreset(original, _cloudRevision, updated, l10n);
      if (!mounted) return;
      if (error == null) await _load();
      if (mounted) showMiuixToast(context, error ?? l10n.touchLayoutSaved);
    } catch (_) {
      if (mounted) showMiuixToast(context, l10n.touchLayoutsSaveFailed);
    } finally {
      if (mounted) setState(() => _action = false);
    }
  }

  Future<String?> _changeCloudPreset(
    TouchLayoutPreset? original,
    int? revision,
    TouchLayoutPreset? replacement,
    AppLocalizations l10n, {
    bool keepLocalCopy = false,
  }) async {
    final scope = widget.scope;
    if (scope == null || revision == null) return l10n.touchLayoutsOffline;
    final id = replacement?.id ?? original!.id;
    final upserts = [?replacement];
    final removes = [if (replacement == null) id];
    final account = widget.account;
    var result = await account.saveTouchLayoutChanges(
      scope, revision, upserts, removes,
    );
    if (mounted &&
        original != null &&
        result.code == OsmiumErrorCode.concurrentOperation) {
      final latest = await account.fetchTouchLayoutVersion(scope, id);
      final snapshot = latest.data;
      final current = snapshot?.preset;
      if (mounted && latest.ok && snapshot != null && current != null &&
          jsonEncode(current.toJson()) == jsonEncode(original.toJson())) {
        result = await account.saveTouchLayoutChanges(scope, snapshot.revision, upserts, removes);
      }
    }
    final saved = result.data;
    if (!result.ok || saved == null) {
      if (result.code == OsmiumErrorCode.concurrentOperation && mounted) await _load();
      return switch (result.code) {
        OsmiumErrorCode.layoutButtonTextRejected => l10n.touchButtonTextRejected,
        OsmiumErrorCode.concurrentOperation => l10n.touchLayoutsConflict,
        OsmiumErrorCode.touchLayoutLimitExceeded => l10n.touchLayoutLimit(
          _cloudQuota?.$2 ?? TouchLayoutPreset.maxAccountSaved,
        ),
        OsmiumErrorCode.payloadTooLarge => l10n.touchLayoutTooLarge,
        _ => l10n.touchLayoutsSaveFailed,
      };
    }
    await _store.changeExistingPreset(
      id,
      replacement,
      accountScope: TouchLayoutStore.accountStorageScope(scope.baseUrl, scope.userId),
    );
    if (!keepLocalCopy && _local.any((preset) => preset.id == id)) {
      await _store.changeExistingPreset(id, replacement);
    }
    if (mounted) {
      setState(() {
        _cloudRevision = saved.revision;
        if (saved.total case final total?) {
          if (_cloudQuota case (_, final limit)) _cloudQuota = (total, limit);
        }
        _cloudMembership[id] = replacement;
        _cloud.removeWhere((preset) => preset.id == id);
        if (!keepLocalCopy) _local.removeWhere((preset) => preset.id == id);
        if (replacement != null) _cloud.insert(0, replacement);
      });
    }
    return null;
  }

  Future<void> _setPresetOnCloud(
    TouchLayoutPreset preset, {
    required bool onCloud,
  }) async {
    if (_action || _loading || !_canChangeCloudMembership(preset)) return;
    final original = _cloudPreset(preset.id);
    if (onCloud == (original != null)) return;
    final revision = _cloudRevision;
    final l10n = context.l10n;
    setState(() {
      _action = true;
      _notice = null;
    });
    try {
      if (original != null) {
        final confirmed = await showMiuixConfirmDialog(
          context: context,
          title: l10n.layoutWorkshopRemoveFromCloud,
          message: '${original.name}\n${l10n.layoutWorkshopRemoveFromCloudHint}',
          confirmLabel: l10n.layoutWorkshopRemoveFromCloud,
          destructive: true,
        );
        if (!confirmed || !mounted) return;
        final localError = await _saveLocalPreset(
          original,
          l10n,
          keepExisting: true,
        );
        if (!mounted) return;
        if (localError != null) {
          setState(() => _notice = localError);
          return;
        }
      }
      final error = await _changeCloudPreset(
        original,
        revision,
        onCloud ? preset : null,
        l10n,
        keepLocalCopy: true,
      );
      if (!mounted) return;
      if (error != null) {
        setState(() => _notice = error);
        return;
      }
      _resetPage();
      await _load();
      if (mounted) {
        showMiuixToast(
          context,
          onCloud ? l10n.layoutWorkshopOnCloud : l10n.layoutWorkshopRemovedFromCloud,
        );
      }
    } catch (_) {
      if (mounted) setState(() => _notice = l10n.touchLayoutsSaveFailed);
    } finally {
      if (mounted) setState(() => _action = false);
    }
  }

  Future<void> _deleteSavedPreset(TouchLayoutPreset preset) async {
    if (preset.builtIn || _loading || _action) return;
    final original = _cloudPreset(preset.id);
    final revision = _cloudRevision;
    final l10n = context.l10n;
    final confirmed = await showMiuixConfirmDialog(
      context: context,
      title: l10n.touchLayoutConfirmDelete,
      message: preset.name,
      confirmLabel: l10n.actionDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _action = true);
    try {
      if (original == null) {
        await _store.changeExistingPreset(preset.id, null);
        if (mounted) setState(() => _local.removeWhere((item) => item.id == preset.id));
      } else {
        final error = await _changeCloudPreset(original, revision, null, l10n);
        if (!mounted) return;
        if (error != null) {
          setState(() => _notice = error);
          return;
        }
        _resetPage();
        await _load();
      }
      if (mounted) showMiuixToast(context, l10n.touchLayoutDeleted);
    } catch (_) {
      if (mounted) setState(() => _notice = l10n.touchLayoutsSaveFailed);
    } finally {
      if (mounted) setState(() => _action = false);
    }
  }

  Future<void> _openPresetActions(TouchLayoutPreset preset) async {
    if (_action || _loading) return;
    OsmiumHaptics.selection();
    final l10n = context.l10n;
    final canEdit = !preset.builtIn;
    final canShare = widget.scope != null && preset.buttons.isNotEmpty;
    final onCloud = _cloudPreset(preset.id) != null;
    final action = await showMiuixModalSheet<_PresetAction>(
      context: context,
      title: preset.name,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canEdit) ...[
              MobileListTile(
                icon: Icons.edit_outlined,
                title: l10n.editPictureButtons,
                onTap: () => Navigator.of(ctx).pop(_PresetAction.edit),
              ),
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.drive_file_rename_outline,
                title: l10n.rename,
                onTap: () => Navigator.of(ctx).pop(_PresetAction.rename),
              ),
              const MobileDivider(indent: 52),
            ],
            MobileListTile(
              icon: Icons.copy_outlined,
              title: l10n.touchEditorCopyAndEdit,
              onTap: () => Navigator.of(ctx).pop(_PresetAction.editCopy),
            ),
            if (_canChangeCloudMembership(preset)) ...[
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: onCloud
                    ? Icons.cloud_off_outlined
                    : Icons.cloud_upload_outlined,
                title: onCloud
                    ? l10n.layoutWorkshopRemoveFromCloud
                    : l10n.layoutWorkshopUploadToCloud,
                onTap: () =>
                    Navigator.of(ctx).pop(_PresetAction.changeCloudMembership),
              ),
            ],
            if (canShare) ...[
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.share_outlined,
                title: l10n.layoutExchangeShare,
                onTap: () => Navigator.of(ctx).pop(_PresetAction.share),
              ),
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.storefront_outlined,
                title: l10n.layoutExchangePublish,
                onTap: () => Navigator.of(ctx).pop(_PresetAction.publish),
              ),
            ],
            if (canEdit) ...[
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.delete_outline_rounded,
                title: l10n.actionDelete,
                danger: true,
                onTap: () => Navigator.of(ctx).pop(_PresetAction.delete),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _PresetAction.edit:
        await _openWorkspace(preset);
      case _PresetAction.editCopy:
        await _openWorkspace(preset, copy: true);
      case _PresetAction.rename:
        await _renameSavedPreset(preset);
      case _PresetAction.changeCloudMembership:
        await _setPresetOnCloud(preset, onCloud: !onCloud);
      case _PresetAction.delete:
        await _deleteSavedPreset(preset);
      case _PresetAction.share:
      case _PresetAction.publish:
        await _submit(preset, market: action == _PresetAction.publish);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final view = _view;
    final ownPresets = {
      for (final preset in _local) preset.id: _cloudMembership[preset.id] ?? preset,
      for (final preset in _cloud) preset.id: preset,
    }.values.toList();

    const tabViews = <LayoutExchangeView?>[
      null,
      LayoutExchangeView.inbox,
      LayoutExchangeView.market,
      LayoutExchangeView.mine,
    ];
    final tabLabels = <String>[
      l10n.touchLayoutsMy,
      l10n.layoutExchangeInbox,
      l10n.layoutExchangeMarket,
      l10n.layoutExchangeMine,
    ];
    final selectedTabIndex = tabViews.indexOf(view).clamp(0, tabViews.length - 1);

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(
            title: l10n.layoutExchangeTitle,
            trailing: MiuixIconButton(
              onPressed: _loading || _action ? null : () => _load(),
              minWidth: 38,
              minHeight: 38,
              child: Icon(
                Icons.refresh_rounded,
                size: 22,
                color: OsmiumColors.textPrimary(isDark),
              ),
            ),
          ),
          if (widget.scope != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: MiuixTabRowWithContour(
                tabs: tabLabels,
                selectedTabIndex: selectedTabIndex,
                onTabSelected: (index) {
                  if (_action) return;
                  OsmiumHaptics.selection();
                  _select(tabViews[index]);
                },
                minWidth: 72,
                maxWidth: 112,
                colors: MiuixTabRowColors(
                  backgroundColor: OsmiumColors.pillBg(isDark),
                  contentColor: OsmiumColors.textSecondary(isDark),
                  selectedBackgroundColor: OsmiumColors.cardBg(isDark),
                  selectedContentColor: OsmiumColors.brand(isDark),
                ),
              ),
            ),
          if (view == LayoutExchangeView.market)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: OsmiumTextField(
                      controller: _searchInput,
                      hintText: l10n.layoutExchangeSearch,
                      cornerRadius: 12,
                      insideMargin: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _searchMarket(),
                      trailingIcon: MiuixIconButton(
                        onPressed: _action ? null : _searchMarket,
                        minWidth: 34,
                        minHeight: 34,
                        child: Icon(
                          Icons.search_rounded,
                          size: 19,
                          color: OsmiumColors.textSecondary(isDark),
                        ),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 132),
                    child: MiuixButton(
                      enabled: !_action,
                      onPressed: _action ? null : _chooseGame,
                      cornerRadius: 12,
                      minHeight: 44,
                      insideMargin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Text(
                        _game?.name ?? l10n.layoutExchangeGameFilter,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (view == LayoutExchangeView.market)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: MobilePillButton(
                  label: l10n.layoutExchangeFavoritesOnly,
                  active: _favoritesOnly,
                  icon: _favoritesOnly ? Icons.bookmark : Icons.bookmark_outline,
                  onTap: _toggleFavorites,
                ),
              ),
            ),
          if (_loading || _action)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: MiuixLinearProgressIndicator(height: 3),
            ),
          if (_notice case final notice?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: MobileCard(
                radius: 12,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Text(
                  notice,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 13.5,
                    color: OsmiumColors.textSecondary(isDark),
                  ),
                ),
              ),
            ),
          Expanded(
            child: MobilePullToRefresh(
              onRefresh: () async {
                if (!_action) await _load();
              },
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  6,
                  16,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                physics: MobilePullToRefresh.physics,
                children: [
                  if (view == null) ...[
                    if (widget.scope case final scope?) ...[
                      MobileCard(
                        radius: 14,
                        child: MobileListTile(
                          icon: Icons.key_outlined,
                          title: l10n.layoutCodeImport,
                          enabled: !_action && !_loading,
                          onTap: () async {
                            setState(() => _action = true);
                            try {
                              final id = await importPrivateLayout(context, widget.account, scope);
                              if (!mounted || !context.mounted || id == null) return;
                              if (widget.inSession) {
                                Navigator.pop(context, id);
                                return;
                              }
                              showMiuixToast(context, l10n.layoutExchangeImported);
                              _resetPage();
                              await _load();
                            } finally {
                              if (mounted) setState(() => _action = false);
                            }
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    MobileCard(
                      radius: 14,
                      child: MobileListTile(
                        icon: Icons.cloud_outlined,
                        title: l10n.layoutWorkshopCloudQuota,
                        subtitle: switch (_cloudQuota) {
                          (final used, final limit) =>
                            l10n.layoutWorkshopCloudUsage(used, limit, limit - used),
                          null when widget.scope == null => l10n.layoutWorkshopQuotaSignIn,
                          null when _loading => l10n.layoutWorkshopQuotaLoading,
                          null => l10n.layoutWorkshopQuotaUnavailable,
                        },
                        showChevron: false,
                      ),
                    ),
                    const SizedBox(height: 10),
                    MobileCard(
                      radius: 14,
                      child: MobileListTile(
                        icon: Icons.add_rounded,
                        title: l10n.touchEditorBlank,
                        enabled: !_action && !_loading,
                        onTap: () => _openWorkspace(null),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (!_loading &&
                      (view == null ? ownPresets.isEmpty : _items.isEmpty))
                    MobileCard(
                      radius: 14,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 38,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.keyboard_outlined,
                            size: 32,
                            color: OsmiumColors.textMuted(isDark),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            l10n.touchLayoutsNone,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: OsmiumTheme.fontFamily,
                              fontSize: 14,
                              color: OsmiumColors.textSecondary(isDark),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (view == null && ownPresets.isNotEmpty)
                    MobileCard(
                      radius: 14,
                      child: Column(
                        children: [
                          for (final (i, preset) in ownPresets.indexed) ...[
                            if (i > 0) const MobileDivider(indent: 52),
                            MobileListTile(
                              icon: Icons.keyboard_outlined,
                              title: preset.name,
                              subtitle: _cloudStatus(preset, l10n),
                              enabled: !_action && !_loading,
                              showChevron: false,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_canChangeCloudMembership(preset))
                                    _cloudActionButton(preset),
                                  Icon(
                                    Icons.more_horiz_rounded,
                                    size: 20,
                                    color: OsmiumColors.textSecondary(isDark),
                                  ),
                                ],
                              ),
                              onTap: () => _openPresetActions(preset),
                            ),
                          ],
                        ],
                      ),
                    )
                  else if (view != null && _items.isNotEmpty)
                    MobileCard(
                      radius: 14,
                      child: Column(
                        children: [
                          for (var i = 0; i < _items.length; i++) ...[
                            if (i > 0) const MobileDivider(indent: 52),
                            MobileListTile(
                              leading: view == LayoutExchangeView.market
                                  ? LayoutPublisherAvatar(
                                      publisher: _items[i].publisher,
                                    )
                                  : null,
                              icon: view == LayoutExchangeView.inbox
                                  ? Icons.mail_outline_rounded
                                  : Icons.keyboard_outlined,
                              title: _items[i].name,
                              subtitle: view == LayoutExchangeView.mine
                                  ? layoutPublicationStatus(l10n, _items[i].status)
                                  : view == LayoutExchangeView.market
                                  ? [
                                      _items[i].publisher?.username ??
                                          l10n.osmiumUser,
                                      _items[i].game,
                                      l10n.layoutExchangeEngagement(
                                        _items[i].uses,
                                        _items[i].shares,
                                      ),
                                    ].whereType<String>().join(' - ')
                                  : (_items[i].description.isEmpty
                                        ? null
                                        : _items[i].description),
                              enabled: !_action && !_loading,
                              onTap: () => _openItem(view, _items[i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  if (_next != null || _history.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        MiuixTextButton(
                          l10n.layoutExchangePrevious,
                          enabled: !(_loading || _action || _history.isEmpty),
                          onPressed: _loading || _action || _history.isEmpty
                              ? null
                              : () => _load(direction: -1),
                          minHeight: 38,
                        ),
                        const SizedBox(width: 12),
                        MiuixTextButton(
                          l10n.layoutExchangeMore,
                          enabled: !(_loading || _action || _next == null),
                          onPressed: _loading || _action || _next == null
                              ? null
                              : () => _load(direction: 1),
                          minHeight: 38,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _PresetAction {
  edit,
  editCopy,
  rename,
  changeCloudMembership,
  share,
  publish,
  delete,
}
