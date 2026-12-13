import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';

class OsmiumThemeColorPreset {
  const OsmiumThemeColorPreset({
    required this.id,
    required this.argb,
  });

  final String id;
  final int argb;

  Color get color => Color(argb);
}

/// Complete light/dark accent palette derived from a single user-selected seed
/// color while preserving WCAG contrast on light cards, filled buttons, and
/// dark session HUD surfaces.
class OsmiumAccentPalette {
  const OsmiumAccentPalette({
    required this.seedArgb,
    required this.brandLight,
    required this.brandDark,
    required this.onBrand,
    required this.onBrandDark,
    required this.brandTextLight,
    required this.brandVariant,
    required this.primaryContainerLight,
    required this.primaryContainerDark,
    required this.brandSoftDisabledLight,
    required this.brandSoftDisabledDark,
  });

  final int seedArgb;
  final Color brandLight;
  final Color brandDark;
  final Color onBrand;
  final Color onBrandDark;
  final Color brandTextLight;
  final Color brandVariant;
  final Color primaryContainerLight;
  final Color primaryContainerDark;
  final Color brandSoftDisabledLight;
  final Color brandSoftDisabledDark;

  static const int tiffanyArgb = 0xFF81D8CF;
  static const tiffany = Color(tiffanyArgb);
  static const cream = Color(0xFFFBF8E4);
  static const swatch = LinearGradient(
    colors: [tiffany, tiffany, cream, cream],
    stops: [0, 0.5, 0.5, 1],
  );
  static const tiffanyCream = OsmiumAccentPalette(
    seedArgb: tiffanyArgb,
    brandLight: tiffany,
    brandDark: tiffany,
    onBrand: Color(0xFF103C39),
    onBrandDark: Color(0xFF103C39),
    brandTextLight: Color(0xFF15645E),
    brandVariant: Color(0xFF63C6BD),
    primaryContainerLight: Color(0xFFDAF4EF),
    primaryContainerDark: Color(0xFF1B4542),
    brandSoftDisabledLight: Color(0xFFC1E6DD),
    brandSoftDisabledDark: Color(0xFF2B4E4C),
  );

  static const _mintPalette = OsmiumAccentPalette(
    seedArgb: 0xFF3FDEB8,
    brandLight: Color(0xFF3FDEB8),
    brandDark: Color(0xFF3FDEB8),
    onBrand: Color(0xFF092C23),
    onBrandDark: Color(0xFF092C23),
    brandTextLight: Color(0xFF116A56),
    brandVariant: Color(0xFF2AC8A3),
    primaryContainerLight: Color(0xFFD6F7EE),
    primaryContainerDark: Color(0xFF173E33),
    brandSoftDisabledLight: Color(0xFFBEE8DC),
    brandSoftDisabledDark: Color(0xFF24453C),
  );

  static Color _foregroundFor(Color surface, HSLColor hsl, bool overImage) {
    final luminance = surface.computeLuminance();
    if (luminance < (overImage ? 0.18 : 0.36)) return Colors.white;
    final ink = hsl
        .withLightness(0.11)
        .withSaturation((hsl.saturation * 0.72).clamp(0.0, 0.75))
        .toColor();
    if (overImage &&
        (luminance + 0.05) / (ink.computeLuminance() + 0.05) < 4.5) {
      return Colors.black;
    }
    return ink;
  }

