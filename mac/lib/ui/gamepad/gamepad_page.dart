import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_glass/macos_glass.dart';
import 'package:macos_ui/macos_ui.dart';

import '../../core/strings.dart';
import '../theme/osmium_typography.dart';
import '../../core/models/gamepad_mapping.dart';
import '../../services/engine/platform_bridge.dart';
import '../../state/app_controller.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';

/// Mirrors the Windows GamepadMapperPage: controller picker, the visual
/// mapping card (click a part, then press a physical input to bind it), the
/// mapping preview row, and the controller-behaviour switches.
class GamepadPage extends ConsumerStatefulWidget {
  const GamepadPage({super.key});

  @override
  ConsumerState<GamepadPage> createState() => _GamepadPageState();
}

/// Windows part names (Gamepad_Part_*) keyed by [GamepadMapping] output.
Map<String, String> get _partNames => {
  'A': appStrings.buttonA,
  'B': appStrings.buttonB,
  'X': appStrings.buttonX,
  'Y': appStrings.buttonY,
  'LB': appStrings.leftBumperLb,
  'RB': appStrings.rightBumperRb,
  'LT': appStrings.leftTriggerLt,
  'RT': appStrings.rightTriggerRt,
  '返回': appStrings.viewBack,
  '主页': appStrings.guide,
  '开始': appStrings.menuStart,
  'L3': appStrings.leftStickClickL3,
  'R3': appStrings.rightStickClickR3,
  'LX': appStrings.leftStickXAxis,
  'LY': appStrings.leftStickYAxis,
  'RX': appStrings.rightStickXAxis,
  'RY': appStrings.rightStickYAxis,
  '↑': appStrings.dPadUp,
  '↓': appStrings.dPadDown,
  '←': appStrings.dPadLeft,
  '→': appStrings.dPadRight,
};

String _partName(String key) {
  if (key.startsWith('-')) return appStrings.invertedAxis(_partName(key.substring(1)));
  return _partNames[key] ?? key;
}

class _GamepadPageState extends ConsumerState<GamepadPage> {
  final _states = <int, NativeGamepadEvent>{};
  List<GamepadInfo> _devices = [];
  int _selected = 0;
  StreamSubscription<NativeInputEvent>? _sub;

  String? _listening;
  int _baseMask = 0;
  List<int> _baseAxes = List.filled(6, 0);
  String _status = '';

