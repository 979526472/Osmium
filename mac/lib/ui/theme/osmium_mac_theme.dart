import 'package:flutter/widgets.dart';
import 'package:macos_ui/macos_ui.dart';

import 'osmium_typography.dart';

/// Osmium brand tokens on top of the macos_ui theme. Shared by every page so
/// cards, pills and live numbers look the same everywhere.
class OsmiumMacTheme {
  OsmiumMacTheme._();

  static const brandLight = Color(0xFF0067C0);
  static const brandDark = Color(0xFF60CDFF);
  static const success = Color(0xFF2EA043);
  static const warning = Color(0xFFD29922);
  static const danger = Color(0xFFC42B1C);

  /// Page content padding, matching the Windows content frame (24,16,24,20).
  static const pagePadding = EdgeInsets.fromLTRB(24, 16, 24, 20);
  static const double pageMaxWidth = 1120;
  static const double cardRadius = 10;
  static const double rowMinHeight = 52;

  /// Window backdrop. macos_ui normally gets this from the macOS vibrancy
  /// layer; Linux has none, so the colour must be explicit or the sidebar and
  /// window chrome render on black.
  static const windowBackdropLight = Color(0xFFF3F3F3);
  static const windowBackdropDark = Color(0xFF202020);

  static MacosThemeData light() =>
      _apply(MacosThemeData.light(), brandLight, windowBackdropLight);

  static MacosThemeData dark() =>
      _apply(MacosThemeData.dark(), brandDark, windowBackdropDark);

  static MacosThemeData _apply(
    MacosThemeData base,
    Color brand,
    Color backdrop,
  ) {
    final type = base.typography;
    final apply = OsmiumTypography.apply;
    return base.copyWith(
      primaryColor: brand,
      accentColor: AccentColor.blue,
      canvasColor: backdrop,
      typography: MacosTypography.raw(
        largeTitle: apply(type.largeTitle),
        title1: apply(type.title1),
        title2: apply(type.title2),
        title3: apply(type.title3),
        headline: apply(type.headline),
        subheadline: apply(type.subheadline),
        body: apply(type.body.copyWith(fontSize: 14)),
        callout: apply(type.callout),
        footnote: apply(type.footnote),
        caption1: apply(type.caption1),
        caption2: apply(type.caption2),
      ),
    );
  }

  static bool isDark(BuildContext context) =>
      MacosTheme.brightnessOf(context) == Brightness.dark;

  static Color brand(BuildContext context) =>
      isDark(context) ? brandDark : brandLight;

  static Color cardFill(BuildContext context) =>
      isDark(context) ? const Color(0x0EFFFFFF) : const Color(0xFFFFFFFF);

  static Color cardStroke(BuildContext context) =>
      isDark(context) ? const Color(0x1EFFFFFF) : const Color(0x14000000);

  static Color divider(BuildContext context) =>
      isDark(context) ? const Color(0x18FFFFFF) : const Color(0x10000000);

  static Color controlledStatusColor(BuildContext context) =>
      isDark(context) ? const Color(0xFFFF9090) : danger;

  static Color controlledStatusFill(BuildContext context) =>
      isDark(context) ? const Color(0xFF471D20) : const Color(0xFFFEEBEC);

  // Follow the in-app appearance, not the system one.
  static Color secondaryText(BuildContext context) => isDark(context)
      ? MacosColors.secondaryLabelColor.darkColor
      : MacosColors.secondaryLabelColor.color;

  static Color tertiaryText(BuildContext context) => isDark(context)
      ? MacosColors.tertiaryLabelColor.darkColor
      : MacosColors.tertiaryLabelColor.color;

  /// Live numbers (RTT, FPS, bitrate, device IDs) must not jitter in width.
  static const tabular = [FontFeature.tabularFigures()];
}