  factory OsmiumAccentPalette.fromArgb(int rawArgb, {bool overImage = false}) {
    final argb = 0xFF000000 | (rawArgb & 0x00FFFFFF);
    if (argb == tiffanyArgb) return tiffanyCream;
    if (argb == _mintPalette.seedArgb) return _mintPalette;

    final seed = Color(argb);
    final hsl = HSLColor.fromColor(seed);

    // Avoid invisible near-white fills on white light-mode surfaces.
    final brandFill = hsl.lightness > 0.85
        ? hsl.withLightness(0.85).toColor()
        : seed;
    final fillHsl = HSLColor.fromColor(brandFill);

    // Lift overly dark colors in dark mode so accents remain crisp on #101218.
    final brandDark = fillHsl.lightness < 0.56
        ? fillHsl
              .withLightness(
                (fillHsl.lightness + 0.16).clamp(0.58, 0.72),
              )
              .withSaturation(
                fillHsl.saturation < 0.12
                    ? fillHsl.saturation
                    : fillHsl.saturation.clamp(0.45, 0.92),
              )
              .toColor()
        : brandFill;
    final darkHsl = HSLColor.fromColor(brandDark);

    // Darken bright/yellow-green accents when rendered as text on white cards.
    final bool brightHue = fillHsl.hue >= 40 && fillHsl.hue <= 175;
    final double maxTextL = brightHue ? 0.32 : 0.44;
    var brandTextLight = brandFill.computeLuminance() > 0.20
        ? fillHsl
              .withLightness(
                fillHsl.lightness > maxTextL ? maxTextL : fillHsl.lightness,
              )
              .withSaturation((fillHsl.saturation * 0.95).clamp(0.0, 0.92))
              .toColor()
        : brandFill;

    if (overImage) {
      for (var i = 0; i < 16 && brandTextLight.computeLuminance() > 0.15; i++) {
        brandTextLight = Color.lerp(brandTextLight, Colors.black, 0.06)!;
      }
    }

    final brandVariant = fillHsl
        .withLightness((fillHsl.lightness - 0.08).clamp(0.12, 0.82))
        .toColor();

    return OsmiumAccentPalette(
      seedArgb: argb,
      brandLight: brandFill,
      brandDark: brandDark,
      onBrand: _foregroundFor(brandFill, fillHsl, overImage),
      onBrandDark: _foregroundFor(brandDark, darkHsl, overImage),
      brandTextLight: brandTextLight,
      brandVariant: brandVariant,
      primaryContainerLight: Color.lerp(Colors.white, brandFill, 0.16)!,
      primaryContainerDark: Color.lerp(
        const Color(0xFF14171F),
        brandDark,
        0.22,
      )!,
      brandSoftDisabledLight: Color.lerp(Colors.white, brandFill, 0.38)!,
      brandSoftDisabledDark: Color.lerp(
        const Color(0xFF1B1E26),
        brandDark,
        0.28,
      )!,
    );
  }
}

class OsmiumColors {
  OsmiumColors._();

  static const int defaultBrandArgb = OsmiumSettings.defaultThemeColorArgb;

  static const List<OsmiumThemeColorPreset> themePresets = [
    OsmiumThemeColorPreset(id: 'slate', argb: OsmiumSettings.slateArgb),
    OsmiumThemeColorPreset(
      id: 'tiffanyCream',
      argb: OsmiumAccentPalette.tiffanyArgb,
    ),
    OsmiumThemeColorPreset(id: 'mint', argb: 0xFF3FDEB8),
    OsmiumThemeColorPreset(id: 'skyBlue', argb: OsmiumSettings.skyBlueArgb),
    OsmiumThemeColorPreset(id: 'indigo', argb: 0xFF5B6CFF),
    OsmiumThemeColorPreset(id: 'violet', argb: 0xFF8B5CF6),
    OsmiumThemeColorPreset(id: 'sakura', argb: 0xFFEC4899),
    OsmiumThemeColorPreset(id: 'coral', argb: 0xFFEF5350),
    OsmiumThemeColorPreset(id: 'amber', argb: 0xFFF59E0B),
    OsmiumThemeColorPreset(id: 'emerald', argb: 0xFF10B981),
  ];

  static OsmiumAccentPalette _accent = OsmiumAccentPalette.fromArgb(
    defaultBrandArgb,
  );

  static OsmiumAccentPalette get accent => _accent;
  static bool get usesTiffanyCream =>
      _accent.seedArgb == OsmiumAccentPalette.tiffanyArgb;

