import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/session/widgets/session_panel_widgets.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_binding_palette.dart';

class TouchLayoutToolbar extends StatefulWidget {
  const TouchLayoutToolbar({
    super.key,
    required this.buttons,
    required this.selectedId,
    required this.onSelect,
    required this.onChanged,
    required this.onSave,
    this.workspaceMenu,
    this.busy = false,
  });

  final List<TouchButtonSpec> buttons;
  final String? selectedId;
  final ValueChanged<String?> onSelect;
  final ValueChanged<List<TouchButtonSpec>> onChanged;
  final VoidCallback onSave;
  final Widget? workspaceMenu;
  final bool busy;

  @override
  State<TouchLayoutToolbar> createState() => _TouchLayoutToolbarState();
}

class _TouchLayoutToolbarState extends State<TouchLayoutToolbar> {
  static const double _ballDiameter = 48;
  static const double _headerHeight = 50;
  static const double _panelInset = 10;
  Offset? _panelPosition;
  Offset? _ballDragPosition;
  double _dockHeightFraction = 0.5;
  bool _dockedRight = false;
  bool _expanded = true;
  bool _changingBinding = false;

  TouchButtonSpec? get _selection => widget.buttons
      .where((button) => button.id == widget.selectedId)
      .firstOrNull;

  @override
  void didUpdateWidget(covariant TouchLayoutToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedId != widget.selectedId) {
      _changingBinding = false;
    }
  }

  Offset _placement() {
    for (var index = 0; index < 24; index++) {
      final point = Offset(
        0.15 + (index % 6) * 0.14,
        0.24 + (index ~/ 6) * 0.18,
      );
      if (!widget.buttons.any(
        (button) =>
            (Offset(button.x, button.y) - point).distance <
            button.size / 2 + 0.04,
      )) {
        return point;
      }
    }
    return const Offset(0.5, 0.5);
  }

  void _add(TouchBinding binding) {
    if (widget.buttons.length >= TouchLayoutPreset.maxButtons) return;
    final position = _placement();
    final button = binding.applyTo(
      TouchButtonSpec(
        id: 'button-${DateTime.now().microsecondsSinceEpoch}',
        label: '',
        action: binding.action,
        x: position.dx,
        y: position.dy,
        size: binding.action == TouchButtonAction.joystick ? 0.24 : 0.13,
      ),
    );
    widget.onChanged([...widget.buttons, button]);
    widget.onSelect(button.id);
  }

  void _update(TouchButtonSpec updated) {
    widget.onChanged([
      for (final button in widget.buttons)
        if (button.id == updated.id) updated else button,
    ]);
  }

  Future<void> _renameButton(TouchButtonSpec button) async {
    final name = await showTouchButtonNameDialog(context, button);
    if (!mounted || name == null || widget.busy) return;
    final current = _selection;
    if (current == null || current.id != button.id || current.label == name) {
      return;
    }
    _update(current.copyWith(label: name));
  }

  void _dockBall(Offset center, Size area) {
    final verticalTravel = area.height - _ballDiameter;
    _dockedRight = center.dx >= area.width / 2;
    _dockHeightFraction = verticalTravel > 0
        ? ((center.dy - _ballDiameter / 2) / verticalTravel).clamp(0.0, 1.0)
        : 0.5;
    _ballDragPosition = null;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      minimum: const EdgeInsets.symmetric(vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final area = constraints.biggest;
          if (area.shortestSide < _ballDiameter) {
            return const SizedBox.shrink();
          }

          final canFitPanel = area.width >= 180 && area.height >= 112;
          final panelSize = Size(
            math.min(area.width - 2 * _panelInset, 354),
            math.min(area.height, 306),
          );
          final showPanel = _expanded && canFitPanel;
          final right = area.width - _panelInset - panelSize.width;
          final bottom = area.height - panelSize.height;
          Offset clampPanel(Offset offset) => Offset(
            offset.dx.clamp(_panelInset, right),
            offset.dy.clamp(0.0, bottom),
          );
          final position = clampPanel(
            _panelPosition ?? Offset(_panelInset, bottom),
          );
          final ball =
              _ballDragPosition ??
              Offset(
                _dockedRight ? area.width - _ballDiameter : 0,
                _dockHeightFraction * (area.height - _ballDiameter),
              );

          return Stack(
            fit: StackFit.expand,
            children: [
              if (canFitPanel)
                Positioned(
                  left: position.dx,
                  top: position.dy,
                  width: panelSize.width,
                  height: panelSize.height,
                  child: Offstage(
                    offstage: !showPanel,
                    child: ExcludeFocus(
                      excluding: !showPanel,
                      child: _buildPanel(
                        onMove: (delta) => setState(() {
                          final current = clampPanel(
                            _panelPosition ?? position,
                          );
                          _panelPosition = clampPanel(current + delta);
                        }),
                        onCollapse: () => setState(() {
                          _dockBall(
                            position +
                                Offset(panelSize.width / 2, _headerHeight / 2),
                            area,
                          );
                          _expanded = false;
                        }),
                      ),
                    ),
                  ),
                ),
              if (!showPanel)
                _buildBall(
                  context,
                  area: area,
                  position: ball,
                  onExpand: () {
                    if (!canFitPanel) return;
                    setState(() {
                      _panelPosition = Offset(
                        _dockedRight ? right : _panelInset,
                        ball.dy + (_ballDiameter - _headerHeight) / 2,
                      );
                      _expanded = true;
                    });
                  },
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBall(
    BuildContext context, {
    required Size area,
    required Offset position,
    required VoidCallback onExpand,
  }) {
    final maxX = area.width - _ballDiameter;
    final maxY = area.height - _ballDiameter;
    void dock() {
      final dragged = _ballDragPosition;
      if (dragged == null) return;
      setState(
        () => _dockBall(
          dragged + const Offset(_ballDiameter / 2, _ballDiameter / 2),
          area,
        ),
      );
    }

    return AnimatedPositioned(
      left: position.dx.clamp(0.0, maxX),
      top: position.dy.clamp(0.0, maxY),
      width: _ballDiameter,
      height: _ballDiameter,
      duration: _ballDragPosition == null
          ? OsmiumMotion.durationOr(context, OsmiumMotion.quick)
          : Duration.zero,
      curve: Curves.easeOutCubic,
      child: Tooltip(
        message: context.l10n.touchToolbarExpand,
        child: Material(
          elevation: 5,
          color: OsmiumColors.sessionGlassPanelFill,
          shape: const CircleBorder(
            side: BorderSide(color: OsmiumColors.sessionGlassBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onExpand,
            onPanUpdate: (details) => setState(() {
              final next = (_ballDragPosition ?? position) + details.delta;
              _ballDragPosition = Offset(
                next.dx.clamp(0.0, maxX),
                next.dy.clamp(0.0, maxY),
              );
            }),
            onPanEnd: (_) => dock(),
            onPanCancel: dock,
            child: Icon(
              Icons.tune_rounded,
              color: OsmiumColors.accentOnGlass,
              size: 22,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanel({
    required ValueChanged<Offset> onMove,
    required VoidCallback onCollapse,
  }) {
    final l10n = context.l10n;
    final selection = _selection;
    final title = selection == null
        ? l10n.addButton
        : _changingBinding
        ? l10n.changeBinding
        : selection.label;

    return SessionDarkTheme(
      child: Material(
        color: OsmiumColors.sessionGlassPanelFill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: OsmiumColors.sessionGlassBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _headerHeight,
              child: Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: l10n.touchToolbarMove,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanUpdate: (details) => onMove(details.delta),
                        child: Row(
                          children: [
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 9),
                              child: Icon(
                                Icons.drag_indicator,
                                color: Colors.white70,
                                size: 20,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  ?widget.workspaceMenu,
                  if (_changingBinding)
                    SessionIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: l10n.back,
                      onTap: () => setState(() => _changingBinding = false),
                    )
                  else if (selection != null)
                    SessionIconButton(
                      icon: Icons.add_rounded,
                      tooltip: l10n.addButton,
                      onTap: widget.busy ? null : () => widget.onSelect(null),
                    ),
                  const SizedBox(width: 4),
                  SessionIconButton(
                    icon: Icons.unfold_less_rounded,
                    tooltip: l10n.touchToolbarCollapse,
                    onTap: onCollapse,
                  ),
                  const SizedBox(width: 4),
                  SessionIconButton(
                    icon: Icons.check_rounded,
                    tooltip: l10n.actionSave,
                    onTap: widget.busy ? null : widget.onSave,
                  ),
                  const SizedBox(width: 9),
                ],
              ),
            ),
            Expanded(
              child: AbsorbPointer(
                absorbing: widget.busy,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(9, 0, 9, 7),
                  child: _content(context, selection),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context, TouchButtonSpec? selection) {
    if (selection != null && !_changingBinding) return _settings(selection);
    if (selection == null &&
        widget.buttons.length >= TouchLayoutPreset.maxButtons) {
      return Center(child: Text(context.l10n.touchLayoutButtonLimit));
    }
    return TouchBindingPalette(
      initialButton: selection,
      onSelected: (binding) {
        if (selection == null) {
          _add(binding);
        } else {
          _update(binding.applyTo(selection));
          setState(() => _changingBinding = false);
        }
      },
    );
  }

  Widget _settings(TouchButtonSpec button) {
    final l10n = context.l10n;
    final isStick = button.action == TouchButtonAction.joystick;
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        SessionGroupButton(
          icon: Icons.drive_file_rename_outline_rounded,
          label: l10n.touchButtonName,
          onTap: () => _renameButton(button),
        ),
        SessionGroupButton(
          icon: Icons.keyboard_outlined,
          label: l10n.changeBinding,
          onTap: () => setState(() => _changingBinding = true),
        ),
        SessionSliderRow(
          label: l10n.size,
          valueText: '${(button.size * 100).round()}%',
          value: button.size,
          min: TouchButtonSpec.minSize,
          max: TouchButtonSpec.maxSize,
          onChanged: (value) => _update(button.copyWith(size: value)),
        ),
        SessionSliderRow(
          label: l10n.opacity,
          valueText: '${(button.opacity * 100).round()}%',
          value: button.opacity,
          min: 0.2,
          max: 1,
          onChanged: (value) => _update(button.copyWith(opacity: value)),
        ),
        if (isStick) ...[
          SessionToggleRow(
            label: l10n.sprintShift,
            value: button.sprintShift,
            onChanged: (value) => _update(button.copyWith(sprintShift: value)),
          ),
          SessionToggleRow(
            label: l10n.stickAsWheel,
            value: button.stickAsWheel,
            onChanged: (value) => _update(button.copyWith(stickAsWheel: value)),
          ),
        ] else if (button.action.canHold)
          SessionToggleRow(
            label: l10n.touchLayoutToggle,
            value: button.toggle,
            onChanged: (value) => _update(button.copyWith(toggle: value)),
          ),
        if (button.canAimDrag)
          SessionToggleRow(
            label: l10n.touchLayoutAimDrag,
            value: button.aimDrag,
            onChanged: (value) => _update(button.copyWith(aimDrag: value)),
          ),
        SessionGroupButton(
          icon: Icons.delete_outline_rounded,
          label: l10n.deleteButton,
          danger: true,
          onTap: () {
            widget.onChanged([
              for (final entry in widget.buttons)
                if (entry.id != button.id) entry,
            ]);
            widget.onSelect(null);
          },
        ),
      ],
    );
  }
}
