import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_key_overlay.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_layout_toolbar.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';

enum _WorkspaceAction { rename, back }

class TouchLayoutWorkspacePage extends StatefulWidget {
  const TouchLayoutWorkspacePage({
    super.key,
    required this.initial,
    required this.lockLandscape,
    required this.onSave,
  });

  final TouchLayoutPreset initial;
  final bool lockLandscape;
  final Future<String?> Function(TouchLayoutPreset) onSave;

  @override
  State<TouchLayoutWorkspacePage> createState() =>
      _TouchLayoutWorkspacePageState();
}

class _TouchLayoutWorkspacePageState extends State<TouchLayoutWorkspacePage> {
  final _platformBridge = PlatformBridge();
  late TouchLayoutPreset _draft = widget.initial;
  String? _selectedId;
  bool _saving = false;
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    if (widget.lockLandscape) unawaited(_platformBridge.setOrientationLock(2));
  }

  @override
  void dispose() {
    if (widget.lockLandscape) unawaited(_platformBridge.setOrientationLock(0));
    super.dispose();
  }

  bool get _dirty =>
      _draft.name != widget.initial.name ||
      !listEquals(_draft.buttons, widget.initial.buttons);

  Future<void> _confirmExit() async {
    if (_saving || _confirming) return;
    _confirming = true;
    try {
      final discard = await showMiuixConfirmDialog(
        context: context,
        title: context.l10n.touchEditorDiscard,
        confirmLabel: context.l10n.touchEditorDiscardAction,
        destructive: true,
      );
      if (mounted && discard) Navigator.of(context).pop();
    } finally {
      _confirming = false;
    }
  }

  Future<void> _rename() async {
    final l10n = context.l10n;
    final name = await showMiuixInputDialog(
      context: context,
      title: l10n.presetName,
      initialValue: _draft.name,
      confirmLabel: l10n.actionApply,
      validator: (name) =>
          name.isEmpty || name.length > TouchLayoutPreset.maxNameLength
          ? l10n.touchEditorNameLength(TouchLayoutPreset.maxNameLength)
          : null,
    );
    if (mounted && name != null) {
      setState(() => _draft = _draft.copyWith(name: name));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    String? message;
    try {
      message = await widget.onSave(_draft);
    } catch (_) {
      if (mounted) message = context.l10n.touchLayoutsSaveFailed;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    if (message != null) {
      showMiuixToast(context, message);
      return;
    }
    Navigator.of(context).pop(true);
  }

  void _select(String? id) => setState(() => _selectedId = id);

  Widget _workspaceMenu() {
    final l10n = context.l10n;
    return PopupMenuButton<_WorkspaceAction>(
      tooltip: l10n.more,
      enabled: !_saving,
      onSelected: (action) {
        if (!mounted || _saving) return;
        switch (action) {
          case _WorkspaceAction.rename:
            unawaited(_rename());
          case _WorkspaceAction.back:
            unawaited(Navigator.of(context).maybePop());
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem<_WorkspaceAction>(
          enabled: false,
          child: Text(_draft.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _WorkspaceAction.rename,
          child: Row(
            children: [
              const Icon(Icons.edit_outlined, size: 20),
              const SizedBox(width: 12),
              Text(l10n.touchRenamePreset),
            ],
          ),
        ),
        PopupMenuItem(
          value: _WorkspaceAction.back,
          child: Row(
            children: [
              const Icon(Icons.arrow_back_rounded, size: 20),
              const SizedBox(width: 12),
              Text(l10n.back),
            ],
          ),
        ),
      ],
      child: const SizedBox.square(
        dimension: 32,
        child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 20),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _dirty) unawaited(_confirmExit());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              AbsorbPointer(
                absorbing: _saving,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _select(null),
                    ),
                    TouchKeyOverlay.preview(
                      buttons: _draft.buttons,
                      selectedButtonId: _selectedId,
                      onEditButton: (button) => _select(button.id),
                      onButtonsChanged: (buttons) => setState(() {
                        _draft = _draft.copyWith(buttons: buttons);
                      }),
                    ),
                  ],
                ),
              ),
              TouchLayoutToolbar(
                workspaceMenu: _workspaceMenu(),
                buttons: _draft.buttons,
                selectedId: _selectedId,
                onSelect: _select,
                onChanged: (buttons) => setState(() {
                  _draft = _draft.copyWith(buttons: buttons);
                }),
                onSave: _save,
                busy: _saving,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
