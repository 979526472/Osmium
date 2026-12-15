import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';
import 'package:osmium_mac/services/storage/window_background_store.dart';
import 'package:osmium_mac/ui/theme/osmium_mac_theme.dart';

Uint8List _solidRgba(int width, int height, int r, int g, int b, [int a = 255]) {
  final out = Uint8List(width * height * 4);
  for (var i = 0; i < out.length; i += 4) {
    out[i] = r;
    out[i + 1] = g;
    out[i + 2] = b;
    out[i + 3] = a;
  }
  return out;
}

void main() {
  group('BackgroundPalette', () {
    test('returns null accent for neutral gray image', () {
      final rgba = _solidRgba(40, 40, 128, 128, 128);
      final palette = BackgroundPalette.analyzeRgba(rgba, 40, 40);
      expect(palette.accent, isNull);
      expect(palette.brightness, closeTo(128 / 255, 0.02));
    });

    test('extracts vibrant accent from colored image', () {
      final rgba = _solidRgba(40, 40, 30, 120, 220);
      final palette = BackgroundPalette.analyzeRgba(rgba, 40, 40);
      expect(palette.accent, isNotNull);
      final accent = palette.accent!;
      // Blue channel dominates red
      expect(accent.b, greaterThan(accent.r));
    });

    test('prefers vibrant non-fill accent over large muted fill', () {
      const w = 100;
      const h = 100;
      // 75% muted flat beige-blue fill, 25% textured bright orange subject
      final rgba = _solidRgba(w, h, 180, 195, 210);
      for (var y = 0; y < 50; y++) {
        for (var x = 0; x < 50; x++) {
          final i = (y * w + x) * 4;
          final delta = ((x + y) % 2 == 0) ? 0 : 40;
          rgba[i] = math.min(255, 220 + delta);
          rgba[i + 1] = math.max(0, 110 - delta);
          rgba[i + 2] = 20;
          rgba[i + 3] = 255;
        }
      }
      final palette = BackgroundPalette.analyzeRgba(rgba, w, h);
      expect(palette.accent, isNotNull);
      expect(palette.accent!.r, greaterThan(palette.accent!.b));
    });
  });

  group('OsmiumMacTheme accent helpers', () {
    test('round-trips ARGB and hex strings', () {
      const color = Color(0xFF0078D7);
      final argb = OsmiumMacTheme.colorToArgb(color);
      expect(argb, 0xFF0078D7);
      expect(OsmiumMacTheme.colorFromArgb(argb), color);
      expect(OsmiumMacTheme.toHex(color), '#0078D7');
      expect(OsmiumMacTheme.tryParseHex('#0078d7'), color);
      expect(OsmiumMacTheme.tryParseHex('0078D7'), color);
      expect(OsmiumMacTheme.tryParseHex('#0cf'), const Color(0xFF00CCFF));
      expect(OsmiumMacTheme.tryParseHex('not-a-hex'), isNull);
    });

    test('readableAccent lightens dark seeds in dark mode and darkens bright seeds in light mode', () {
      final darkModeBlue = OsmiumMacTheme.readableAccent(
        const Color(0xFF001833),
        dark: true,
      );
      expect(darkModeBlue.computeLuminance(), greaterThanOrEqualTo(0.35));

      final lightModeYellow = OsmiumMacTheme.readableAccent(
        const Color(0xFFFFFF99),
        dark: false,
      );
      expect(lightModeYellow.computeLuminance(), lessThanOrEqualTo(0.18));
    });

    test('backgroundOpacity matches Windows luminance curve', () {
      expect(
        OsmiumMacTheme.backgroundOpacity(dark: true, brightness: 0.0),
        closeTo(0.44, 0.001),
      );
      expect(
        OsmiumMacTheme.backgroundOpacity(dark: true, brightness: 1.0),
        closeTo(0.28, 0.001),
      );
      expect(
        OsmiumMacTheme.backgroundOpacity(dark: false, brightness: 0.0),
        closeTo(0.31, 0.001),
      );
      expect(
        OsmiumMacTheme.backgroundOpacity(dark: false, brightness: 1.0),
        closeTo(0.47, 0.001),
      );
    });
  });

  group('WindowBackgroundStore', () {
    test('validates image URLs strictly like Windows', () {
      expect(
        WindowBackgroundStore.isImageAddress('https://example.com/bg.png'),
        isTrue,
      );
      expect(
        WindowBackgroundStore.isImageAddress('http://cdn.example.com/a.jpg'),
        isTrue,
      );
      expect(
        WindowBackgroundStore.isImageAddress('file:///tmp/bg.png'),
        isFalse,
      );
      expect(
        WindowBackgroundStore.isImageAddress('https://user:pass@example.com/a.png'),
        isFalse,
      );
      expect(WindowBackgroundStore.isImageAddress('not a url'), isFalse);
    });

    test('imports, loads, and removes local copy atomically', () async {
      final dir = await Directory.systemTemp.createTemp('osmium_bg_test_');
      addTearDown(() => dir.delete(recursive: true));

      final source = File('${dir.path}${Platform.pathSeparator}src.png');
      final payload = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4]);
      await source.writeAsBytes(payload);

      final store = WindowBackgroundStore(
        baseDirectoryProvider: () async => dir,
        decoder: (_) async => (
          width: 640,
          height: 360,
          palette: const BackgroundPalette(
            accent: Color(0xFF0078D7),
            brightness: 0.4,
          ),
        ),
      );

      expect(await store.exists(), isFalse);
      expect(await store.load(), isNull);

      final imported = await store.importFromFile(source.path);
      expect(imported.width, 640);
      expect(imported.height, 360);
      expect(imported.palette.accent, const Color(0xFF0078D7));
      expect(await store.exists(), isTrue);

      final reloaded = await store.load();
      expect(reloaded, isNotNull);
      expect(reloaded!.bytes, payload);

      await store.remove();
      expect(await store.exists(), isFalse);
    });
  });

  group('OsmiumSettings background accent persistence', () {
    test('round-trips useBackgroundAccent and themeAccentArgb', () {
      const initial = OsmiumSettings(
        useBackgroundAccent: true,
        themeAccentArgb: 0xFFE81123,
      );
      final restored = OsmiumSettings.fromJson(initial.toJson());
      expect(restored.useBackgroundAccent, isTrue);
      expect(restored.themeAccentArgb, 0xFFE81123);

      final cleared = restored.copyWith(
        clearThemeAccent: true,
        useBackgroundAccent: false,
      );
      expect(cleared.themeAccentArgb, isNull);
      expect(cleared.useBackgroundAccent, isFalse);
      final restoredCleared = OsmiumSettings.fromJson(cleared.toJson());
      expect(restoredCleared.themeAccentArgb, isNull);
      expect(restoredCleared.useBackgroundAccent, isFalse);
    });
  });
}
