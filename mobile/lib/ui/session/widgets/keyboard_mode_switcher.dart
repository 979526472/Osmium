import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';

enum KeyboardOverlayMode {
  none,
  floatingIme,
  systemIme,
  draft,
  shortcuts,
  pcFull;

  bool get usesPhoneIme =>
      this == KeyboardOverlayMode.systemIme ||
      this == KeyboardOverlayMode.draft;
}

class KeyboardModeSwitcher extends StatefulWidget {
  static const double _buttonSize = 40;
  static const double _outerInset = 6;
  static const double _innerInset = 3;
  static const double height = _buttonSize + 2 * (_outerInset + _innerInset);

  const KeyboardModeSwitcher({
    super.key,
    required this.mode,
    required this.phoneImeRequest,
    required this.onModeChanged,
  });

  final KeyboardOverlayMode mode;
  final int phoneImeRequest;
  final ValueChanged<KeyboardOverlayMode> onModeChanged;

  @override
  State<KeyboardModeSwitcher> createState() => _KeyboardModeSwitcherState();
}

class _KeyboardModeSwitcherState extends State<KeyboardModeSwitcher> {
  final _bounds = GlobalKey();
  Alignment? _position;
  bool _collapsed = false;

  @override
  void didUpdateWidget(covariant KeyboardModeSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode ||
        oldWidget.phoneImeRequest != widget.phoneImeRequest) {
      _collapsed = false;
    }
  }

  void _drag(Offset delta, BoxConstraints area, Alignment origin) {
    final size = _bounds.currentContext?.size;
    if (size == null) return;
    final freeWidth = area.maxWidth - size.width;
    final freeHeight = area.maxHeight - size.height;
    final start = _position ?? origin;
    setState(() {
      _position = Alignment(
        freeWidth > 0
            ? (start.x + delta.dx * 2 / freeWidth).clamp(-1.0, 1.0)
            : start.x,
        freeHeight > 0
            ? (start.y + delta.dy * 2 / freeHeight).clamp(-1.0, 1.0)
            : start.y,
      );
    });
  }

  Widget _button(String label, {IconData? icon, KeyboardOverlayMode? mode}) {
    final active = mode == widget.mode;
    final color = active ? OsmiumColors.accentOnGlass : Colors.white;
    final radius = BorderRadius.circular(KeyboardModeSwitcher._buttonSize / 2);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: active,
        label: label,
        child: InkWell(
          borderRadius: radius,
          onTap: () {
            OsmiumHaptics.selection();
            if (mode == null) {
              setState(() => _collapsed = !_collapsed);
            } else {
              widget.onModeChanged(mode);
            }
          },
          child: Ink(
            height: KeyboardModeSwitcher._buttonSize,
            width: icon == null ? 60 : KeyboardModeSwitcher._buttonSize,
            decoration: BoxDecoration(
              borderRadius: radius,
              color: active ? color.withValues(alpha: 0.16) : null,
            ),
            child: Center(
              child: icon == null
                  ? ExcludeSemantics(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          context.l10n.ime,
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: OsmiumTheme.fontFamily,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: color,
                          ),
                        ),
                      ),
                    )
                  : Icon(icon, size: 21, color: color),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n;
    final origin = MediaQuery.orientationOf(context) == Orientation.landscape
        ? Alignment.bottomLeft
        : Alignment.bottomRight;
    final actions = _collapsed
        ? [_button(labels.touchToolbarExpand, icon: Icons.keyboard_rounded)]
        : [
            _button(
              labels.closeKeyboard,
              icon: Icons.keyboard_hide_rounded,
              mode: KeyboardOverlayMode.none,
            ),
            _button(labels.phoneIme, mode: KeyboardOverlayMode.systemIme),
            _button(
              labels.keyboardShortcuts,
              icon: Icons.keyboard_command_key_rounded,
              mode: KeyboardOverlayMode.shortcuts,
            ),
            _button(
              labels.pcKeyboard,
              icon: Icons.keyboard_alt_outlined,
              mode: KeyboardOverlayMode.pcFull,
            ),
            _button(
              labels.floatingKeyboard,
              icon: Icons.picture_in_picture_alt_rounded,
              mode: KeyboardOverlayMode.floatingIme,
            ),
            _button(
              labels.pending,
              icon: Icons.edit_note_rounded,
              mode: KeyboardOverlayMode.draft,
            ),
            _button(
              labels.touchToolbarCollapse,
              icon: Icons.unfold_less_rounded,
            ),
          ];
    return Padding(
      padding: const EdgeInsets.all(KeyboardModeSwitcher._outerInset),
      child: LayoutBuilder(
        builder: (context, area) => Align(
          alignment: _position ?? origin,
          child: GestureDetector(
            key: _bounds,
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (details) => _drag(details.delta, area, origin),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Material(
                color: OsmiumColors.keyboardBodyBg.withValues(alpha: 0.96),
                elevation: 5,
                shape: const StadiumBorder(
                  side: BorderSide(color: Colors.white24),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(
                    KeyboardModeSwitcher._innerInset,
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