  static bool _overImage = false;

  static void applyAccentArgb(int argb, {bool overImage = false}) {
    final normalized = 0xFF000000 | (argb & 0x00FFFFFF);
    if (_accent.seedArgb == normalized && _overImage == overImage) return;
    _overImage = overImage;
    _accent = OsmiumAccentPalette.fromArgb(normalized, overImage: overImage);
  }

  static String formatHex(int argb) =>
      '#${(argb & 0x00FFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  static Color get brandLight => _accent.brandLight;
  static Color get brandDark => _accent.brandDark;
  static Color get onBrand => _accent.onBrand;
  static Color get onBrandDark => _accent.onBrandDark;
  static Color get brandTextLight => _accent.brandTextLight;
  static Color get brandSoftDisabledLight => _accent.brandSoftDisabledLight;
  static Color get brandSoftDisabledDark => _accent.brandSoftDisabledDark;

  /// Accent for text, strokes and fills on the always-dark session HUD.
  static Color get accentOnGlass => _accent.brandDark;

  // Page & card surfaces
  static Color get pageBgLight =>
      usesTiffanyCream ? const Color(0xFFFFFEF6) : const Color(0xFFF4F6FA);
  static Color get pageBgDark =>
      usesTiffanyCream ? const Color(0xFF101C1D) : const Color(0xFF101218);
  static Color get cardBgLight =>
      usesTiffanyCream ? OsmiumAccentPalette.cream : Colors.white;
  static Color get cardBgDark =>
      usesTiffanyCream ? const Color(0xFF1B2B2C) : const Color(0xFF1B1E26);
  static Color get cardSubtleBgLight =>
      usesTiffanyCream ? const Color(0xFFE7F3EC) : const Color(0xFFEAEEF4);
  static Color get cardSubtleBgDark =>
      usesTiffanyCream ? const Color(0xFF243838) : const Color(0xFF232732);
  static Color get inputFillLight =>
      usesTiffanyCream ? const Color(0xFFF0F4E9) : const Color(0xFFF3F4F8);
  static Color get inputFillDark =>
      usesTiffanyCream ? cardSubtleBgDark : const Color(0xFF242834);
  static Color get pillBgLight =>
      usesTiffanyCream ? cardSubtleBgLight : const Color(0xFFE9EDF4);
  static Color get pillBgDark =>
      usesTiffanyCream ? cardSubtleBgDark : const Color(0xFF252A36);
  static Color get dividerLight =>
      usesTiffanyCream ? const Color(0xFFE8E9D7) : const Color(0xFFF0F2F6);
  static Color get dividerDark =>
      usesTiffanyCream ? const Color(0xFF304341) : const Color(0xFF272B36);
  static Color get navBarBgLight => cardBgLight;
  static Color get navBarBgDark =>
      usesTiffanyCream ? cardBgDark : const Color(0xFF161920);
  static const Color navBarBorderLight = Color(0xFFECEFF4);
  static const Color navBarBorderDark = Color(0xFF252933);

  // Typography
  static Color get textPrimaryLight =>
      usesTiffanyCream ? const Color(0xFF183A38) : const Color(0xFF1A1D26);
  static Color get textPrimaryDark =>
      usesTiffanyCream ? const Color(0xFFF8F5D6) : const Color(0xFFF2F4F8);
  static Color get textSecondaryLight => _overImage
      ? const Color(0xFF424854)
      : usesTiffanyCream ? const Color(0xFF466360) : const Color(0xFF6E7480);
  static Color get textSecondaryDark => _overImage
      ? const Color(0xFFD2D8E2)
      : usesTiffanyCream ? const Color(0xFFB1C7C3) : const Color(0xFF9AA1B0);
  static Color get textMutedLight =>
      usesTiffanyCream ? const Color(0xFF586D69) : const Color(0xFF9EA4B2);
  static Color get textMutedDark =>
      usesTiffanyCream ? const Color(0xFF9AAEAB) : const Color(0xFF6E7482);
  static const Color chevronLight = Color(0xFFB4B9C5);
  static const Color chevronDark = Color(0xFF5D6372);

