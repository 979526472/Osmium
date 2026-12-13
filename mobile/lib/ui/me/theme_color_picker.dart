import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

String _presetLabel(BuildContext context, String id) {
  final l10n = context.l10n;
  return switch (id) {
    'tiffanyCream' => l10n.themeColorTiffanyCream,
    'mint' => l10n.themeColorMint,
    'skyBlue' => l10n.themeColorSkyBlue,
    'indigo' => l10n.themeColorIndigo,
    'violet' => l10n.themeColorViolet,
    'sakura' => l10n.themeColorSakura,
    'coral' => l10n.themeColorCoral,
    'amber' => l10n.themeColorAmber,
    'emerald' => l10n.themeColorEmerald,
    'slate' => l10n.themeColorSlate,
    _ => l10n.themeColorCustom,
  };
}

/// Interactive theme accent selector card with curated presets and a custom
/// HSV + Hex color picker dialog.
class ThemeColorCard extends StatelessWidget {
  const ThemeColorCard({
    super.key,
    required this.selectedArgb,
    required this.onChanged,
  });

  final int selectedArgb;
  final ValueChanged<int> onChanged;

  OsmiumThemeColorPreset? get _matchedPreset {
    for (final preset in OsmiumColors.themePresets) {
      if (preset.argb == selectedArgb) return preset;
    }
    return null;
  }

  Future<void> _openCustomPicker(BuildContext context) async {
    OsmiumHaptics.selection();
    final picked = await showCustomThemeColorDialog(
      context: context,
      initialArgb: selectedArgb,
    );
    if (picked != null && picked != selectedArgb) {
      onChanged(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final matched = _matchedPreset;
    final isCustom = matched == null;
    final isDefault = selectedArgb == OsmiumColors.defaultBrandArgb;
    final isTiffany = selectedArgb == OsmiumAccentPalette.tiffanyArgb;
    final hex = OsmiumColors.formatHex(selectedArgb);
    final label = matched == null
        ? context.l10n.themeColorCustom
        : _presetLabel(context, matched.id);
    final summary = isDefault ? label : '$label - $hex';

    return MobileCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.themeColor,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                        color: OsmiumColors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: Color(selectedArgb),
                            gradient: isTiffany ? OsmiumAccentPalette.swatch : null,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.20)
                                  : Colors.black.withValues(alpha: 0.10),
                              width: 0.6,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: OsmiumTheme.monoStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w400,
                              color: OsmiumColors.textSecondary(isDark),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (!isDefault)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(OsmiumColors.defaultBrandArgb),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Text(
                      context.l10n.themeColorReset,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: OsmiumColors.brand(isDark),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          _TiffanyCreamTile(
            selected: isTiffany,
            onTap: () => onChanged(OsmiumAccentPalette.tiffanyArgb),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 520 ? 10 : 5;
              const hGap = 8.0;
              const vGap = 14.0;
              final tileWidth =
                  (constraints.maxWidth - hGap * (cols - 1)) / cols;

              final items = <Widget>[
                for (final preset in OsmiumColors.themePresets.where(
                  (preset) => preset.argb != OsmiumAccentPalette.tiffanyArgb,
                ))
                  SizedBox(
                    width: tileWidth,
                    child: _PresetColorTile(
                      color: preset.color,
                      label: _presetLabel(context, preset.id),
                      selected: selectedArgb == preset.argb,
                      onTap: () => onChanged(preset.argb),
                    ),
                  ),
                SizedBox(
                  width: tileWidth,
                  child: _CustomColorTile(
                    selectedColor: isCustom ? Color(selectedArgb) : null,
                    label: context.l10n.themeColorCustom,
                    onTap: () => _openCustomPicker(context),
                  ),
                ),
              ];

              return Wrap(
                spacing: hGap,
                runSpacing: vGap,
                children: items,
              );
            },
          ),
        ],
      ),
    );
  }
}

