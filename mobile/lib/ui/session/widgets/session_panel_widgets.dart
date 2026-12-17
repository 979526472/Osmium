import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

/// Building blocks shared by the dark charcoal panels docked beside the black
/// session rail (matching Images 7 & 8).

/// Forces the dark session palette on everything below it.
class SessionDarkTheme extends StatelessWidget {
  const SessionDarkTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MiuixTheme(
      data: MiuixTheme.of(context).copyWith(
        colors: OsmiumTheme.darkColors(),
        brightness: Brightness.dark,
      ),
      child: Theme(
        data: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          colorScheme: ColorScheme.dark(
            primary: OsmiumColors.accentOnGlass,
            onPrimary: OsmiumColors.onBrandDark,
            surface: const Color(0xFF1D2028),
            onSurface: Colors.white,
          ),
          canvasColor: const Color(0xFF1D2028),
          cardColor: OsmiumColors.sessionCardFill,
          dialogTheme: const DialogThemeData(
            backgroundColor: Color(0xFF1D2028),
          ),
        ),
        child: child,
      ),
    );
  }
}

/// Dark translucent charcoal surface of a session panel docked flush against
/// the solid black rail (Images 7 & 8).
class SessionPanelShell extends StatelessWidget {
  const SessionPanelShell({
    super.key,
    required this.child,
    this.surfaceKey,
    this.docked = false,
    this.isLandscape = false,
  });

  final Widget child;
  final Key? surfaceKey;
  final bool docked;
  final bool isLandscape;

  static const double _radius = 18;