  @override
  void initState() {
    super.initState();
    _sub = ref.read(platformBridgeProvider).events.listen((e) {
      if (e is! NativeGamepadEvent || !mounted) return;
      final known = _states.containsKey(e.controllerIndex);
      setState(() {
        if (e.connected) {
          _states[e.controllerIndex] = e;
        } else {
          _states.remove(e.controllerIndex);
        }
      });
      if (e.connected && e.controllerIndex == _selected) _detect(e);
      if (known != e.connected) unawaited(_refresh());
    });
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final devices = await ref.read(platformBridgeProvider).listGamepads();
    if (!mounted) return;
    setState(() {
      _devices = devices;
      if (!devices.any((d) => d.index == _selected)) {
        _selected = devices.firstOrNull?.index ?? 0;
        _listening = null;
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String get _selectedProfile =>
      _devices
          .where((device) => device.index == _selected)
          .firstOrNull
          ?.profile ??
      '';

  static List<int> _axesOf(NativeGamepadEvent? e) => [
    e?.leftThumbX ?? 0,
    e?.leftThumbY ?? 0,
    e?.rightThumbX ?? 0,
    e?.rightThumbY ?? 0,
    (e?.leftTrigger ?? 0) * 128,
    (e?.rightTrigger ?? 0) * 128,
  ];

  void _toggleListen(String output) {
    setState(() {
      if (_listening == output) {
        _listening = null;
        _status = '';
        return;
      }
      final state = _states[_selected];
      _listening = output;
      _baseMask = state?.buttonsMask ?? 0;
      _baseAxes = _axesOf(state);
    });
  }

  void _detect(NativeGamepadEvent e) {
    final target = _listening;
    if (target == null) return;
    String? input;
    final pressed = e.buttonsMask & ~_baseMask;
    for (final entry in GamepadMapping.buttons.entries) {
      if (pressed & entry.value != 0) {
        input = entry.key;
        break;
      }
    }
    if (input == null) {
      final now = _axesOf(e);
      for (var i = 0; i < now.length; i++) {
        final delta = now[i] - _baseAxes[i];
        if (delta.abs() < 16000 || (i >= 4 && delta < 0)) continue;
        final axis = GamepadMapping.axes[i];
        input = delta < 0 ? '-$axis' : axis;
        break;
      }
    }
    if (input == null) return;
    final app = ref.read(appControllerProvider);
    final mapping = {
      ...app.settings.bindingsForGamepad(_selectedProfile),
      target: input,
    };
    setState(() {
      _listening = null;
      _status = appStrings.gamepadBindingAssigned(_partName(target), _partName(input!));
    });
    unawaited(_save(app, GamepadMapping.decode(mapping)));
  }

  void _clearBinding() {
    final target = _listening;
    if (target == null) return;
    final app = ref.read(appControllerProvider);
    final mapping = {
      ...app.settings.bindingsForGamepad(_selectedProfile),
      target: '',
    };
    setState(() {
      _listening = null;
      _status = appStrings.gamepadBindingCleared(_partName(target));
    });
    unawaited(_save(app, GamepadMapping.decode(mapping)));
  }

  Future<void> _reset(AppController app) async {
    final profile = _selectedProfile;
    if (!await showOsmiumConfirm(
          context,
          title: appStrings.restoreTheDefaultLayout,
          confirmLabel: appStrings.restore,
          destructive: true,
        ) ||
        !mounted ||
        profile != _selectedProfile) {
      return;
    }
    setState(() {
      _listening = null;
      _status = '';
    });
    await _save(app, const {});
    if (mounted) OsmiumToast.show(context, appStrings.resetToStandardControllerLayout);
  }

  Future<void> _save(AppController app, Map<String, String> edited) {
    final profile = _selectedProfile;
    final settings = app.settings;
    return app.updateSettings(
      profile.isEmpty
          ? settings.copyWith(gamepadBindings: edited)
          : settings.copyWith(
              gamepadProfiles: {...settings.gamepadProfiles, profile: edited},
            ),
    );
  }

  Future<void> _editRawBindings(AppController app, String initial) async {
    final profile = _selectedProfile;
    Map<String, String>? bindings;
    final result = await showOsmiumTextInput(
      context,
      title: appStrings.editMappingText,
      initial: initial,
      placeholder: 'A:B, LY:-LY, RB:',
      confirmLabel: appStrings.actionSave,
      maxLength: 512,
      validate: (text) {
        try {
          bindings = GamepadMapping.parseText(text);
          return null;
        } on FormatException {
          return appStrings.mappingPairHint;
        }
      },
    );
    if (result != null && mounted && profile == _selectedProfile) {
      await _save(app, bindings!);
    }
  }

  Future<void> _editBindings(AppController app) async {
    final profile = _selectedProfile;
    final mapping = Map<String, String>.of(
      app.settings.bindingsForGamepad(profile),
    );
    final edited = await showMacosSheet<Map<String, String>>(
      context: context,
      builder: (context) => MacosSheet(
        child: StatefulBuilder(
          builder: (context, setSheetState) {
            final inputs = {
              '': appStrings.notLinked,
              for (final b in GamepadMapping.buttons.keys) b: b,
              for (final a in GamepadMapping.axes) a: a,
              for (final a in GamepadMapping.axes) '-$a': appStrings.invertedAxis(a),
            };
            return SizedBox(
              width: 440,
              height: 420,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  spacing: 8,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ListView(
                        children: [
                          for (final output in [
                            ...GamepadMapping.buttons.keys,
                            ...GamepadMapping.axes,
                          ])
                            PopupRow(
                              title: output,
                              value: mapping[output] ?? output,
                              options: inputs,
                              onChanged: (input) =>
                                  setSheetState(() => mapping[output] = input),
                            ),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 8,
                      children: [
                        OsmiumButton(
                          secondary: true,
                          onPressed: () => setSheetState(mapping.clear),
                          child: OsmiumText(appStrings.themeColorReset),
                        ),
                        OsmiumButton(
                          secondary: true,
                          onPressed: () => Navigator.of(context).pop(),
                          child: OsmiumText(appStrings.actionCancel),
                        ),
                        OsmiumButton(
                          onPressed: () =>
                              Navigator.of(context)
                                  .pop(GamepadMapping.decode(mapping)),
                          child: OsmiumText(appStrings.actionSave),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    if (edited != null && mounted && profile == _selectedProfile) {
      await _save(app, edited);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final s = app.settings;
    final bindings = s.bindingsForGamepad(_selectedProfile);
    final state = _states[_selected];
    final (buttons, lx, ly, rx, ry, lt, rt) = GamepadMapping(bindings).apply(
      mask: state?.buttonsMask ?? 0,
      lx: state?.leftThumbX ?? 0,
      ly: state?.leftThumbY ?? 0,
      rx: state?.rightThumbX ?? 0,
      ry: state?.rightThumbY ?? 0,
      lt: state?.leftTrigger ?? 0,
      rt: state?.rightTrigger ?? 0,
    );
    final live = _LiveState(
      buttons: buttons,
      lx: lx,
      ly: ly,
      rx: rx,
      ry: ry,
      lt: lt,
      rt: rt,
    );
    final secondary = OsmiumMacTheme.secondaryText(context);
    final preview = bindings.entries
        .map((e) => '${e.key}:${e.value}')
        .join(', ');

    return OsmiumPage(
      title: context.l10n.gamepadMapper,
      spacing: 14,
      actions: [
        OsmiumButton(
          secondary: true,
          onPressed: () => _reset(app),
          child: OsmiumText(context.l10n.restoreDefaults),
        ),
        OsmiumButton(
          secondary: true,
          onPressed: _refresh,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(CupertinoIcons.refresh, size: 14),
              OsmiumText(context.l10n.refresh),
            ],
          ),
        ),
      ],
      children: [
        SettingsGroup(
          children: [
            if (_devices.isEmpty)
              PopupRow<int>(
                icon: CupertinoIcons.game_controller,
                title: context.l10n.controller,
                value: -1,
                options: {-1: context.l10n.noControllerDetected},
                onChanged: null,
              )
            else
              PopupRow<int>(
                icon: CupertinoIcons.game_controller,
                title: context.l10n.controller,
                value: _selected,
                options: {
                  for (final d in _devices) d.index: '#${d.index} ${d.name}',
                },
                onChanged: (v) => setState(() {
                  _selected = v;
                  _listening = null;
                }),
              ),
          ],
        ),
        OsmiumCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              SizedBox(
                height: kOsmiumControlHeight,
                child: Row(
                  spacing: 10,
                  children: [
                    OsmiumText(
                      context.l10n.visualControllerMapperLiveTester,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (s.swapFaceButtons)
                      StatusPill(
                        label: context.l10n.aBXYFaceSwapActive,
                        color: OsmiumMacTheme.brand(context),
                      ),
                    const Spacer(),
                    if (_listening != null) ...[
                      OsmiumButton(
                        secondary: true,
                        onPressed: _clearBinding,
                        child: OsmiumText(context.l10n.clearBinding),
                      ),
                      OsmiumButton(
                        secondary: true,
                        onPressed: () => setState(() {
                          _listening = null;
                          _status = '';
                        }),
                        child: OsmiumText(context.l10n.cancel),
                      ),
                    ],
                  ],
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: _subtleFill(context),
                  border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: OsmiumText(
                    _listening == null
                        ? context.l10n.gamepadTestHint
                        : context.l10n.gamepadListening(_partName(_listening!)),
                    style: TextStyle(fontSize: 12, color: secondary),
                  ),
                ),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 306),
                  child: FittedBox(
                    child: _ControllerDiagram(
                      live: live,
                      bindings: bindings,
                      swapFace: s.swapFaceButtons,
                      listening: _listening,
                      onTap: _toggleListen,
                    ),
                  ),
                ),
              ),
              Container(height: 1, color: OsmiumMacTheme.divider(context)),
              Row(
                spacing: 10,
                children: [
                  OsmiumText(
                    context.l10n.generatedMapping,
                    style: TextStyle(fontSize: 12, color: secondary),
                  ),
                  Expanded(child: _PreviewField(text: preview)),
                  OsmiumButton(
                    secondary: true,
                    controlSize: ControlSize.large,
                    onPressed: () => _editRawBindings(app, preview),
                    child: OsmiumText(context.l10n.editText),
                  ),
                  OsmiumButton(
                    controlSize: ControlSize.large,
                    onPressed: () => _editBindings(app),
                    child: OsmiumText(context.l10n.edit),
                  ),
                ],
              ),
              if (_status.isNotEmpty)
                OsmiumText(
                  _status,
                  style: TextStyle(fontSize: 12, color: secondary),
                ),
            ],
          ),
        ),
        SettingsGroup(
          title: context.l10n.controllerBehavior,
          children: [
            SwitchRow(
              icon: CupertinoIcons.game_controller,
              title: context.l10n.holdStartForGamepadMouse,
              value: s.gamepadMouse,
              onChanged: (v) =>
                  app.updateSettings(app.settings.copyWith(gamepadMouse: v)),
            ),
            SwitchRow(
              title: context.l10n.multiControllerSupport,
              value: s.multiController,
              onChanged: (v) =>
                  app.updateSettings(s.copyWith(multiController: v)),
            ),
            SwitchRow(
              title: context.l10n.swapABAndXYFaceButtons,
              value: s.swapFaceButtons,
              onChanged: (v) =>
                  app.updateSettings(s.copyWith(swapFaceButtons: v)),
            ),
            SwitchRow(
              title: context.l10n.captureGamepadInBackground,
              value: s.backgroundGamepad,
              onChanged: (v) =>
                  app.updateSettings(s.copyWith(backgroundGamepad: v)),
            ),
          ],
        ),
      ],
    );
  }
}

Color _subtleFill(BuildContext context) => OsmiumMacTheme.isDark(context)
    ? const Color(0x08FFFFFF)
    : const Color(0x08000000);

Color _nodeFill(BuildContext context) => OsmiumMacTheme.isDark(context)
    ? const Color(0x1AFFFFFF)
    : const Color(0xFFFFFFFF);

Widget _glyph(IconData icon, [double size = 9]) => Icon(icon, size: size);

class _PreviewField extends StatelessWidget {
  const _PreviewField({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = GlassTheme.of(context);
    return Container(
      height: kOsmiumControlHeight,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: t.fieldFill,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: t.fieldBorder, width: 0.8),
      ),
      child: OsmiumText(
        text.isEmpty ? '—' : text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          color: text.isEmpty ? t.tertiaryLabel : null,
        ),
      ),
    );
  }
}

class _LiveState {
  const _LiveState({
    required this.buttons,
    required this.lx,
    required this.ly,
    required this.rx,
    required this.ry,
    required this.lt,
    required this.rt,
  });

  final int buttons, lx, ly, rx, ry, lt, rt;

  bool pressed(String output) {
    final mask = GamepadMapping.buttons[output];
    return mask != null && buttons & mask != 0;
  }
}

/// The 640x308 controller canvas from the Windows page, same coordinates.
class _ControllerDiagram extends StatelessWidget {
  const _ControllerDiagram({
    required this.live,
    required this.bindings,
    required this.swapFace,
    required this.listening,
    required this.onTap,
  });

  final _LiveState live;
  final Map<String, String> bindings;
  final bool swapFace;
  final String? listening;
  final ValueChanged<String> onTap;

  /// Bound input shown under a part, or null when it keeps its default.
  String? _tag(String output) {
    final input = bindings[output];
    if (input == null) return null;
    return input.isEmpty ? '—' : input;
  }

  @override
  Widget build(BuildContext context) {
    final ring = OsmiumMacTheme.cardStroke(context);

    Widget node(
      String output,
      double left,
      double top,
      double width,
      double height,
      double radius, {
      String? label,
      Widget? icon,
      bool inline = false,
      double fill = 0,
      Offset offset = Offset.zero,
      double labelSize = 11,
    }) {
      return Positioned(
        left: left + offset.dx,
        top: top + offset.dy,
        width: width,
        height: height,
        child: _PadNode(
          label: label,
          icon: icon,
          tag: _tag(output),
          inline: inline,
          fill: fill,
          radius: radius,
          labelSize: labelSize,
          pressed: live.pressed(output),
          listening: listening == output,
          onTap: () => onTap(output),
        ),
      );
    }

    Widget circle(double left, double top, double size, {double opacity = 1}) =>
        Positioned(
          left: left,
          top: top,
          width: size,
          height: size,
          child: IgnorePointer(
            child: Opacity(
              opacity: opacity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _nodeFill(context),
                  border: Border.all(color: ring, width: 1.5),
                ),
              ),
            ),
          ),
        );

    Offset stick(int x, int y) =>
        Offset((x / 32767).clamp(-1, 1) * 19, (-y / 32767).clamp(-1, 1) * 19);

    String axisLabel(String axis) {
      final tag = _tag(axis);
      return tag == null ? axis : '$axis:$tag';
    }

    String face(String key) => switch (key) {
      'A' when swapFace => 'B',
      'B' when swapFace => 'A',
      'X' when swapFace => 'Y',
      'Y' when swapFace => 'X',
      _ => key,
    };

    return SizedBox(
      width: 640,
      height: 308,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          node(
            'LT',
            96,
            4,
            88,
            30,
            6,
            label: 'LT',
            inline: true,
            fill: live.lt / 255,
          ),
          node('LB', 86, 38, 108, 28, 8, label: 'LB', inline: true),
          node(
            'RT',
            456,
            4,
            88,
            30,
            6,
            label: 'RT',
            inline: true,
            fill: live.rt / 255,
          ),
          node('RB', 446, 38, 108, 28, 8, label: 'RB', inline: true),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _BodyPainter(fill: _subtleFill(context), stroke: ring),
              ),
            ),
          ),
          circle(102, 90, 84),
          node(
            'L3',
            121,
            109,
            46,
            46,
            23,
            label: 'L3',
            offset: stick(live.lx, live.ly),
          ),
          circle(196, 162, 76, opacity: 0.65),
          node(
            '↑',
            221,
            162,
            26,
            26,
            5,
            icon: _glyph(CupertinoIcons.arrowtriangle_up_fill),
          ),
          node(
            '↓',
            221,
            212,
            26,
            26,
            5,
            icon: _glyph(CupertinoIcons.arrowtriangle_down_fill),
          ),
          node(
            '←',
            196,
            187,
            26,
            26,
            5,
            icon: _glyph(CupertinoIcons.arrowtriangle_left_fill),
          ),
          node(
            '→',
            246,
            187,
            26,
            26,
            5,
            icon: _glyph(CupertinoIcons.arrowtriangle_right_fill),
          ),
          node(
            '返回',
            246,
            118,
            34,
            34,
            17,
            icon: _glyph(CupertinoIcons.square_on_square, 13),
          ),
          node(
            '主页',
            299,
            106,
            42,
            42,
            21,
            icon: const Icon(CupertinoIcons.game_controller, size: 17),
          ),
          node(
            '开始',
            360,
            118,
            34,
            34,
            17,
            icon: _glyph(CupertinoIcons.line_horizontal_3, 13),
          ),
          circle(366, 158, 84),
          node(
            'R3',
            385,
            177,
            46,
            46,
            23,
            label: 'R3',
            offset: stick(live.rx, live.ry),
          ),
          node('Y', 478, 84, 38, 38, 19, label: face('Y'), labelSize: 12),
          node('X', 442, 118, 38, 38, 19, label: face('X'), labelSize: 12),
          node('B', 514, 118, 38, 38, 19, label: face('B'), labelSize: 12),
          node('A', 478, 152, 38, 38, 19, label: face('A'), labelSize: 12),
          for (final (i, axis) in const ['LX', 'LY', 'RX', 'RY'].indexed)
            Positioned(
              left: 192 + i * 66.0,
              top: 264,
              width: 58,
              height: 28,
              child: _PadNode(
                label: axisLabel(axis),
                radius: 6,
                labelSize: 11,
                weight: FontWeight.w400,
                listening: listening == axis,
                onTap: () => onTap(axis),
              ),
            ),
        ],
      ),
    );
  }
}

