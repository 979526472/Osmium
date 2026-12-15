import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/boss_key.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';

void main() {
  group('BossKeyShortcut validation & formatting', () {
    test('default shortcut is valid and formats for macOS and Windows', () {
      expect(BossKeyShortcut.defaultShortcut.isValid, isTrue);
      expect(
        BossKeyShortcut.defaultShortcut.format(macStyle: true),
        'Ctrl+Option+Shift+B',
      );
      expect(
        BossKeyShortcut.defaultShortcut.format(macStyle: false),
        'Ctrl+Alt+Shift+B',
      );
    });

    test('rejects reserved Ctrl+Alt+Shift session chords', () {
      for (final vk in const [0x4D, 0x51, 0x46, 0x4F, 0x49]) {
        expect(BossKeyShortcut(7, vk).isValid, isFalse);
        expect(BossKeyShortcut(bossKeyModMeta | bossKeyModShift, vk).isValid, isTrue);
      }
    });

    test('validates modifier bitmask and key code ranges', () {
      expect(BossKeyShortcut.isValidCombination(0, 0x42), isFalse);
      expect(BossKeyShortcut.isValidCombination(16, 0x42), isFalse);
      expect(BossKeyShortcut.isValidCombination(bossKeyModMeta, 0x30), isTrue);
      expect(BossKeyShortcut.isValidCombination(bossKeyModMeta, 0x39), isTrue);
      expect(BossKeyShortcut.isValidCombination(bossKeyModCtrl, 0x41), isTrue);
      expect(BossKeyShortcut.isValidCombination(bossKeyModCtrl, 0x5A), isTrue);
      expect(BossKeyShortcut.isValidCombination(bossKeyModAlt, 0x70), isTrue);
      expect(BossKeyShortcut.isValidCombination(bossKeyModAlt, 0x87), isTrue);
      expect(BossKeyShortcut.isValidCombination(bossKeyModAlt, 0x20), isFalse);
    });

    test('sanitized falls back to default on invalid or missing input', () {
      expect(BossKeyShortcut.sanitized(null, null), BossKeyShortcut.defaultShortcut);
      expect(BossKeyShortcut.sanitized(7, 0x51), BossKeyShortcut.defaultShortcut);
      expect(
        BossKeyShortcut.sanitized(bossKeyModMeta | bossKeyModShift, 0x48),
        const BossKeyShortcut(bossKeyModMeta | bossKeyModShift, 0x48),
      );
    });

    test('maps physical HID and logical keys to virtual key codes', () {
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.keyA), 0x41);
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.keyZ), 0x5A);
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.digit0), 0x30);
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.digit1), 0x31);
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.digit9), 0x39);
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.f1), 0x70);
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.f12), 0x7B);
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.f13), 0x7C);
      expect(BossKeyShortcut.keyCodeFromPhysicalKey(PhysicalKeyboardKey.space), isNull);

      expect(BossKeyShortcut.keyCodeFromLogicalKey(LogicalKeyboardKey.keyB), 0x42);
      expect(BossKeyShortcut.keyCodeFromLogicalKey(LogicalKeyboardKey.digit5), 0x35);
      expect(BossKeyShortcut.keyCodeFromLogicalKey(LogicalKeyboardKey.f10), 0x79);
      expect(BossKeyShortcut.keyCodeFromLogicalKey(LogicalKeyboardKey.enter), isNull);
    });

    test('formats Cmd and Super modifier labels', () {
      const shortcut = BossKeyShortcut(bossKeyModMeta | bossKeyModShift, 0x75);
      expect(shortcut.format(macStyle: true), 'Shift+Cmd+F6');
      expect(shortcut.format(macStyle: false), 'Shift+Super+F6');
    });
  });

  group('OsmiumSettings BossKey persistence', () {
    test('round-trips valid BossKey and sanitizes invalid JSON values', () {
      const custom = OsmiumSettings(
        bossKeyModifiers: bossKeyModMeta | bossKeyModAlt,
        bossKeyKeyCode: 0x4B,
      );
      final restored = OsmiumSettings.fromJson(custom.toJson());
      expect(
        restored.bossKey,
        const BossKeyShortcut(bossKeyModMeta | bossKeyModAlt, 0x4B),
      );

      final invalid = OsmiumSettings.fromJson({
        'bossKeyModifiers': 7,
        'bossKeyKeyCode': 0x51, // Ctrl+Alt+Shift+Q conflict
      });
      expect(invalid.bossKey, BossKeyShortcut.defaultShortcut);
    });
  });
}