  // Champagne-gold banner on Me tab
  static const Color goldBannerStart = Color(0xFFFDE9B4);
  static const Color goldBannerEnd = Color(0xFFF5D384);
  static const Color goldBannerBorder = Color(0xFFEAC873);
  static const Color goldBannerTitle = Color(0xFF3A2A10);
  static const Color goldBannerSub = Color(0xFF6E5326);
  static const Color goldBannerCtaBg = Color(0xFF2C2F36);
  static const Color goldBannerCtaFg = Color(0xFFF7D58B);

  // Status badges
  static const Color onlineDot = Color(0xFF22C55E);
  static const Color busyDot = Color(0xFFF59E0B);
  static const Color offlineDot = Color(0xFF9EA4B2);

  static const Color onlineBgLight = Color(0xFFE6F6EC);
  static const Color onlineFgLight = Color(0xFF13934A);
  static const Color onlineBgDark = Color(0xFF16301F);
  static const Color onlineFgDark = Color(0xFF4CD07D);

  static const Color directBgLight = Color(0xFFEAF2FF);
  static const Color directFgLight = Color(0xFF2E7CF6);
  static const Color directBgDark = Color(0xFF1E2C44);
  static const Color directFgDark = Color(0xFF5DAAFF);

  static const Color warnBgLight = Color(0xFFFFF3E0);
  static const Color warnFgLight = Color(0xFFD26B00);
  static const Color warnBgDark = Color(0xFF382813);
  static const Color warnFgDark = Color(0xFFFFB347);

  static const Color dangerBgLight = Color(0xFFFDEEEC);
  static const Color dangerFgLight = Color(0xFFD94436);
  static const Color dangerBgDark = Color(0xFF3A1714);
  static const Color dangerFgDark = Color(0xFFFF6E61);

  static const Color cardBorderLight = Color(0x0A000000);
  static const Color cardBorderDark = Color(0x1AFFFFFF);
  static const Color cardShadowLight = Color(0x09000000);
  static const Color cardShadowDark = Color(0x28000000);

  // Translucent crystalline frosted-glass tokens (P2 white/dark blur style).
  static const Color frostedOverlayLight = Color(0x98F8FAFF);
  static const Color frostedOverlayBottomLight = Color(0xC2F3F6FC);
  static const Color frostedOverlayDark = Color(0x88141821);
  static const Color frostedOverlayBottomDark = Color(0xB410141C);
  static const Color frostedOverlayOfflineLight = Color(0xA4F3F4F6);
  static const Color frostedOverlayOfflineBottomLight = Color(0xCCECEEF1);
  static const Color frostedOverlayOfflineDark = Color(0x9416181C);
  static const Color frostedOverlayOfflineBottomDark = Color(0xBE121418);
  static const Color frostedDividerLight = Color(0xB8FFFFFF);
  static const Color frostedDividerDark = Color(0x2EFFFFFF);

  /// Luminance grayscale filter for desaturating offline device artwork and
  /// cached wallpapers.
  static const ColorFilter grayscaleFilter = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  /// Interpolated Rec.709 saturation filter for smooth color <-> grayscale
  /// transitions (`0.0` = grayscale, `1.0` = full color).
  static ColorFilter saturationFilter(double saturation) {
    final s = saturation.clamp(0.0, 1.0);
    if (s <= 0.001) return grayscaleFilter;
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    final i = 1.0 - s;
    return ColorFilter.matrix(<double>[
      lr * i + s, lg * i, lb * i, 0, 0, //
      lr * i, lg * i + s, lb * i, 0, 0, //
      lr * i, lg * i, lb * i + s, 0, 0, //
      0, 0, 0, 1, 0,
    ]);
  }

