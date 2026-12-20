import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/session/widgets/session_rail_swipe.dart';

/// One button on the [SessionRail].
class SessionRailAction {
  const SessionRailAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;
}

/// Edge-docked solid black toolbar during a remote session (matching Images
/// 5, 7, 8).
///
/// Landscape docks full-height along the right edge; portrait docks full-width
/// along the bottom edge. Collapses down to a bare edge arrow when folded.
class SessionRail extends StatefulWidget {
  /// Content width in landscape (excluding right safe-area padding).
  static const double landscapeWidth = 76;

  /// Content height in portrait (excluding bottom safe-area padding).
  static const double portraitHeight = 60;
  static const double foldedExtent = 34;

  static const Key railKey = ValueKey('session-rail');
  static const Key foldButtonKey = ValueKey('session-rail-fold');
  static const Key expandButtonKey = ValueKey('session-rail-expand');

  const SessionRail({
    super.key,
    required this.actions,
    required this.folded,
    required this.onFoldChanged,
    this.displayTargets,
    this.onSwitchDisplay,
    this.visible = true,
  });

  final List<SessionRailAction> actions;
  final bool folded;
  final ValueChanged<bool> onFoldChanged;
  final RailDisplayTargets? displayTargets;
  final RailDisplaySwitch? onSwitchDisplay;
  final bool visible;

  @override
  State<SessionRail> createState() => _SessionRailState();
}

class _SessionRailState extends State<SessionRail>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal;

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 180),
      value: widget.visible ? 1 : 0,
    );
  }

  @override
  void didUpdateWidget(covariant SessionRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    if (OsmiumMotion.reduced(context)) {
      _reveal.value = widget.visible ? 1 : 0;
    } else if (widget.visible) {
      _reveal.forward();
    } else {
      _reveal.reverse();
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  void _setFolded(bool folded) {
    OsmiumHaptics.selection();
    widget.onFoldChanged(folded);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final isLandscape = screen.width > screen.height;
    final align = isLandscape ? Alignment.centerRight : Alignment.bottomCenter;
    final slideBegin = isLandscape ? const Offset(1, 0) : const Offset(0, 1);
    final extent = isLandscape
        ? SessionRail.landscapeWidth + pad.right
        : SessionRail.portraitHeight + pad.bottom;

    final switcher = AnimatedSwitcher(
      duration: OsmiumMotion.durationOr(context, OsmiumMotion.small),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) =>
          Stack(alignment: align, children: [...previous, ?current]),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: slideBegin,
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: widget.folded
          ? _FoldedArrow(
              key: ValueKey('folded-$isLandscape'),
              isLandscape: isLandscape,
              edgeInset: isLandscape ? pad.right : pad.bottom,
              onTap: () => _setFolded(false),
            )
          : SessionRailSwipe(
              key: ValueKey('rail-$isLandscape'),
              landscape: isLandscape,
              extent: extent,
              targets: widget.visible ? widget.displayTargets : null,
              onSwitch: widget.onSwitchDisplay,
              child: _DockedRailBody(
                isLandscape: isLandscape,
                screen: screen,
                pad: pad,
                actions: widget.actions,
                onAction: (action) {
                  OsmiumHaptics.selection();
                  action.onTap();
                },
                onFold: () => _setFolded(true),
              ),
            ),
    );

    final animated = AnimatedBuilder(
      animation: _reveal,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_reveal.value.clamp(0.0, 1.0));
        if (t == 0) return const SizedBox.shrink();
        final offset = isLandscape
            ? Offset((1 - t) * extent, 0)
            : Offset(0, (1 - t) * extent);
        return IgnorePointer(
          ignoring: t < 0.05,
          child: Opacity(
            opacity: t,
            child: Transform.translate(offset: offset, child: child),
          ),
        );
      },
      child: switcher,
    );

    return Positioned(
      key: SessionRail.railKey,
      top: isLandscape ? 0 : null,
      bottom: MediaQuery.viewInsetsOf(context).bottom,
      left: isLandscape ? null : 0,
      right: 0,
      child: animated,
    );
  }
}

class _DockedRailBody extends StatelessWidget {
  const _DockedRailBody({
    required this.isLandscape,
    required this.screen,
    required this.pad,
    required this.actions,
    required this.onAction,
    required this.onFold,
  });

