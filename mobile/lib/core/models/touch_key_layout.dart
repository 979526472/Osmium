import 'dart:math';

import 'package:osmium_mobile/core/constants/osmium_strings.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

export 'package:osmium_mobile/core/models/touch_key_catalog.dart';

/// What a virtual on-screen button does when it is used (#11).
enum TouchButtonAction {
  /// A single key, e.g. "F" or "Space".
  key,

  /// A key combination, e.g. Ctrl+C.
  combo,

  mouse,

  /// A virtual stick mapped to up to four direction keys, e.g. WASD.
  joystick,

  wheelUp('WheelUp'),
  wheelDown('WheelDown'),
  toggleVisibility('ToggleMappedButtons');

  const TouchButtonAction([this.commandKey]);

  final String? commandKey;

  bool get canHold => commandKey == null && this != joystick;

  static TouchButtonAction decode(int index, String keyLabel) {
    if (index == key.index) {
      for (final action in values) {
        if (action.commandKey == keyLabel) return action;
      }
    }
    return index >= 0 && index <= joystick.index ? values[index] : key;
  }
}

/// One virtual button of a touch layout.
class TouchButtonSpec {
  static const double minSize = 0.04;
  static const double maxSize = 0.4;
  static const int maxLabelLength = 32;
  static const int maxComboKeys = 6;
  static final _unsafeText = RegExp(
    r'[\p{Cc}\p{Cs}\p{Bidi_Control}\p{Zl}\p{Zp}]',
    unicode: true,
  );
  static final _visibleText = RegExp(
    r'[^\s\p{Default_Ignorable_Code_Point}]',
    unicode: true,
  );
  static final _languages = AppLocalizations.supportedLocales
      .map(lookupAppLocalizations)
      .toList(growable: false);

  static bool validLabel(String text) =>
      text.length <= maxLabelLength &&
      _visibleText.hasMatch(text) &&
      !_unsafeText.hasMatch(text);

  const TouchButtonSpec({
    required this.id,
    required this.label,
    required this.action,
    this.keyLabel = '',
    this.comboLabels = const <String>[],
    this.mouseButton = 0,
    this.stickLabels = const <String>[],
    this.sprintShift = false,
    this.stickAsWheel = false,
    this.toggle = false,
    this._aimDrag,
    this.x = 0.5,
    this.y = 0.85,
    this.size = 0.12,
    this.opacity = 0.85,
  });

  /// Stable id, so a button keeps its identity while it is edited.
  final String id;

  /// Text drawn on the button.
  final String label;
  final TouchButtonAction action;

  String _defaultLabel(AppLocalizations strings) => touchBindingLabel(
    strings,
    action,
    keyLabel: keyLabel,
    comboLabels: comboLabels,
    mouseButton: mouseButton,
  );

  String get defaultLabel => _defaultLabel(OsmiumI18n.current);
  bool get hasCustomLabel =>
      label.isNotEmpty &&
      !_languages.any((strings) => label == _defaultLabel(strings));

  /// Key label for [TouchButtonAction.key].
  final String keyLabel;

  final List<String> comboLabels;

  /// Mouse button id for [TouchButtonAction.mouse].
  final int mouseButton;

  /// Direction labels for [TouchButtonAction.joystick]: up, left, down, right.
  final List<String> stickLabels;

  /// Joystick only: hold Shift while any direction is pushed (sprint).
  final bool sprintShift;

  /// Joystick only: hold the middle mouse button while steering.
  final bool stickAsWheel;
  final bool toggle;
  final bool? _aimDrag;
  bool get canAimDrag =>
      action.canHold || (action == TouchButtonAction.joystick && !stickAsWheel);
  bool get aimDrag => canAimDrag && (_aimDrag ?? action.canHold);

  /// Normalized position inside the picture area.
  final double x;
  final double y;

  /// Normalized diameter of the button.
  final double size;

  /// Opacity of the button, 0.2 .. 1.
  final double opacity;

