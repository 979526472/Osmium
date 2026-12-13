import 'package:flutter/services.dart' show PhysicalKeyboardKey;
import 'package:osmium_mobile/core/constants/osmium_constants.dart';

enum TouchKeyGroup {
  all,
  main,
  modifiers,
  symbols,
  navigation,
  function,
  numpad,
  media,
  browser,
  inputMethod,
  extra;

  List<TouchKeyGroup> get sections =>
      this == all ? _groups.keys.toList(growable: false) : [this];

  Iterable<String> get labels => this == all
      ? _groups.values.expand((group) => group.keys)
      : _groups[this]!.keys;
}

final _quickKeys = <String, WinKeySpec>{
  'Shift': WinKeys.lShift,
  'Alt': WinKeys.lAlt,
  '`': WinKeys.byLabel['`']!,
  'Ctrl': WinKeys.lCtrl,
  'Win': WinKeys.lWin,
};

Iterable<String> get touchQuickKeys => _quickKeys.keys;

final _alphaNumeric = RegExp(r'^[A-Z0-9]$');

final _groups = <TouchKeyGroup, Map<String, WinKeySpec>>{
  TouchKeyGroup.main: {
    for (final key in WinKeys.byLabel.entries)
      if (_alphaNumeric.hasMatch(key.key)) key.key: key.value,
    'Space': WinKeys.space,
    'Esc': WinKeys.esc,
    'Enter': WinKeys.enter,
    'Tab': WinKeys.tab,
    'Backspace': WinKeys.backspace,
    'CapsLock': WinKeys.capsLock,
  },
  TouchKeyGroup.modifiers: const {
    'LShift': WinKeys.lShift,
    'RShift': WinKeys.rShift,
    'LAlt': WinKeys.lAlt,
    'RAlt': WinKeys.rAlt,
    'LCtrl': WinKeys.lCtrl,
    'RCtrl': WinKeys.rCtrl,
    'LWin': WinKeys.lWin,
    'RWin': WinKeys.rWin,
    'Menu': WinKeys.contextMenu,
  },
  TouchKeyGroup.symbols: {
    for (final key in WinKeys.byLabel.entries)
      if (!_alphaNumeric.hasMatch(key.key)) key.key: key.value,
    'OEM102': const WinKeySpec(vk: 0xE2, scan: 0x56),
    'OEM8': const WinKeySpec(vk: 0xDF, scan: 0),
  },
  TouchKeyGroup.navigation: const {
    'Up': WinKeys.arrowUp,
    'Down': WinKeys.arrowDown,
    'Left': WinKeys.arrowLeft,
    'Right': WinKeys.arrowRight,
    'Insert': WinKeys.insert,
    'Delete': WinKeys.delete,
    'Home': WinKeys.home,
    'End': WinKeys.end,
    'PageUp': WinKeys.pageUp,
    'PageDown': WinKeys.pageDown,
    'PrintScreen': WinKeys.printScreen,
    'ScrollLock': WinKeys.scrollLock,
    'Pause': WinKeys.pause,
    'Break': WinKeySpec(vk: 0x03, scan: 0x46, isExtended: true),
  },
  TouchKeyGroup.function: const {
    'F1': WinKeys.f1,
    'F2': WinKeys.f2,
    'F3': WinKeys.f3,
    'F4': WinKeys.f4,
    'F5': WinKeys.f5,
    'F6': WinKeys.f6,
    'F7': WinKeys.f7,
    'F8': WinKeys.f8,
    'F9': WinKeys.f9,
    'F10': WinKeys.f10,
    'F11': WinKeys.f11,
    'F12': WinKeys.f12,
    'F13': WinKeySpec(vk: 0x7C, scan: 0x64),
    'F14': WinKeySpec(vk: 0x7D, scan: 0x65),
    'F15': WinKeySpec(vk: 0x7E, scan: 0x66),
    'F16': WinKeySpec(vk: 0x7F, scan: 0x67),
    'F17': WinKeySpec(vk: 0x80, scan: 0x68),
    'F18': WinKeySpec(vk: 0x81, scan: 0x69),
    'F19': WinKeySpec(vk: 0x82, scan: 0x6A),
    'F20': WinKeySpec(vk: 0x83, scan: 0x6B),
    'F21': WinKeySpec(vk: 0x84, scan: 0x6C),
    'F22': WinKeySpec(vk: 0x85, scan: 0x6D),
    'F23': WinKeySpec(vk: 0x86, scan: 0x6E),
    'F24': WinKeySpec(vk: 0x87, scan: 0x76),
  },
  TouchKeyGroup.numpad: {
    'NumLock': WinKeys.numLock,
    'Num0': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad0)!,
    'Num1': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad1)!,
    'Num2': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad2)!,
    'Num3': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad3)!,
    'Num4': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad4)!,
    'Num5': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad5)!,
    'Num6': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad6)!,
    'Num7': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad7)!,
    'Num8': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad8)!,
    'Num9': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpad9)!,
    'Num.': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpadDecimal)!,
    'Num/': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpadDivide)!,
    'Num*': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpadMultiply)!,
    'Num-': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpadSubtract)!,
    'Num+': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpadAdd)!,
    'NumEnter': WinKeys.fromPhysicalKey(PhysicalKeyboardKey.numpadEnter)!,
    'NumEqual': const WinKeySpec(vk: 0x92, scan: 0),
    'NumSeparator': const WinKeySpec(vk: 0x6C, scan: 0),
    'Clear': const WinKeySpec(vk: 0x0C, scan: 0x4C),
  },
  TouchKeyGroup.media: const {
    'Mute': WinKeySpec(vk: 0xAD, scan: 0x20, isExtended: true),
    'VolumeDown': WinKeySpec(vk: 0xAE, scan: 0x2E, isExtended: true),
    'VolumeUp': WinKeySpec(vk: 0xAF, scan: 0x30, isExtended: true),
    'PrevTrack': WinKeySpec(vk: 0xB1, scan: 0x10, isExtended: true),
    'NextTrack': WinKeySpec(vk: 0xB0, scan: 0x19, isExtended: true),
    'MediaStop': WinKeySpec(vk: 0xB2, scan: 0x24, isExtended: true),
    'PlayPause': WinKeySpec(vk: 0xB3, scan: 0x22, isExtended: true),
    'LaunchMail': WinKeySpec(vk: 0xB4, scan: 0x6C, isExtended: true),
    'MediaSelect': WinKeySpec(vk: 0xB5, scan: 0x6D, isExtended: true),
    'LaunchApp1': WinKeySpec(vk: 0xB6, scan: 0x6B, isExtended: true),
    'LaunchApp2': WinKeySpec(vk: 0xB7, scan: 0x21, isExtended: true),
  },
  TouchKeyGroup.browser: const {
    'BrowserBack': WinKeySpec(vk: 0xA6, scan: 0x6A, isExtended: true),
    'BrowserForward': WinKeySpec(vk: 0xA7, scan: 0x69, isExtended: true),
    'BrowserRefresh': WinKeySpec(vk: 0xA8, scan: 0x67, isExtended: true),
    'BrowserStop': WinKeySpec(vk: 0xA9, scan: 0x68, isExtended: true),
    'BrowserSearch': WinKeySpec(vk: 0xAA, scan: 0x65, isExtended: true),
    'BrowserFavorites': WinKeySpec(vk: 0xAB, scan: 0x66, isExtended: true),
    'BrowserHome': WinKeySpec(vk: 0xAC, scan: 0x32, isExtended: true),
  },
  TouchKeyGroup.inputMethod: const {
    'Kana/Hangul': WinKeySpec(vk: 0x15, scan: 0x00),
    'IMEOn': WinKeySpec(vk: 0x16, scan: 0x00),
    'Junja': WinKeySpec(vk: 0x17, scan: 0x00),
    'Final': WinKeySpec(vk: 0x18, scan: 0x00),
    'Kanji/Hanja': WinKeySpec(vk: 0x19, scan: 0x00),
    'IMEOff': WinKeySpec(vk: 0x1A, scan: 0x00),
    'Convert': WinKeySpec(vk: 0x1C, scan: 0x00),
    'NonConvert': WinKeySpec(vk: 0x1D, scan: 0x00),
    'Accept': WinKeySpec(vk: 0x1E, scan: 0x00),
    'ModeChange': WinKeySpec(vk: 0x1F, scan: 0x00),
  },
  TouchKeyGroup.extra: const {
    'Select': WinKeySpec(vk: 0x29, scan: 0x00),
    'Print': WinKeySpec(vk: 0x2A, scan: 0x00),
    'Execute': WinKeySpec(vk: 0x2B, scan: 0x00),
    'Help': WinKeySpec(vk: 0x2F, scan: 0x00),
    'Attn': WinKeySpec(vk: 0xF6, scan: 0x00),
    'CrSel': WinKeySpec(vk: 0xF7, scan: 0x00),
    'ExSel': WinKeySpec(vk: 0xF8, scan: 0x00),
    'EraseEOF': WinKeySpec(vk: 0xF9, scan: 0x00),
    'Play': WinKeySpec(vk: 0xFA, scan: 0x00),
    'Zoom': WinKeySpec(vk: 0xFB, scan: 0x00),
    'PA1': WinKeySpec(vk: 0xFD, scan: 0x00),
    'OEMClear': WinKeySpec(vk: 0xFE, scan: 0x00),
    'Sleep': WinKeySpec(vk: 0x5F, scan: 0x5F, isExtended: true),
  },
};

final _keysByName = <String, WinKeySpec>{
  for (final group in [_quickKeys, ..._groups.values])
    for (final entry in group.entries) entry.key.toLowerCase(): entry.value,
  'control': WinKeys.lCtrl,
  'meta': WinKeys.lWin,
  'escape': WinKeys.esc,
  'return': WinKeys.enter,
  'backquote': WinKeys.byLabel['`']!,
  'backtick': WinKeys.byLabel['`']!,
  'grave': WinKeys.byLabel['`']!,
  'pgup': WinKeys.pageUp,
  'pgdn': WinKeys.pageDown,
  'del': WinKeys.delete,
  'ins': WinKeys.insert,
  'prtsc': WinKeys.printScreen,
};

WinKeySpec? resolveTouchKey(String label) =>
    _keysByName[label.trim().toLowerCase()];
