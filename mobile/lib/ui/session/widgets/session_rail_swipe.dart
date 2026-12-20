import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';

typedef RailDisplayTargets = ({int current, int previous, int next});
typedef RailDisplaySwitch = void Function(int index, Offset entrySide);

class SessionRailSwipe extends StatefulWidget {
  const SessionRailSwipe({
    super.key,
    required this.landscape,
    required this.extent,
    required this.targets,
    required this.onSwitch,
    required this.child,
  });

  final bool landscape;
  final double extent;
  final RailDisplayTargets? targets;
  final RailDisplaySwitch? onSwitch;
  final Widget child;

  @override
  State<SessionRailSwipe> createState() => _SessionRailSwipeState();
}

class _SessionRailSwipeState extends State<SessionRailSwipe> {
  final _contacts = <int>{};
  Offset? _origin;
  double _progress = 0;
  bool _notified = false;

  double get _threshold => widget.landscape ? 64 : 28;

  @override
  void didUpdateWidget(SessionRailSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targets != widget.targets ||
        oldWidget.landscape != widget.landscape) {
      _origin = null;
      _progress = 0;
    }
  }

  void _down(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _contacts.add(event.pointer);
    if (_contacts.length > 1) {
      _cancel();
      return;
    }
    _origin = event.position;
    _notified = false;
  }

  double _progressAt(Offset position) {
    final origin = _origin;
    if (origin == null) return 0;
    final delta = position - origin;
    return delta.dy.abs() > delta.dx.abs() * 1.3
        ? (delta.dy / _threshold).clamp(-1.0, 1.0)
        : 0.0;
  }

  void _move(Offset position) {
    final progress = _progressAt(position);
    if (progress == _progress) return;
    if (progress.abs() == 1 && !_notified) {
      _notified = true;
      OsmiumHaptics.selection();
    }
    setState(() => _progress = progress);
  }

  void _cancel() {
    _origin = null;
    if (_progress != 0) setState(() => _progress = 0);
  }

  bool _onScroll(ScrollNotification notification) {
    if (_origin == null || notification.depth != 0) return false;
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _cancel();
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null) {
      _move(notification.dragDetails!.globalPosition);
      return _progress != 0;
    }
    return false;
  }

  void _end(PointerUpEvent event) {
    if (!_contacts.remove(event.pointer)) return;
    final targets = widget.targets;
    final progress = _progressAt(event.position);
    final confirmed = progress.abs() == 1 && progress == _progress;
    _cancel();
    if (confirmed && targets != null) {
      widget.onSwitch?.call(
        progress > 0 ? targets.next : targets.previous,
        Offset(0, -progress),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final targets = widget.targets;
    final enabled = targets != null && widget.onSwitch != null;
    final down = _progress > 0;
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        Listener(
          onPointerDown: enabled ? _down : null,
          onPointerUp: _end,
          onPointerCancel: (event) {
            if (_contacts.remove(event.pointer)) _cancel();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            supportedDevices: const {PointerDeviceKind.touch},
            onVerticalDragStart: enabled
                ? (d) => _move(d.globalPosition)
                : null,
            onVerticalDragUpdate: enabled
                ? (d) => _move(d.globalPosition)
                : null,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: widget.child,
            ),
          ),
        ),
        Positioned(
          right: widget.landscape ? widget.extent + 12 : null,
          bottom: widget.landscape ? null : widget.extent + 12,
          child: IgnorePointer(
            child: AnimatedSwitcher(
              duration: OsmiumMotion.durationOr(
                context,
                const Duration(milliseconds: 120),
              ),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: targets == null || _progress == 0
                  ? null
                  : _DisplayPreview(
                      key: ValueKey(down),
                      target: down ? targets.next : targets.previous,
                      progress: _progress,
                      landscape: widget.landscape,
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DisplayPreview extends StatelessWidget {
  const _DisplayPreview({
    super.key,
    required this.target,
    required this.progress,
    required this.landscape,
  });

  final int target;
  final double progress;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final ready = progress.abs() == 1;
    final accent = OsmiumColors.accentOnGlass;
    final travel = OsmiumMotion.reduced(context)
        ? 0.0
        : (landscape ? 24.0 : 8.0);
    return Transform.translate(
      offset: Offset(0, travel * progress),
      child: AnimatedContainer(
        duration: OsmiumMotion.durationOr(
          context,
          const Duration(milliseconds: 90),
        ),
        padding: const EdgeInsets.fromLTRB(10, 9, 14, 9),
        decoration: BoxDecoration(
          color: const Color(0xF21F222A),
          border: Border.all(
            color: ready ? accent : OsmiumColors.sessionGlassBorder,
          ),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 26,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(
                    value: progress.abs(),
                    color: accent,
                    backgroundColor: Colors.white24,
                    strokeWidth: 2,
                    strokeCap: StrokeCap.round,
                  ),
                  Icon(
                    progress > 0
                        ? Icons.arrow_downward_rounded
                        : Icons.arrow_upward_rounded,
                    color: ready ? accent : Colors.white,
                    size: 17,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '${context.l10n.display2} ${target + 1}',
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                color: ready ? accent : Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