class _PadNode extends StatelessWidget {
  const _PadNode({
    this.label,
    this.icon,
    this.tag,
    this.inline = false,
    this.fill = 0,
    required this.radius,
    this.labelSize = 11,
    this.weight = FontWeight.w600,
    this.pressed = false,
    required this.listening,
    required this.onTap,
  });

  final String? label;
  final Widget? icon;
  final String? tag;
  final bool inline;
  final double fill;
  final double radius;
  final double labelSize;
  final FontWeight weight;
  final bool pressed;
  final bool listening;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brand = OsmiumMacTheme.brand(context);
    final fg = pressed ? const Color(0xFFFFFFFF) : null;
    final main =
        (icon == null
            ? null
            : IconTheme.merge(
                data: IconThemeData(
                  color: fg ?? MacosTheme.of(context).typography.body.color,
                ),
                child: icon!,
              )) ??
        OsmiumText(
          label ?? '',
          maxLines: 1,
          style: TextStyle(fontSize: labelSize, fontWeight: weight, color: fg),
        );
    final tagText = tag == null
        ? null
        : Opacity(
            opacity: 0.65,
            child: OsmiumText(
              tag!,
              maxLines: 1,
              style: TextStyle(fontSize: inline ? 10 : 9, color: fg),
            ),
          );
    final content = inline
        ? Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [main, ?tagText],
          )
        : Column(mainAxisSize: MainAxisSize.min, children: [main, ?tagText]);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: pressed ? brand : _nodeFill(context),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: listening ? brand : OsmiumMacTheme.cardStroke(context),
              width: listening ? 2 : 1.5,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (fill > 0)
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fill.clamp(0, 1),
                    child: ColoredBox(color: brand.withValues(alpha: 0.32)),
                  ),
                ),
              content,
            ],
          ),
        ),
      ),
    );
  }
}

class _BodyPainter extends CustomPainter {
  const _BodyPainter({required this.fill, required this.stroke});

  final Color fill;
  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(124, 72)
      ..lineTo(516, 72)
      ..cubicTo(572, 72, 596, 120, 594, 195)
      ..cubicTo(592, 262, 562, 298, 532, 294)
      ..cubicTo(504, 290, 482, 258, 452, 246)
      ..lineTo(188, 246)
      ..cubicTo(158, 258, 136, 290, 108, 294)
      ..cubicTo(78, 298, 48, 262, 46, 195)
      ..cubicTo(44, 120, 68, 72, 124, 72)
      ..close();
    canvas
      ..drawPath(path, Paint()..color = fill)
      ..drawPath(
        path,
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
  }

  @override
  bool shouldRepaint(_BodyPainter old) =>
      old.fill != fill || old.stroke != stroke;
}
