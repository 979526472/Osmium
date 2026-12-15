import 'dart:io';

import 'package:flutter/services.dart';

/// Modifier bitmask matching the Windows desktop client (`BossHotkey`).
const int bossKeyModAlt = 1;
const int bossKeyModCtrl = 2;
const int bossKeyModShift = 4;
const int bossKeyModMeta = 8;

/// Portable BossKey shortcut representation shared with the Windows client.
///
/// Key codes use the virtual-key space:
/// - `0x30..0x39`: `'0'..'9'`
/// - `0x41..0x5A`: `'A'..'Z'`
/// - `0x70..0x87`: `F1..F24`
class BossKeyShortcut {
  const BossKeyShortcut(this.modifiers, this.keyCode);

  static const defaultModifiers = 7; // Ctrl + Alt/Option + Shift
  static const defaultKeyCode = 0x42; // 'B'
  static const defaultShortcut = BossKeyShortcut(
    defaultModifiers,
    defaultKeyCode,
  );

  static const _reservedCtrlAltShiftKeys = {
    0x4D, // M (mouse capture)
    0x51, // Q (disconnect)
    0x46, // F (fullscreen)
    0x4F, // O (OSD)
    0x49, // I (input)
  };

  final int modifiers;
  final int keyCode;

  bool get isValid => isValidCombination(modifiers, keyCode);

  static bool isValidCombination(int modifiers, int keyCode) {
    if (modifiers <= 0 || modifiers > 15) return false;
    final validKey =
        (keyCode >= 0x30 && keyCode <= 0x39) ||
        (keyCode >= 0x41 && keyCode <= 0x5A) ||
        (keyCode >= 0x70 && keyCode <= 0x87);
    if (!validKey) return false;
    if (modifiers == 7 && _reservedCtrlAltShiftKeys.contains(keyCode)) {
      return false;
    }
    return true;
  }

  static BossKeyShortcut sanitized(int? modifiers, int? keyCode) {
    if (modifiers != null &&
        keyCode != null &&
        isValidCombination(modifiers, keyCode)) {
      return BossKeyShortcut(modifiers, keyCode);
    }
    return defaultShortcut;
  }

  String format({
    String? ctrl,
    String? alt,
    String? shift,
    String? meta,
    bool? macStyle,
  }) {
    final isMac = macStyle ?? Platform.isMacOS;
    final parts = <String>[
      if ((modifiers & bossKeyModCtrl) != 0) ctrl ?? 'Ctrl',
      if ((modifiers & bossKeyModAlt) != 0) alt ?? (isMac ? 'Option' : 'Alt'),
      if ((modifiers & bossKeyModShift) != 0) shift ?? 'Shift',
      if ((modifiers & bossKeyModMeta) != 0) meta ?? (isMac ? 'Cmd' : 'Super'),
      keyLabel(keyCode),
    ];
    return parts.join('+');
  }

  static String keyLabel(int keyCode) {
    if (keyCode >= 0x30 && keyCode <= 0x39) {
      return String.fromCharCode(keyCode);
    }
    if (keyCode >= 0x41 && keyCode <= 0x5A) {
      return String.fromCharCode(keyCode);
    }
    if (keyCode >= 0x70 && keyCode <= 0x87) {
      return 'F${keyCode - 0x6F}';
    }
    return '0x${keyCode.toRadixString(16).toUpperCase()}';
  }

  static bool isModifierKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.control ||
      key == LogicalKeyboardKey.controlLeft ||
      key == LogicalKeyboardKey.controlRight ||
      key == LogicalKeyboardKey.alt ||
      key == LogicalKeyboardKey.altLeft ||
      key == LogicalKeyboardKey.altRight ||
      key == LogicalKeyboardKey.shift ||
      key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight ||
      key == LogicalKeyboardKey.meta ||
      key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight;

  static int modifiersFromKeyboard(HardwareKeyboard keyboard) {
    var mask = 0;
    if (keyboard.isAltPressed) mask |= bossKeyModAlt;
    if (keyboard.isControlPressed) mask |= bossKeyModCtrl;
    if (keyboard.isShiftPressed) mask |= bossKeyModShift;
    if (keyboard.isMetaPressed) mask |= bossKeyModMeta;
    return mask;
  }

  /// Maps USB HID Keyboard usage (page 0x07) to the portable virtual key code.
  static int? keyCodeFromPhysicalKey(PhysicalKeyboardKey physical) {
    final full = physical.usbHidUsage;
    if ((full >> 16) != 0x07) return null;
    final usage = full & 0xFFFF;
    if (usage >= 0x04 && usage <= 0x1D) {
      return 0x41 + (usage - 0x04); // A..Z
    }
    if (usage >= 0x1E && usage <= 0x26) {
      return 0x31 + (usage - 0x1E); // 1..9
    }
    if (usage == 0x27) return 0x30; // 0
    if (usage >= 0x3A && usage <= 0x45) {
      return 0x70 + (usage - 0x3A); // F1..F12
    }
    if (usage >= 0x68 && usage <= 0x73) {
      return 0x7C + (usage - 0x68); // F13..F24
    }
    return null;
  }

  static int? keyCodeFromLogicalKey(LogicalKeyboardKey logical) {
    final id = logical.keyId;
    if (id >= LogicalKeyboardKey.digit0.keyId &&
        id <= LogicalKeyboardKey.digit9.keyId) {
      return 0x30 + (id - LogicalKeyboardKey.digit0.keyId);
    }
    if (id >= LogicalKeyboardKey.keyA.keyId &&
        id <= LogicalKeyboardKey.keyZ.keyId) {
      return 0x41 + (id - LogicalKeyboardKey.keyA.keyId);
    }
    if (id >= LogicalKeyboardKey.f1.keyId &&
        id <= LogicalKeyboardKey.f24.keyId) {
      return 0x70 + (id - LogicalKeyboardKey.f1.keyId);
    }
    return null;
  }

  static BossKeyShortcut? fromKeyEvent(
    KeyEvent event,
    HardwareKeyboard keyboard,
  ) {
    if (isModifierKey(event.logicalKey)) return null;
    final keyCode =
        keyCodeFromPhysicalKey(event.physicalKey) ??
        keyCodeFromLogicalKey(event.logicalKey);
    if (keyCode == null) return null;
    final mods = modifiersFromKeyboard(keyboard);
    return BossKeyShortcut(mods, keyCode);
  }

  bool matchesEvent(KeyEvent event, HardwareKeyboard keyboard) {
    final parsed = fromKeyEvent(event, keyboard);
    return parsed != null && parsed == this;
  }

  @override
  bool operator ==(Object other) =>
      other is BossKeyShortcut &&
      other.modifiers == modifiers &&
      other.keyCode == keyCode;

  @override
  int get hashCode => Object.hash(modifiers, keyCode);
}