  TouchButtonSpec copyWith({
    String? id,
    String? label,
    TouchButtonAction? action,
    String? keyLabel,
    List<String>? comboLabels,
    int? mouseButton,
    List<String>? stickLabels,
    bool? sprintShift,
    bool? stickAsWheel,
    bool? toggle,
    bool? aimDrag,
    double? x,
    double? y,
    double? size,
    double? opacity,
  }) {
    return TouchButtonSpec(
      id: id ?? this.id,
      label: label ?? this.label,
      action: action ?? this.action,
      keyLabel: keyLabel ?? this.keyLabel,
      comboLabels: comboLabels ?? this.comboLabels,
      mouseButton: mouseButton ?? this.mouseButton,
      stickLabels: stickLabels ?? this.stickLabels,
      sprintShift: sprintShift ?? this.sprintShift,
      stickAsWheel: stickAsWheel ?? this.stickAsWheel,
      toggle: toggle ?? this.toggle,
      aimDrag: aimDrag ?? _aimDrag,
      x: x ?? this.x,
      y: y ?? this.y,
      size: size ?? this.size,
      opacity: opacity ?? this.opacity,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'action': action.commandKey == null
        ? action.index
        : TouchButtonAction.key.index,
    'keyLabel': action.commandKey ?? keyLabel,
    'comboLabels': comboLabels,
    'mouseButton': mouseButton,
    'stickLabels': stickLabels,
    'sprintShift': sprintShift,
    'stickAsWheel': stickAsWheel,
    if (toggle) 'toggle': true,
    if (_aimDrag != null) 'aimDrag': _aimDrag,
    'x': x,
    'y': y,
    'size': size,
    'opacity': opacity,
  };

  factory TouchButtonSpec.fromJson(Map<String, dynamic> json) {
    final actionIndex = (json['action'] as num?)?.toInt() ?? 0;
    final keyLabel = (json['keyLabel'] ?? '').toString();
    final action = TouchButtonAction.decode(actionIndex, keyLabel);
    final aimDrag = json['aimDrag'];
    final button = TouchButtonSpec(
      id: (json['id'] ?? '').toString(),
      label: (json['label'] ?? '').toString().trim(),
      action: action,
      keyLabel: action.commandKey == null ? keyLabel : '',
      comboLabels: _stringList(json['comboLabels'], maxComboKeys),
      mouseButton: (json['mouseButton'] as num?)?.toInt() ?? 0,
      stickLabels: _stringList(json['stickLabels'], 4),
      sprintShift: json['sprintShift'] == true,
      stickAsWheel: json['stickAsWheel'] == true,
      toggle: json['toggle'] == true,
      aimDrag: aimDrag is bool ? aimDrag : null,
      x: ((json['x'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0).toDouble(),
      y: ((json['y'] as num?)?.toDouble() ?? 0.85).clamp(0.0, 1.0).toDouble(),
      size: ((json['size'] as num?)?.toDouble() ?? 0.12)
          .clamp(minSize, maxSize)
          .toDouble(),
      opacity: ((json['opacity'] as num?)?.toDouble() ?? 0.85)
          .clamp(0.2, 1.0)
          .toDouble(),
    );
    return button.label.isEmpty
        ? button.copyWith(label: button.defaultLabel)
        : button;
  }

  static List<String> _stringList(dynamic raw, int limit) {
    if (raw is! List) return const <String>[];
    return raw.take(limit).map((e) => e.toString()).toList();
  }
}

/// A named set of virtual buttons the user can switch between.
class TouchLayoutPreset {
  static const int maxSaved = 100;
  static const int maxAccountSaved = 10000;
  static const int cloudPageSize = 30;
  static const int maxBytes = 16 * 1024;
  static const int maxButtons = 100;
  static const int maxNameLength = 48;

  const TouchLayoutPreset({
    required this.id,
    required this.name,
    this.buttons = const <TouchButtonSpec>[],
    this.builtIn = false,
  });

  final String id;
  final String name;
  final List<TouchButtonSpec> buttons;

  /// Built-in presets cannot be deleted; copy them to make an editable one.
  final bool builtIn;

  static String newId() {
    final random = Random.secure();
    return 'preset-${List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join()}';
  }

  TouchLayoutPreset duplicate({String? id, String? name}) => TouchLayoutPreset(
    id: id ?? newId(),
    name: name ?? this.name,
    buttons: [
      for (var i = 0; i < buttons.length; i++)
        buttons[i].copyWith(id: 'button-${i + 1}'),
    ],
  );

  TouchLayoutPreset copyWith({
    String? id,
    String? name,
    List<TouchButtonSpec>? buttons,
    bool? builtIn,
  }) {
    return TouchLayoutPreset(
      id: id ?? this.id,
      name: name ?? this.name,
      buttons: buttons ?? this.buttons,
      builtIn: builtIn ?? this.builtIn,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'buttons': buttons.map((b) => b.toJson()).toList(),
    'builtIn': builtIn,
  };

  factory TouchLayoutPreset.fromJson(Map<String, dynamic> json) {
    final raw = json['buttons'];
    final buttons = <TouchButtonSpec>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          buttons.add(
            TouchButtonSpec.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return TouchLayoutPreset(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      buttons: buttons,
      builtIn: json['builtIn'] == true,
    );
  }
}

class TouchLayoutSnapshot {
  const TouchLayoutSnapshot(
    this.revision,
    this.presets, {
    required this.total,
    required this.paged,
    this.nextCursor,
    this.degraded = false,
  });

  final int revision;
  final List<TouchLayoutPreset> presets;
  final int total;
  final bool paged;
  final String? nextCursor;
  final bool degraded;

  factory TouchLayoutSnapshot.fromJson(Map<String, dynamic> json) {
    final revision = json['revision'];
    final presets = json['presets'];
    final total = json['total'];
    final cursor = json['next_cursor'];
    final paged = total is int;
    if (revision is! int ||
        revision < 0 ||
        presets is! List ||
        presets.length > (paged ? TouchLayoutPreset.cloudPageSize : TouchLayoutPreset.maxSaved) ||
        (total is int && (total < presets.length || total > TouchLayoutPreset.maxAccountSaved)) ||
        (cursor != null && (cursor is! String || cursor.length > 256))) {
      throw const FormatException('Invalid touch layout snapshot');
    }
    return TouchLayoutSnapshot(
      revision,
      [
        for (final item in presets)
          TouchLayoutPreset.fromJson(Map<String, dynamic>.from(item as Map)),
      ],
      total: total is int ? total : presets.length,
      paged: paged,
      nextCursor: cursor as String?,
      degraded: json['degraded'] == true,
    );
  }
}

/// Default direction labels of a virtual stick.
const List<String> touchStickPalette = <String>['W', 'A', 'S', 'D'];

String touchBindingLabel(
  AppLocalizations strings,
  TouchButtonAction action, {
  required String keyLabel,
  required List<String> comboLabels,
  required int mouseButton,
}) {
  switch (action) {
    case TouchButtonAction.key:
      return keyLabel.isEmpty ? strings.unbound : keyLabel;
    case TouchButtonAction.combo:
      if (comboLabels.isEmpty) return strings.unbound;
      final text = comboLabels.join('+');
      const limit = TouchButtonSpec.maxLabelLength;
      if (text.length <= limit) return text;
      var end = limit - 1;
      if ((text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
      return '${text.substring(0, end)}…';
    case TouchButtonAction.mouse:
      return switch (mouseButton) {
        1 => strings.shortMouseLeft,
        2 => strings.shortMouseMiddle,
        3 => strings.shortMouseRight,
        4 => 'X1',
        5 => 'X2',
        _ => strings.unbound,
      };
    case TouchButtonAction.joystick:
      return strings.joystick;
    case TouchButtonAction.wheelUp:
      return strings.touchWheelUp;
    case TouchButtonAction.wheelDown:
      return strings.touchWheelDown;
    case TouchButtonAction.toggleVisibility:
      return strings.touchToggleButtons;
  }
}

/// Short description of a button, used by the layout editor.
String describeTouchButton(TouchButtonSpec button) {
  switch (button.action) {
    case TouchButtonAction.key:
      return button.keyLabel.isEmpty ? OsmiumStrings.unbound : button.keyLabel;
    case TouchButtonAction.combo:
      return button.comboLabels.isEmpty
          ? OsmiumStrings.unbound
          : button.comboLabels.join(' + ');
    case TouchButtonAction.mouse:
      switch (button.mouseButton) {
        case 1:
          return OsmiumStrings.mouseLeft;
        case 2:
          return OsmiumStrings.mouseMiddle;
        case 3:
          return OsmiumStrings.mouseRight;
        case 4:
          return OsmiumStrings.mouseX1;
        case 5:
          return OsmiumStrings.mouseX2;
        default:
          return OsmiumStrings.unbound;
      }
    case TouchButtonAction.joystick:
      final dirs = button.stickLabels.isEmpty
          ? OsmiumStrings.joystick
          : button.stickLabels.join(' / ');
      final mods = <String>[
        if (button.sprintShift) 'Shift',
        if (button.stickAsWheel) OsmiumStrings.wheelKey,
      ];
      return mods.isEmpty ? dirs : '$dirs + ${mods.join(' + ')}';
    case TouchButtonAction.wheelUp:
      return OsmiumStrings.touchWheelUp;
    case TouchButtonAction.wheelDown:
      return OsmiumStrings.touchWheelDown;
    case TouchButtonAction.toggleVisibility:
      return OsmiumStrings.touchToggleButtons;
  }
}