  static const Color glassSurfaceTopLight = Color(0xF5FFFFFF);
  static const Color glassSurfaceBottomLight = Color(0xF0FFFFFF);
  static const Color glassSurfaceTopDark = Color(0xE81B1E26);
  static const Color glassSurfaceBottomDark = Color(0xE0161920);
  static const Color glassBorderLight = Color(0x14000000);
  static const Color glassBorderDark = Color(0x1FFFFFFF);

  // Session dark HUD tokens matching reference screenshots 5, 6, 7, 8.
  static const Color sessionGlassFill = Color(0xCC181B22);
  static const Color sessionGlassRailFill = Color(0xFF000000);
  static const Color sessionGlassPanelFill = Color(0xE61F222A);
  static const Color sessionCardFill = Color(0xFF474C57);
  static const Color sessionCardInactiveTab = Color(0xFF2B2E36);
  static const Color sessionTileFill = Color(0xFF3E424C);
  static const Color sessionGlassBorder = Color(0x1FFFFFFF);
  static const Color sessionGlassHairline = Color(0x18FFFFFF);

  // Session keyboard & virtual mouse tokens (screenshots 5 & 6)
  static const Color keyboardHeaderBg = Color(0xFF23252D);
  static const Color keyboardBodyBg = Color(0xFF14161B);
  static const Color keyboardKeyBg = Color(0xFF2B2D35);
  static const Color keyboardKeyPressed = Color(0xFF3C404C);
  static const Color virtualMouseFill = Color(0xE8E5EEFA);
  static const Color virtualMousePressed = Color(0xFFD0E1FA);
  static const Color virtualMouseStroke = Color(0xFF7B8392);
  static const Color virtualMouseWheelBg = Color(0xFFF6F9FE);

  static Color get profileCircleLight => _accent.brandLight;
  static Color get profileCircleDark => _accent.brandDark;

  static Color pageBg(bool isDark) => isDark ? pageBgDark : pageBgLight;
  static Color cardBg(bool isDark) => isDark ? cardBgDark : cardBgLight;
  static Color cardSubtleBg(bool isDark) =>
      isDark ? cardSubtleBgDark : cardSubtleBgLight;
  static Color inputFill(bool isDark) =>
      isDark ? inputFillDark : inputFillLight;
  static Color pillBg(bool isDark) => isDark ? pillBgDark : pillBgLight;
  static Color divider(bool isDark) => isDark ? dividerDark : dividerLight;
  static Color navBarBg(bool isDark) => isDark ? navBarBgDark : navBarBgLight;
  static Color navBarBorder(bool isDark) =>
      isDark ? navBarBorderDark : navBarBorderLight;
  static Color brand(bool isDark) => isDark ? brandDark : brandTextLight;
  static Color onBrandFor(bool isDark) => isDark ? onBrandDark : onBrand;
  static Color brandSoftDisabled(bool isDark) =>
      isDark ? brandSoftDisabledDark : brandSoftDisabledLight;
  static Color textPrimary(bool isDark) =>
      isDark ? textPrimaryDark : textPrimaryLight;
  static Color textSecondary(bool isDark) =>
      isDark ? textSecondaryDark : textSecondaryLight;
  static Color textMuted(bool isDark) =>
      isDark ? textMutedDark : textMutedLight;
  static Color chevron(bool isDark) => isDark ? chevronDark : chevronLight;

  static Color onlineBg(bool isDark) => isDark ? onlineBgDark : onlineBgLight;
  static Color onlineFg(bool isDark) => isDark ? onlineFgDark : onlineFgLight;
  static Color directBg(bool isDark) {
    if (usesTiffanyCream) {
      return isDark ? _accent.primaryContainerDark : _accent.primaryContainerLight;
    }
    return isDark ? directBgDark : directBgLight;
  }