  @override
  Widget build(BuildContext context) {
    if (docked) {
      return ClipRect(
        key: surfaceKey,
        child: BackdropFilter(
          filter: OsmiumGlass.filter(24, saturation: 1.15),
          child: ColoredBox(
            color: OsmiumColors.sessionGlassPanelFill,
            child: child,
          ),
        ),
      );
    }

    final shape = BorderRadius.circular(_radius);
    return DecoratedBox(
      key: surfaceKey,
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 28,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: OsmiumGlass.filter(24, saturation: 1.15),
          child: ColoredBox(
            color: OsmiumColors.sessionGlassPanelFill,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: shape,
                border: Border.all(
                  color: OsmiumColors.sessionGlassBorder,
                  width: 0.85,
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Small muted caption opening a section inside the session panel.
class SessionSectionTitle extends StatelessWidget {
  const SessionSectionTitle(this.text, {super.key, this.first = false});

  final String text;
  final bool first;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(2, first ? 4 : 18, 2, 10),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: OsmiumTheme.fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: Colors.white.withValues(alpha: 0.56),
        ),
      ),
    );
  }
}

/// Rounded charcoal card holding one section's controls (matching Images 7 & 8).
class SessionGroup extends StatelessWidget {
  const SessionGroup({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.color,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? OsmiumColors.sessionCardFill.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// Square quick-action tile matching Image 8: dark charcoal (#3E424C) when
/// inactive, solid cobalt blue (#2E7CF6) with crisp white icon/text when active.
class SessionQuickTile extends StatelessWidget {
  const SessionQuickTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
    this.danger = false,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool active;
  final bool danger;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    final bg = off
        ? Colors.white.withValues(alpha: 0.05)
        : active
        ? OsmiumColors.brandLight
        : danger
        ? OsmiumColors.sessionTileFill.withValues(alpha: 0.9)
        : OsmiumColors.sessionTileFill.withValues(alpha: 0.9);
    final fg = off
        ? Colors.white.withValues(alpha: 0.34)
        : active
        ? OsmiumColors.onBrand
        : danger
        ? Colors.white.withValues(alpha: 0.92)
        : Colors.white.withValues(alpha: 0.92);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap == null
          ? null
          : () {
              OsmiumHaptics.selection();
              onTap!();
            },
      onLongPress: onLongPress == null
          ? null
          : () {
              OsmiumHaptics.selection();
              onLongPress!();
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: compact ? 58 : 74,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(compact ? 12 : 14),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: compact ? 20 : 24, color: fg),
            SizedBox(height: compact ? 4 : 7),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: compact ? 11 : 12,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Flat button row inside a [SessionGroup].
class SessionGroupButton extends StatelessWidget {
  const SessionGroupButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    final fg = off
        ? Colors.white.withValues(alpha: 0.34)
        : danger
        ? OsmiumColors.dangerFgDark
        : Colors.white.withValues(alpha: 0.92);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: off
          ? null
          : () {
              OsmiumHaptics.selection();
              onTap!();
            },
      child: Container(
        height: 42,
        decoration: BoxDecoration(
          color: danger && !off
              ? OsmiumColors.dangerBgDark.withValues(alpha: 0.65)
              : Colors.white.withValues(alpha: off ? 0.04 : 0.10),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small round icon button for navigational or destructive actions.
class SessionIconButton extends StatelessWidget {
  const SessionIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 32,
    this.iconSize = 18,
    this.danger = false,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool danger;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    final fg = danger
        ? OsmiumColors.dangerFgDark.withValues(alpha: off ? 0.4 : 1)
        : Colors.white.withValues(alpha: off ? 0.24 : 0.80);
    final button = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: off
          ? null
          : () {
              OsmiumHaptics.selection();
              onTap!();
            },
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: danger
              ? OsmiumColors.dangerBgDark.withValues(alpha: off ? 0.2 : 0.55)
              : Colors.white.withValues(alpha: off ? 0.03 : 0.10),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: iconSize, color: fg),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// Equal-width segmented choice; active segment uses solid cobalt blue.
class SessionSegmented extends StatelessWidget {
  const SessionSegmented({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelect,
    this.icons,
    this.height = 34,
    this.mono = false,
  });

  final List<String> labels;
  final List<IconData>? icons;
  final int selected;
  final ValueChanged<int> onSelect;
  final double height;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: OsmiumColors.sessionCardInactiveTab,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (i == selected) return;
                  OsmiumHaptics.selection();
                  onSelect(i);
                },
                child: AnimatedContainer(
                  duration: OsmiumMotion.durationOr(
                    context,
                    OsmiumMotion.quick,
                  ),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == selected
                        ? OsmiumColors.brandLight
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(7.5),
                  ),
                  child: _segmentLabel(i),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _segmentLabel(int i) {
    final on = i == selected;
    final color = on ? OsmiumColors.onBrand : Colors.white.withValues(alpha: 0.64);
    final text = Text(
      labels[i],
      maxLines: 1,
      overflow: TextOverflow.clip,
      style: mono
          ? OsmiumTheme.monoStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: color,
            )
          : TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 12.5,
              fontWeight: on ? FontWeight.w600 : FontWeight.w500,
              color: color,
            ),
    );
    final icon = icons?[i];
    if (icon == null) return text;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 5),
        Flexible(child: text),
      ],
    );
  }
}

/// Caption row with a blue mono readout above a smooth slider.
class SessionSliderRow extends StatelessWidget {
  const SessionSliderRow({
    super.key,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onChangeFinished,
    this.enabled = true,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final VoidCallback? onChangeFinished;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Colors.white.withValues(alpha: 0.90),
                ),
              ),
              Text(
                valueText,
                style: OsmiumTheme.monoStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: OsmiumColors.accentOnGlass,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          MiuixSlider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            height: 24,
            onValueChanged: onChanged,
            onValueChangeFinished: onChangeFinished,
          ),
        ],
      ),
    );
    if (enabled) return row;
    return Opacity(opacity: 0.45, child: IgnorePointer(child: row));
  }
}

/// Label (+ optional description) on the left, crisp pill switch on the right
/// (matching Images 7 & 8).
class SessionToggleRow extends StatelessWidget {
  const SessionToggleRow({
    super.key,
    required this.label,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: subtitle != null ? 10 : 9),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.94),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontFamily: OsmiumTheme.fontFamily,
                      fontSize: 12,
                      height: 1.4,
                      color: Colors.white.withValues(alpha: 0.56),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          MobileSwitch(value: value, onChanged: onChanged, darkSurface: true),
        ],
      ),
    );
  }
}