class _TiffanyCreamTile extends StatelessWidget {
  const _TiffanyCreamTile({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const palette = OsmiumAccentPalette.tiffanyCream;
    const cream = OsmiumAccentPalette.cream;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      label: context.l10n.themeColorTiffanyCream,
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: OsmiumMotion.durationOr(context, OsmiumMotion.quick),
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: OsmiumAccentPalette.swatch,
            border: Border.all(
              color: selected
                  ? (isDark ? palette.brandDark : palette.brandTextLight)
                  : OsmiumColors.cardBorder(isDark),
              width: 1.5,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                children: [
                  for (final color in [palette.brandLight, cream])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            OsmiumColors.formatHex(color.toARGB32()),
                            style: OsmiumTheme.monoStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: palette.onBrand,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (selected)
                Icon(Icons.check_circle_rounded, size: 20, color: palette.onBrand),
            ],
          ),
        ),
      ),
    );
  }
}

class _PresetColorTile extends StatelessWidget {
  const _PresetColorTile({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = OsmiumAccentPalette.fromArgb(color.toARGB32());
    final duration = OsmiumMotion.durationOr(context, OsmiumMotion.quick);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            width: 44,
            height: 44,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? color : Colors.transparent,
                width: 2,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.black.withValues(alpha: 0.08),
                  width: 0.7,
                ),
              ),
              child: Center(
                child: AnimatedScale(
                  scale: selected ? 1.0 : 0.0,
                  duration: duration,
                  curve: Curves.easeOutBack,
                  child: Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: palette.onBrand,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected
                  ? OsmiumColors.textPrimary(isDark)
                  : OsmiumColors.textSecondary(isDark),
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomColorTile extends StatelessWidget {
  const _CustomColorTile({
    required this.selectedColor,
    required this.label,
    required this.onTap,
  });

  final Color? selectedColor;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = selectedColor != null;
    final innerColor = selectedColor ?? OsmiumColors.inputFill(isDark);
    final iconColor = selected
        ? OsmiumAccentPalette.fromArgb(selectedColor!.toARGB32()).onBrand
        : OsmiumColors.textPrimary(isDark);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            padding: const EdgeInsets.all(2.6),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: SweepGradient(
                colors: [
                  Color(0xFFFF5252),
                  Color(0xFFFFB74D),
                  Color(0xFFFFEE58),
                  Color(0xFF4ADE80),
                  Color(0xFF38BDF8),
                  Color(0xFF818CF8),
                  Color(0xFFE879F9),
                  Color(0xFFFF5252),
                ],
              ),
            ),
            child: Container(
              padding: EdgeInsets.all(selected ? 2.2 : 1.8),
              decoration: BoxDecoration(
                color: OsmiumColors.cardBg(isDark),
                shape: BoxShape.circle,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: innerColor,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Icon(
                    selected ? Icons.check_rounded : Icons.colorize_rounded,
                    size: selected ? 17 : 16,
                    color: iconColor,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected
                  ? OsmiumColors.textPrimary(isDark)
                  : OsmiumColors.textSecondary(isDark),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens a Miuix-styled custom HSV + Hex color picker modal and returns the
/// selected opaque ARGB integer, or `null` if cancelled.
Future<int?> showCustomThemeColorDialog({
  required BuildContext context,
  required int initialArgb,
}) {
  return showMiuixModalDialog<int>(
    context: context,
    title: context.l10n.themeColorCustom,
    contentBuilder: (dialogContext) => _CustomThemeColorDialogBody(
      initialArgb: initialArgb,
      onCancel: () => Navigator.of(dialogContext).pop(),
      onApply: (argb) => Navigator.of(dialogContext).pop(argb),
    ),
  );
}

class _CustomThemeColorDialogBody extends StatefulWidget {
  const _CustomThemeColorDialogBody({
    required this.initialArgb,
    required this.onCancel,
    required this.onApply,
  });

  final int initialArgb;
  final VoidCallback onCancel;
  final ValueChanged<int> onApply;

  @override
  State<_CustomThemeColorDialogBody> createState() =>
      _CustomThemeColorDialogBodyState();
}

class _CustomThemeColorDialogBodyState
    extends State<_CustomThemeColorDialogBody> {
  late HSVColor _hsv;
  late final TextEditingController _hexCtrl;
  bool _syncingHex = false;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    final initial = Color(0xFF000000 | (widget.initialArgb & 0x00FFFFFF));
    _hsv = HSVColor.fromColor(initial);
    _hexCtrl = TextEditingController(
      text: OsmiumColors.formatHex(initial.toARGB32()).substring(1),
    );
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  Color get _currentColor => _hsv.toColor();

  void _updateFromHsv(HSVColor next) {
    final color = next.toColor();
    final hex = OsmiumColors.formatHex(color.toARGB32()).substring(1);
    setState(() {
      _hsv = next;
      _hexError = null;
    });
    if (_hexCtrl.text != hex) {
      _syncingHex = true;
      _hexCtrl.value = TextEditingValue(
        text: hex,
        selection: TextSelection.collapsed(offset: hex.length),
      );
      _syncingHex = false;
    }
  }

  void _onHexChanged(String raw) {
    if (_syncingHex) return;
    var cleaned = raw.replaceAll('#', '').trim().toUpperCase();
    if (cleaned.length > 6) cleaned = cleaned.substring(0, 6);
    if (cleaned != raw) {
      _syncingHex = true;
      _hexCtrl.value = TextEditingValue(
        text: cleaned,
        selection: TextSelection.collapsed(offset: cleaned.length),
      );
      _syncingHex = false;
    }
    if (cleaned.length == 6) {
      final parsed = int.tryParse(cleaned, radix: 16);
      if (parsed != null) {
        setState(() {
          _hsv = HSVColor.fromColor(Color(0xFF000000 | parsed));
          _hexError = null;
        });
        return;
      }
    }
    if (_hexError != null) {
      setState(() => _hexError = null);
    }
  }

  void _submit() {
    final cleaned = _hexCtrl.text.replaceAll('#', '').trim();
    if (cleaned.length != 6 || int.tryParse(cleaned, radix: 16) == null) {
      setState(() => _hexError = context.l10n.themeColorInvalidHex);
      return;
    }
    final parsed = int.parse(cleaned, radix: 16);
    OsmiumHaptics.confirm();
    widget.onApply(0xFF000000 | parsed);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = _currentColor;
    final palette = OsmiumAccentPalette.fromArgb(color.toARGB32());
    final fillColor = isDark ? palette.brandDark : palette.brandLight;
    final onFillColor = isDark ? palette.onBrandDark : palette.onBrand;
    final hexLabel = OsmiumColors.formatHex(color.toARGB32());

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Live accent preview strip
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: OsmiumColors.inputFill(isDark),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: fillColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.16)
                        : Colors.black.withValues(alpha: 0.08),
                    width: 0.75,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(Icons.palette_rounded, size: 17, color: onFillColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.themeColorPreview,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? palette.brandDark
                            : palette.brandTextLight,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hexLabel,
                      style: OsmiumTheme.monoStyle(
                        fontSize: 12,
                        color: OsmiumColors.textSecondary(isDark),
                      ),
                    ),
                  ],
                ),
              ),
              // Mini active switch preview
              Container(
                width: 44,
                height: 26,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: fillColor,
                  borderRadius: BorderRadius.circular(13),
                ),
                alignment: Alignment.centerRight,
                child: Container(
                  width: 21,
                  height: 21,
                  decoration: BoxDecoration(
                    color: onFillColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // 2D Saturation / Value color pad
        _SvColorPad(
          hsv: _hsv,
          onChanged: _updateFromHsv,
        ),
        const SizedBox(height: 14),
        // Hue spectrum slider
        _HueSliderBar(
          hue: _hsv.hue,
          onChanged: (hue) => _updateFromHsv(_hsv.withHue(hue)),
        ),
        const SizedBox(height: 14),
        // Hex input box
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: OsmiumColors.inputFill(isDark),
            borderRadius: BorderRadius.circular(12),
            border: _hexError != null
                ? Border.all(
                    color: OsmiumColors.dangerFg(isDark),
                    width: 1,
                  )
                : null,
          ),
          child: Row(
            children: [
              Text(
                '#',
                style: OsmiumTheme.monoStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: OsmiumColors.textSecondary(isDark),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _hexCtrl,
                  onChanged: _onHexChanged,
                  onSubmitted: (_) => _submit(),
                  maxLength: 7,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9a-fA-F#]')),
                  ],
                  style: OsmiumTheme.monoStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.0,
                    color: OsmiumColors.textPrimary(isDark),
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    border: InputBorder.none,
                    isDense: true,
                    hintText: OsmiumColors.formatHex(
                      OsmiumColors.defaultBrandArgb,
                    ).substring(1),
                    hintStyle: OsmiumTheme.monoStyle(
                      fontSize: 15,
                      color: OsmiumColors.textMuted(isDark),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_hexError != null) ...[
          const SizedBox(height: 6),
          Text(
            _hexError!,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 12,
              color: OsmiumColors.dangerFg(isDark),
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: MiuixTextButton(
                context.l10n.actionCancel,
                onPressed: widget.onCancel,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MiuixPressable(
                onPressed: _submit,
                borderRadius: BorderRadius.circular(14),
                feedbackType: MiuixPressFeedbackType.sink,
                sinkAmount: 0.97,
                child: Container(
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: fillColor,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    context.l10n.actionApply,
                    style: TextStyle(
                      fontFamily: OsmiumTheme.fontFamily,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: onFillColor,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SvColorPad extends StatelessWidget {
  const _SvColorPad({
    required this.hsv,
    required this.onChanged,
  });

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  void _handlePosition(Offset localPosition, Size size) {
    final s = (localPosition.dx / math.max(1.0, size.width)).clamp(0.0, 1.0);
    final v =
        1.0 - (localPosition.dy / math.max(1.0, size.height)).clamp(0.0, 1.0);
    onChanged(hsv.withSaturation(s).withValue(v));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, 160);
        final thumbX = hsv.saturation * size.width;
        final thumbY = (1.0 - hsv.value) * size.height;
        final br = BorderRadius.circular(14);

        return GestureDetector(
          onTapDown: (d) => _handlePosition(d.localPosition, size),
          onPanStart: (d) => _handlePosition(d.localPosition, size),
          onPanUpdate: (d) => _handlePosition(d.localPosition, size),
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: br,
                    child: CustomPaint(
                      painter: _SvPadPainter(hue: hsv.hue),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: br,
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.14)
                              : Colors.black.withValues(alpha: 0.08),
                          width: 0.75,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: (thumbX - 11).clamp(-2.0, size.width - 20.0),
                  top: (thumbY - 11).clamp(-2.0, size.height - 20.0),
                  child: IgnorePointer(
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: hsv.toColor(),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x55000000),
                            blurRadius: 6,
                            offset: Offset(0, 1.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SvPadPainter extends CustomPainter {
  const _SvPadPainter({required this.hue});

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pureHue = HSVColor.fromAHSV(1, hue, 1, 1).toColor();

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [Colors.white, pureHue],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _SvPadPainter oldDelegate) =>
      oldDelegate.hue != hue;
}

class _HueSliderBar extends StatelessWidget {
  const _HueSliderBar({
    required this.hue,
    required this.onChanged,
  });

  final double hue;
  final ValueChanged<double> onChanged;

  void _handleX(double dx, double width) {
    final fraction = (dx / math.max(1.0, width)).clamp(0.0, 1.0);
    onChanged(fraction * 360.0);
  }

  @override
  Widget build(BuildContext context) {
    final pureHue = HSVColor.fromAHSV(1, hue, 1, 1).toColor();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        const height = 26.0;
        const thumbSize = 24.0;
        final thumbLeft =
            ((hue / 360.0) * (width - thumbSize)).clamp(0.0, width - thumbSize);

        return GestureDetector(
          onTapDown: (d) => _handleX(d.localPosition.dx, width),
          onPanStart: (d) => _handleX(d.localPosition.dx, width),
          onPanUpdate: (d) => _handleX(d.localPosition.dx, width),
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Positioned.fill(
                  top: 4,
                  bottom: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      gradient: const LinearGradient(
                        colors: [
                          Color(0xFFFF0000),
                          Color(0xFFFFFF00),
                          Color(0xFF00FF00),
                          Color(0xFF00FFFF),
                          Color(0xFF0000FF),
                          Color(0xFFFF00FF),
                          Color(0xFFFF0000),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: thumbLeft,
                  child: IgnorePointer(
                    child: Container(
                      width: thumbSize,
                      height: thumbSize,
                      decoration: BoxDecoration(
                        color: pureHue,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x4D000000),
                            blurRadius: 6,
                            offset: Offset(0, 1.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