  static Color directFg(bool isDark) =>
      usesTiffanyCream ? brand(isDark) : (isDark ? directFgDark : directFgLight);
  static Color warnBg(bool isDark) => isDark ? warnBgDark : warnBgLight;
  static Color warnFg(bool isDark) => isDark ? warnFgDark : warnFgLight;
  static Color dangerBg(bool isDark) => isDark ? dangerBgDark : dangerBgLight;
  static Color dangerFg(bool isDark) => isDark ? dangerFgDark : dangerFgLight;
  static Color cardBorder(bool isDark) =>
      isDark ? cardBorderDark : cardBorderLight;
  static Color cardShadow(bool isDark) =>
      isDark ? cardShadowDark : cardShadowLight;
  static Color frostedOverlay(bool isDark) {
    if (usesTiffanyCream) {
      return isDark ? const Color(0x881B2B2C) : pageBgLight.withAlpha(0x98);
    }
    return isDark ? frostedOverlayDark : frostedOverlayLight;
  }

  static Color frostedOverlayBottom(bool isDark) {
    if (usesTiffanyCream) {
      return isDark ? const Color(0xB4101C1D) : cardBgLight.withAlpha(0xC2);
    }
    return isDark ? frostedOverlayBottomDark : frostedOverlayBottomLight;
  }

  static Color frostedOverlayOffline(bool isDark) =>
      isDark ? frostedOverlayOfflineDark : frostedOverlayOfflineLight;
  static Color frostedOverlayOfflineBottom(bool isDark) => isDark
      ? frostedOverlayOfflineBottomDark
      : frostedOverlayOfflineBottomLight;
  static Color frostedDivider(bool isDark) =>
      isDark ? frostedDividerDark : frostedDividerLight;
  static Color glassSurfaceTop(bool isDark) =>
      isDark ? glassSurfaceTopDark : glassSurfaceTopLight;
  static Color glassSurfaceBottom(bool isDark) =>
      isDark ? glassSurfaceBottomDark : glassSurfaceBottomLight;
  static Color glassBorder(bool isDark) =>
      isDark ? glassBorderDark : glassBorderLight;
  static Color profileCircle(bool isDark) =>
      isDark ? profileCircleDark : profileCircleLight;
}

/// Cached backdrop filter for glass surfaces: Gaussian blur plus a saturation
/// lift so a thin tint stays crisp and translucent instead of washing grey.
class OsmiumGlass {
  OsmiumGlass._();

  static final Map<(double, double), ImageFilter> _cache =
      <(double, double), ImageFilter>{};

  static ImageFilter filter(double sigma, {double saturation = 1.4}) =>
      _cache.putIfAbsent((sigma, saturation), () {
        const lr = 0.2126, lg = 0.7152, lb = 0.0722;
        final s = saturation, i = 1 - s;
        return ImageFilter.compose(
          outer: ColorFilter.matrix(<double>[
            lr * i + s, lg * i, lb * i, 0, 0, //
            lr * i, lg * i + s, lb * i, 0, 0, //
            lr * i, lg * i, lb * i + s, 0, 0, //
            0, 0, 0, 1, 0,
          ]),
          inner: ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.clamp,
          ),
        );
      });
}

class OsmiumTheme {
  OsmiumTheme._();

  static const String fontFamily = 'OsmiumGlobalFont';

  static const List<FontFeature> tabularFeatures = [
    FontFeature.tabularFigures(),
  ];

  static MiuixColors lightColors() => lightColorScheme().copy(
    primary: OsmiumColors.brandLight,
    onPrimary: OsmiumColors.onBrand,
    primaryVariant: OsmiumColors.accent.brandVariant,
    onPrimaryVariant: OsmiumColors.onBrand,
    primaryContainer: OsmiumColors.accent.primaryContainerLight,
    onPrimaryContainer: OsmiumColors.brandTextLight,
    disabledPrimary: OsmiumColors.brandSoftDisabledLight,
    disabledPrimaryButton: OsmiumColors.brandSoftDisabledLight,
    disabledPrimarySlider: OsmiumColors.brandSoftDisabledLight,
    background: OsmiumColors.pageBgLight,
    surface: OsmiumColors.pageBgLight,
    surfaceContainer: OsmiumColors.cardBgLight,
    onSurfaceContainer: OsmiumColors.textPrimaryLight,
    surfaceContainerHigh: OsmiumColors.inputFillLight,
    surfaceContainerHighest: OsmiumColors.cardSubtleBgLight,
    onSurface: OsmiumColors.textPrimaryLight,
    onSurfaceVariantSummary: OsmiumColors.textSecondaryLight,
    dividerLine: OsmiumColors.dividerLight,
  );