  final bool isLandscape;
  final Size screen;
  final EdgeInsets pad;
  final List<SessionRailAction> actions;
  final ValueChanged<SessionRailAction> onAction;
  final VoidCallback onFold;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: isLandscape
          ? SessionRail.landscapeWidth + pad.right
          : screen.width,
      height: isLandscape
          ? screen.height
          : SessionRail.portraitHeight + pad.bottom,
      decoration: BoxDecoration(
        color: OsmiumColors.sessionGlassRailFill,
        border: isLandscape
            ? const Border(
                left: BorderSide(color: Color(0x18FFFFFF), width: 0.6),
              )
            : const Border(
                top: BorderSide(color: Color(0x18FFFFFF), width: 0.6),
              ),
      ),
      child: isLandscape ? _buildLandscape() : _buildPortrait(),
    );
  }

  Widget _buildLandscape() {
    return Padding(
      padding: EdgeInsets.fromLTRB(4, pad.top + 8, pad.right, pad.bottom + 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  primary: false,
                  dragStartBehavior: DragStartBehavior.down,
                  physics: const ClampingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final action in actions)
                          _RailButton(
                            action: action,
                            landscape: true,
                            compact:
                                constraints.maxHeight < actions.length * 60,
                            onTap: () => onAction(action),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Center(
            child: _RailPressable(
              key: SessionRail.foldButtonKey,
              onTap: onFold,
              child: SizedBox(
                width: 20,
                height: 72,
                child: Icon(
                  Icons.keyboard_arrow_right_rounded,
                  size: 20,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortrait() {
    return Padding(
      padding: EdgeInsets.fromLTRB(pad.left + 4, 0, pad.right + 2, pad.bottom),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final action in actions)
            Expanded(
              child: _RailButton(
                action: action,
                landscape: false,
                onTap: () => onAction(action),
              ),
            ),
          _RailPressable(
            key: SessionRail.foldButtonKey,
            onTap: onFold,
            child: SizedBox(
              width: 24,
              height: SessionRail.portraitHeight,
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 17,
                color: Colors.white.withValues(alpha: 0.72),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.action,
    required this.landscape,
    required this.onTap,
    this.compact = false,
  });

  final SessionRailAction action;
  final bool landscape;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final fg = action.active
        ? OsmiumColors.accentOnGlass
        : Colors.white.withValues(alpha: 0.92);
    return _RailPressable(
      onTap: onTap,
      onLongPress: action.onLongPress,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 4,
          vertical: landscape ? 8 : 5,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              action.icon,
              size: 23,
              color: fg,
              semanticLabel: compact ? action.label : null,
            ),
            if (!compact) ...[
              const SizedBox(height: 5),
              Text(
                action.label,
                maxLines: landscape ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                  height: 1.2,
                  color: action.active
                      ? OsmiumColors.accentOnGlass
                      : Colors.white.withValues(alpha: 0.80),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RailPressable extends StatefulWidget {
  const _RailPressable({
    super.key,
    required this.onTap,
    required this.child,
    this.onLongPress,
  });

  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  State<_RailPressable> createState() => _RailPressableState();
}

class _RailPressableState extends State<_RailPressable> {
  PointerDownEvent? _press;

  void _release([PointerEvent? event]) {
    final press = _press;
    if (press == null || (event != null && event.pointer != press.pointer)) {
      return;
    }
    setState(() => _press = null);
  }

  @override
  Widget build(BuildContext context) {
    final pressed = _press != null;
    final scale = pressed && !OsmiumMotion.reduced(context) ? 0.92 : 1.0;
    return Listener(
      onPointerDown: (event) {
        if (event.buttons == kPrimaryButton && _press == null) {
          setState(() => _press = event);
        }
      },
      onPointerMove: (event) {
        final start = _press;
        if (start != null &&
            event.pointer == start.pointer &&
            (event.position - start.position).distance > kTouchSlop) {
          _release();
        }
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapCancel: _release,
        onLongPress: widget.onLongPress,
        child: AnimatedContainer(
          duration: OsmiumMotion.durationOr(
            context,
            pressed ? const Duration(milliseconds: 75) : OsmiumMotion.quick,
          ),
          curve: Curves.easeOutCubic,
          transformAlignment: Alignment.center,
          transform: Matrix4.diagonal3Values(scale, scale, 1),
          decoration: BoxDecoration(
            color: pressed ? const Color(0x26FFFFFF) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class _FoldedArrow extends StatelessWidget {
  const _FoldedArrow({
    super.key,
    required this.isLandscape,
    required this.edgeInset,
    required this.onTap,
  });

  final bool isLandscape;
  final double edgeInset;
  final VoidCallback onTap;

  static const _shadow = [Shadow(color: Color(0xA6000000), blurRadius: 8)];

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      isLandscape
          ? Icons.keyboard_arrow_left_rounded
          : Icons.keyboard_arrow_up_rounded,
      size: 24,
      color: Colors.white.withValues(alpha: 0.85),
      shadows: _shadow,
    );

    if (isLandscape) {
      return Padding(
        padding: EdgeInsets.only(right: edgeInset),
        child: Center(
          child: _RailPressable(
            key: SessionRail.expandButtonKey,
            onTap: onTap,
            child: SizedBox(
              width: SessionRail.foldedExtent,
              height: 72,
              child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: icon,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: edgeInset),
      child: Center(
        child: _RailPressable(
          key: SessionRail.expandButtonKey,
          onTap: onTap,
          child: SizedBox(
            width: 72,
            height: SessionRail.foldedExtent,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