  static MiuixColors darkColors() => darkColorScheme().copy(
    primary: OsmiumColors.brandDark,
    onPrimary: OsmiumColors.onBrandDark,
    primaryVariant: OsmiumColors.accent.brandVariant,
    onPrimaryVariant: OsmiumColors.onBrandDark,
    primaryContainer: OsmiumColors.accent.primaryContainerDark,
    onPrimaryContainer: OsmiumColors.brandDark,
    disabledPrimary: OsmiumColors.brandSoftDisabledDark,
    disabledPrimaryButton: OsmiumColors.brandSoftDisabledDark,
    disabledPrimarySlider: OsmiumColors.brandSoftDisabledDark,
    background: OsmiumColors.pageBgDark,
    surface: OsmiumColors.pageBgDark,
    surfaceContainer: OsmiumColors.cardBgDark,
    onSurfaceContainer: OsmiumColors.textPrimaryDark,
    surfaceContainerHigh: OsmiumColors.inputFillDark,
    surfaceContainerHighest: OsmiumColors.cardSubtleBgDark,
    onSurface: OsmiumColors.textPrimaryDark,
    onSurfaceVariantSummary: OsmiumColors.textSecondaryDark,
    dividerLine: OsmiumColors.dividerDark,
  );

  static MiuixTextStyles textStyles() => const MiuixTextStyles(
    main: TextStyle(
      fontFamily: fontFamily,
      fontSize: 16,
      fontWeight: FontWeight.w500,
    ),
    paragraph: TextStyle(
      fontFamily: fontFamily,
      fontSize: 15,
      height: 1.35,
      fontWeight: FontWeight.w400,
    ),
    body1: TextStyle(
      fontFamily: fontFamily,
      fontSize: 15,
      fontWeight: FontWeight.w500,
    ),
    body2: TextStyle(
      fontFamily: fontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w400,
    ),
    button: TextStyle(
      fontFamily: fontFamily,
      fontSize: 16,
      fontWeight: FontWeight.w600,
    ),
    footnote1: TextStyle(
      fontFamily: fontFamily,
      fontSize: 12,
      fontWeight: FontWeight.w500,
    ),
    footnote2: TextStyle(
      fontFamily: fontFamily,
      fontSize: 11,
      fontWeight: FontWeight.w500,
    ),
    headline1: TextStyle(
      fontFamily: fontFamily,
      fontSize: 17,
      fontWeight: FontWeight.w600,
    ),
    headline2: TextStyle(
      fontFamily: fontFamily,
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
    subtitle: TextStyle(
      fontFamily: fontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
    title1: TextStyle(
      fontFamily: fontFamily,
      fontSize: 28,
      fontWeight: FontWeight.w700,
      height: 1.2,
    ),
    title2: TextStyle(
      fontFamily: fontFamily,
      fontSize: 24,
      fontWeight: FontWeight.w700,
      height: 1.25,
    ),
    title3: TextStyle(
      fontFamily: fontFamily,
      fontSize: 18,
      fontWeight: FontWeight.w600,
      height: 1.25,
    ),
    title4: TextStyle(
      fontFamily: fontFamily,
      fontSize: 16,
      fontWeight: FontWeight.w600,
      height: 1.25,
    ),
  );

  static TextStyle monoStyle({
    required double fontSize,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      fontFeatures: tabularFeatures,
    );
  }
}
