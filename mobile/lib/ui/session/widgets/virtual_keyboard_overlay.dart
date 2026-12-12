import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/ui/session/widgets/keyboard_mode_switcher.dart';

export 'package:osmium_mobile/ui/session/widgets/keyboard_mode_switcher.dart'
    show KeyboardOverlayMode;

/// The OSD uses bottom clearance. The video shares the overlay's origin and
/// can avoid just the floating keyboard's actual bounds.
typedef KeyboardCover = ({double height, Rect? floating});

class VirtualKeyboardOverlay extends StatefulWidget {
  const VirtualKeyboardOverlay({
    super.key,
    required this.mode,
    required this.opacity,
    required this.controller,
    required this.onModeChanged,
    this.phoneImeRequest = 0,
    this.bottomGap = 0,
    this.cover,
  });

  final KeyboardOverlayMode mode;
  final double opacity;
  final RemoteSessionController controller;
  final ValueChanged<KeyboardOverlayMode> onModeChanged;
  final int phoneImeRequest;
  final double bottomGap;
  final ValueNotifier<KeyboardCover>? cover;

  @override
  State<VirtualKeyboardOverlay> createState() => _VirtualKeyboardOverlayState();
}

class _VirtualKeyboardOverlayState extends State<VirtualKeyboardOverlay>
    with SingleTickerProviderStateMixin {
  final TextEditingController _imeCtrl = TextEditingController();
  final FocusNode _imeFocus = FocusNode();
  final PageController _pcPageCtrl = PageController();
  late final _DirectImeClient _directIme;

  bool _comboMode = false;
  final Set<WinKeySpec> _heldModifiers = {};
  Timer? _modifierReleaseTimer;
  int _pcPage = 0;

  late KeyboardOverlayMode _shownMode;
  late final AnimationController _reveal;
  final GlobalKey _barKey = GlobalKey();
  final GlobalKey _floatingKey = GlobalKey();
  double _barHeight = 0;
  Rect? _floatingBounds;
  double _imeInset = 0;
  Alignment _floatingAlignment = const Alignment(0.85, 0.9);
  bool _floatingCollapsed = false;

  @override
  void initState() {
    super.initState();
    _directIme = _DirectImeClient(
      onCommitText: _emitDirectText,
      onBackspace: (count) {
        _tapPcKey(WinKeys.backspace, immediate: true);
        for (var i = 1; i < count; i++) {
          widget.controller.tapKey(WinKeys.backspace, immediate: true);
        }
      },
      onKey: (key) => _tapPcKey(key, immediate: true),
    );
    HardwareKeyboard.instance.addHandler(_directIme.handleKeyEvent);
    _shownMode = widget.mode;
    _reveal =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 240),
            reverseDuration: const Duration(milliseconds: 180),
          )
          ..addListener(_publishCover)
          ..addStatusListener((status) {
            if (status == AnimationStatus.dismissed && mounted) {
              setState(() => _shownMode = KeyboardOverlayMode.none);
            }
          });
    if (widget.mode != KeyboardOverlayMode.none) {
      _reveal.value = 1;
      _requestPhoneIme();
    }
  }

  double get _shown =>
      Curves.easeOutCubic.transform(_reveal.value.clamp(0.0, 1.0));

  void _publishCover() {
    final notifier = widget.cover;
    if (notifier == null) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _publishCover();
      });
      return;
    }
    notifier.value = _shownMode == KeyboardOverlayMode.none || _shown == 0
        ? (height: 0.0, floating: null)
        : (height: _imeInset + _barHeight * _shown, floating: _floatingBounds);
  }

  double _floatingCover(double bottomPadding) {
    if (_floatingCollapsed) return 0;
    final keyboard = _floatingKey.currentContext?.findRenderObject();
    final overlay = context.findRenderObject();
    if (keyboard is! RenderBox || overlay is! RenderBox || !keyboard.hasSize) {
      return 0;
    }
    final bounds =
        keyboard.localToGlobal(Offset.zero, ancestor: overlay) & keyboard.size;
    _floatingBounds = bounds;
    final bottom = overlay.size.height - bottomPadding;
    if (bounds.center.dy < bottom / 2) return 0;
    return math.max(0.0, bottom - bounds.top + widget.bottomGap);
  }

  void _measureBar(double inset, double bottomPadding) {
    if (!mounted) return;
    _imeInset = inset;
    _floatingBounds = null;
    _barHeight = switch (_shownMode) {
      KeyboardOverlayMode.none => 0,
      KeyboardOverlayMode.floatingIme => _floatingCover(bottomPadding),
      _ => (_barKey.currentContext?.size?.height ?? 0) +
          KeyboardModeSwitcher.height +
          widget.bottomGap,
    };
    _publishCover();
  }

  @override
  void didUpdateWidget(covariant VirtualKeyboardOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.mode == oldWidget.mode) {
      if (widget.phoneImeRequest != oldWidget.phoneImeRequest) {
        _requestPhoneIme();
      }
      return;
    }
    _releaseAllModifiers();
    _comboMode = false;
    if (oldWidget.mode == KeyboardOverlayMode.systemIme) _directIme.close();
    if (oldWidget.mode == KeyboardOverlayMode.draft) _imeFocus.unfocus();
    if (widget.mode == KeyboardOverlayMode.none) {
      if (OsmiumMotion.reduced(context)) {
        _reveal.value = 0;
      } else {
        _reveal.reverse();
      }
      return;
    }
    _shownMode = widget.mode;
    _floatingCollapsed = false;
    if (OsmiumMotion.reduced(context)) {
      _reveal.value = 1;
    } else if (!_reveal.isCompleted) {
      _reveal.forward();
    }
    _requestPhoneIme();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_directIme.handleKeyEvent);
    _directIme.close();
    _reveal.dispose();
    _releaseAllModifiers();
    _imeCtrl.dispose();
    _imeFocus.dispose();
    _pcPageCtrl.dispose();
    super.dispose();
  }

  void _requestPhoneIme() {
    final mode = widget.mode;
    if (!mode.usesPhoneIme) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.mode != mode) return;
      if (mode == KeyboardOverlayMode.systemIme) {
        _directIme.open();
      } else if (_imeFocus.hasFocus) {
        unawaited(
          SystemChannels.textInput.invokeMethod<void>('TextInput.show'),
        );
      } else {
        _imeFocus.requestFocus();
      }
    });
  }

  void _emitDirectText(String text) {
    var start = 0;
    for (final match in _imeControlCharacters.allMatches(text)) {
      _sendImeTextChunk(text.substring(start, match.start));
      final key = switch (match[0]) {
        '\b' => WinKeys.backspace,
        '\t' => WinKeys.tab,
        '\x1b' => WinKeys.esc,
        '\x7f' => WinKeys.delete,
        _ => WinKeys.enter,
      };
      _tapPcKey(key, immediate: true);
      start = match.end;
    }
    _sendImeTextChunk(text.substring(start));
  }

  static final _imeControlCharacters = RegExp(r'\r\n|[\r\n\t\b\x1b\x7f]');

  void _sendImeTextChunk(String chunk) {
    if (chunk.isEmpty) return;
    if (chunk.length == 1 &&
        (_heldModifiers.contains(WinKeys.lCtrl) ||
            _heldModifiers.contains(WinKeys.lAlt) ||
            _heldModifiers.contains(WinKeys.lWin))) {
      final key = chunk == ' '
          ? WinKeys.space
          : WinKeys.byLabel[chunk.toUpperCase()];
      if (key != null) {
        _tapPcKey(key, immediate: true);
        return;
      }
    }
    widget.controller.sendUnicodeText(chunk);
  }

  void _toggleModifier(WinKeySpec key) {
    OsmiumHaptics.selection();
    setState(() {
      if (_modifierReleaseTimer != null) _releaseAllModifiers();
      final pressed = !_heldModifiers.remove(key);
      if (pressed) _heldModifiers.add(key);
      widget.controller.sendKey(key, pressed);
    });
  }

  void _releaseAllModifiers() {
    _modifierReleaseTimer?.cancel();
    _modifierReleaseTimer = null;
    for (final key in _heldModifiers) {
      widget.controller.sendKey(key, false);
    }
    _heldModifiers.clear();
  }

  void _tapPcKey(WinKeySpec key, {bool immediate = false}) {
    if (key.vk == WinKeys.enter.vk) {
      OsmiumHaptics.confirm();
    } else {
      OsmiumHaptics.selection();
    }
    widget.controller.tapKey(key, immediate: immediate);
    if (_comboMode || _heldModifiers.isEmpty) return;
    if (immediate) {
      setState(_releaseAllModifiers);
      return;
    }
    _modifierReleaseTimer?.cancel();
    _modifierReleaseTimer = Timer(
      const Duration(milliseconds: 50),
      () => setState(_releaseAllModifiers),
    );
  }

  void _submitImeText() {
    final text = _imeCtrl.text;
    if (text.isNotEmpty) {
      OsmiumHaptics.confirm();
      _emitDirectText(text);
      _imeCtrl.clear();
    }
  }

  void _dragFloating(Offset delta, BoxConstraints area) {
    final size = _floatingKey.currentContext?.size;
    if (size == null) return;
    final freeWidth = area.maxWidth - size.width;
    final freeHeight = area.maxHeight - size.height;
    setState(() {
      _floatingAlignment = Alignment(
        freeWidth > 0
            ? (_floatingAlignment.x + 2 * delta.dx / freeWidth).clamp(-1.0, 1.0)
            : _floatingAlignment.x,
        freeHeight > 0
            ? (_floatingAlignment.y + 2 * delta.dy / freeHeight).clamp(
                -1.0,
                1.0,
              )
            : _floatingAlignment.y,
      );
    });
  }

  Widget _keyboardBubble({
    required String label,
    required VoidCallback onTap,
    GestureDragUpdateCallback? onDrag,
  }) => Tooltip(
    message: label,
    child: Material(
      color: OsmiumColors.keyboardHeaderBg,
      shape: const CircleBorder(),
      elevation: 5,
      child: Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onPanUpdate: onDrag,
          child: const SizedBox.square(
            dimension: 48,
            child: Icon(Icons.keyboard_alt_outlined, color: Colors.white),
          ),
        ),
      ),
    ),
  );

  Widget _buildFloatingKeyboard(BuildContext context, bool isZh) {
    final labels = context.l10n;
    return Padding(
      padding: const EdgeInsets.all(10),
      child: LayoutBuilder(
        builder: (context, area) => Align(
          alignment: _floatingAlignment,
          child: KeyedSubtree(
            key: _floatingKey,
            child: _floatingCollapsed
                ? _keyboardBubble(
                    label: labels.expandFloatingKeyboard,
                    onTap: () => setState(() => _floatingCollapsed = false),
                    onDrag: (details) => _dragFloating(details.delta, area),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      width: 404,
                      child: Material(
                        color: OsmiumColors.keyboardBodyBg.withValues(
                          alpha: widget.opacity.clamp(0.72, 1.0),
                        ),
                        borderRadius: BorderRadius.circular(13),
                        clipBehavior: Clip.antiAlias,
                        elevation: 6,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ColoredBox(
                              color: OsmiumColors.keyboardHeaderBg,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onPanUpdate: (details) =>
                                          _dragFloating(details.delta, area),
                                      child: const SizedBox(
                                        height: 42,
                                        child: Icon(
                                          Icons.drag_handle_rounded,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      foregroundColor:
                                          OsmiumColors.accentOnGlass,
                                    ),
                                    onPressed: () => widget.onModeChanged(
                                      KeyboardOverlayMode.systemIme,
                                    ),
                                    child: Text(labels.phoneIme),
                                  ),
                                  PopupMenuButton<KeyboardOverlayMode>(
                                    tooltip: labels.more,
                                    icon: const Icon(
                                      Icons.more_horiz_rounded,
                                      color: Colors.white,
                                    ),
                                    onSelected: widget.onModeChanged,
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: KeyboardOverlayMode.draft,
                                        child: Text(labels.pending),
                                      ),
                                      PopupMenuItem(
                                        value: KeyboardOverlayMode.shortcuts,
                                        child: Text(labels.keyboardShortcuts),
                                      ),
                                      PopupMenuItem(
                                        value: KeyboardOverlayMode.pcFull,
                                        child: Text(labels.pcKeyboard),
                                      ),
                                    ],
                                  ),
                                  IconButton(
                                    color: Colors.white,
                                    tooltip: labels.collapseFloatingKeyboard,
                                    icon: const Icon(Icons.remove_rounded),
                                    onPressed: () => setState(() {
                                      _releaseAllModifiers();
                                      _floatingCollapsed = true;
                                    }),
                                  ),
                                  IconButton(
                                    color: Colors.white,
                                    tooltip: labels.closeKeyboard,
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () => widget.onModeChanged(
                                      KeyboardOverlayMode.none,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(7),
                              child: _buildPcKeyboardBody(isZh, compact: true),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final inset = _shownMode.usesPhoneIme
        ? MediaQuery.viewInsetsOf(context).bottom
        : 0.0;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _measureBar(inset, padding.bottom),
    );
    if (_shownMode == KeyboardOverlayMode.none) return const SizedBox.shrink();

    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    return IgnorePointer(
      ignoring: widget.mode == KeyboardOverlayMode.none,
      child: Padding(
        padding: padding + EdgeInsets.only(bottom: inset),
        child: _shownMode == KeyboardOverlayMode.floatingIme
            ? _buildFloatingKeyboard(context, isZh)
            : _buildDockedKeyboard(isZh),
      ),
    );
  }

  Widget _buildDockedKeyboard(bool isZh) {
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, area) {
          final videoSpace = math.min(128.0, area.maxHeight * 0.28);
          final maxHeight = math.max(
            0.0,
            area.maxHeight - KeyboardModeSwitcher.height - videoSpace,
          );
          final body = switch (_shownMode) {
            KeyboardOverlayMode.draft => _buildDraftBody(isZh),
            KeyboardOverlayMode.shortcuts => _buildShortcutsBody(isZh),
            KeyboardOverlayMode.pcFull => _buildPcKeyboardBody(
              isZh,
              maxHeight: maxHeight,
            ),
            _ => null,
          };
          return AnimatedBuilder(
            animation: _reveal,
            builder: (context, child) => Transform.translate(
              offset: Offset(
                0,
                _shown == 0 ? area.maxHeight : _barHeight * (1 - _shown),
              ),
              child: child,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: FadeTransition(
                    opacity: _reveal,
                    child: KeyboardModeSwitcher(
                      mode: _shownMode,
                      phoneImeRequest: widget.phoneImeRequest,
                      onModeChanged: widget.onModeChanged,
                    ),
                  ),
                ),
                if (body != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: Material(
                      key: _barKey,
                      color: OsmiumColors.keyboardBodyBg,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(14),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: SingleChildScrollView(
                        key: ValueKey(_shownMode),
                        primary: false,
                        reverse: _shownMode == KeyboardOverlayMode.draft,
                        padding: const EdgeInsets.all(8),
                        child: body,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildModifierRow(bool isZh, {bool compact = false}) {
    final height = compact ? 30.0 : 40.0;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          if (!compact)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                OsmiumHaptics.selection();
                setState(() {
                  _comboMode = !_comboMode;
                  if (!_comboMode) _releaseAllModifiers();
                });
              },
              child: Padding(
                padding: const EdgeInsets.only(left: 4, right: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: _comboMode
                            ? OsmiumColors.brandLight
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: _comboMode
                              ? OsmiumColors.brandLight
                              : Colors.white.withValues(alpha: 0.72),
                          width: 1.5,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: _comboMode
                          ? Icon(
                              Icons.check_rounded,
                              size: 13,
                              color: OsmiumColors.onBrand,
                            )
                          : null,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      isZh ? '组合键模式' : 'Combo',
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: Colors.white.withValues(alpha: 0.88),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          for (final (label, key) in const [
            ('Ctrl', WinKeys.lCtrl),
            ('LShift', WinKeys.lShift),
            ('RShift', WinKeys.rShift),
            ('Alt', WinKeys.lAlt),
          ]) ...[
            Expanded(
              child: _DarkKeyButton(
                label: label,
                active: _heldModifiers.contains(key),
                height: height,
                fontSize: 12,
                onTap: () => _toggleModifier(key),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: _DarkKeyButton(
              active: _heldModifiers.contains(WinKeys.lWin),
              height: height,
              onTap: () => _toggleModifier(WinKeys.lWin),
              child: _WinLogoGlyph(
                color: _heldModifiers.contains(WinKeys.lWin)
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.88),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDraftBody(bool isZh) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildModifierRow(isZh),
        const SizedBox(height: 6),
        Row(
          children: [
            _MiniActionChip(label: 'Esc', onTap: () => _tapPcKey(WinKeys.esc)),
            const SizedBox(width: 6),
            _MiniActionChip(label: 'Tab', onTap: () => _tapPcKey(WinKeys.tab)),
            const SizedBox(width: 6),
            _MiniActionChip(
              label: 'Del',
              onTap: () => _tapPcKey(WinKeys.delete),
            ),
            const Spacer(),
            _MiniActionChip(
              label: context.l10n.pending,
              active: true,
              onTap: () => widget.onModeChanged(KeyboardOverlayMode.systemIme),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: OsmiumColors.keyboardKeyBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: TextField(
                  controller: _imeCtrl,
                  focusNode: _imeFocus,
                  style: const TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 14,
                    color: Colors.white,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    hintText: context.l10n.pendingText,
                    hintStyle: const TextStyle(
                      color: Colors.white38,
                      fontSize: 13.5,
                    ),
                  ),
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submitImeText(),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _ActionPill(
              icon: Icons.backspace_outlined,
              onTap: () => _tapPcKey(WinKeys.backspace),
            ),
            const SizedBox(width: 6),
            _ActionPill(
              icon: Icons.keyboard_return_rounded,
              onTap: () => _tapPcKey(WinKeys.enter),
            ),
            const SizedBox(width: 6),
            _ActionPill(
              icon: Icons.send_rounded,
              primary: true,
              onTap: _submitImeText,
            ),
          ],
        ),
      ],
    );
  }

  static const _functionKeys = [
    WinKeys.f1,
    WinKeys.f2,
    WinKeys.f3,
    WinKeys.f4,
    WinKeys.f5,
    WinKeys.f6,
    WinKeys.f7,
    WinKeys.f8,
    WinKeys.f9,
    WinKeys.f10,
    WinKeys.f11,
    WinKeys.f12,
  ];

  Widget _buildShortcutsBody(bool isZh) {
    Widget button(String label, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.all(2),
      child: _DarkKeyButton(
        label: label,
        height: 36,
        fontSize: label.length == 1 ? 17 : 12.5,
        onTap: onTap,
      ),
    );

    Widget key(String label, WinKeySpec spec) =>
        button(label, () => _tapPcKey(spec));

    Widget action(String label, VoidCallback send) => button(label, () {
      OsmiumHaptics.selection();
      if (_heldModifiers.isNotEmpty) setState(_releaseAllModifiers);
      send();
    });

    Widget combo(String label, WinKeySpec modifier, WinKeySpec spec) =>
        action(label, () => widget.controller.sendCombo([modifier, spec]));

    Widget ctrl(String letter) =>
        combo('Ctrl+$letter', WinKeys.lCtrl, WinKeys.byLabel[letter]!);

    Widget row(List<Widget> keys) =>
        Row(children: [for (final key in keys) Expanded(child: key)]);

    final navigation = Column(
      children: [
        row([
          key('Esc', WinKeys.esc),
          key('Tab', WinKeys.tab),
          key('Home', WinKeys.home),
          key('↑', WinKeys.arrowUp),
          key('End', WinKeys.end),
        ]),
        row([
          key('⌫', WinKeys.backspace),
          key('Enter', WinKeys.enter),
          key('←', WinKeys.arrowLeft),
          key('↓', WinKeys.arrowDown),
          key('→', WinKeys.arrowRight),
        ]),
        row([
          key('Space', WinKeys.space),
          key('Ins', WinKeys.insert),
          key('PgUp', WinKeys.pageUp),
          key('Del', WinKeys.delete),
          key('PgDn', WinKeys.pageDown),
        ]),
      ],
    );
    final editing = Column(
      children: [
        row([ctrl('C'), ctrl('V')]),
        row([ctrl('Z'), ctrl('A')]),
        row([ctrl('X'), combo('Alt+Tab', WinKeys.lAlt, WinKeys.tab)]),
      ],
    );
    final functions = Column(
      children: [
        for (var start = 0; start < _functionKeys.length; start += 4)
          row([
            for (var i = start; i < start + 4; i++)
              key('F${i + 1}', _functionKeys[i]),
          ]),
      ],
    );
    final system = Column(
      children: [
        row([
          combo('Win+D', WinKeys.lWin, WinKeys.byLabel['D']!),
          combo('Win+E', WinKeys.lWin, WinKeys.byLabel['E']!),
        ]),
        row([
          combo('Alt+F4', WinKeys.lAlt, WinKeys.f4),
          key('PrtSc', WinKeys.printScreen),
        ]),
        row([
          action('Ctrl+Alt+Del', () => widget.controller.sendSystemAction(1)),
          action(
            context.l10n.taskManager,
            () => widget.controller.sendSystemAction(2),
          ),
        ]),
      ],
    );

    return LayoutBuilder(
      builder: (context, area) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildModifierRow(isZh),
          const SizedBox(height: 4),
          if (area.maxWidth >= 640)
            Row(
              children: [
                Expanded(flex: 5, child: navigation),
                Expanded(flex: 3, child: editing),
                Expanded(flex: 4, child: functions),
                Expanded(flex: 4, child: system),
              ],
            )
          else if (area.maxWidth >= 360) ...[
            Row(
              children: [
                Expanded(flex: 5, child: navigation),
                Expanded(flex: 3, child: editing),
              ],
            ),
            row([functions, system]),
          ] else ...[
            navigation,
            Row(
              children: [
                Expanded(flex: 3, child: editing),
                Expanded(flex: 4, child: system),
              ],
            ),
            functions,
          ],
        ],
      ),
    );
  }

  /// Exact Image 6 PC Keyboard layout (2 swipeable pages with bottom pill dots).
  Widget _buildPcKeyboardBody(
    bool isZh, {
    bool compact = false,
    double maxHeight = double.infinity,
  }) {
    final pageHeight = compact ? 122.0 : (maxHeight - 75).clamp(114.0, 178.0);
    final keyHeight = compact ? 27.0 : (pageHeight - 18) / 4;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildModifierRow(isZh, compact: compact),
        const SizedBox(height: 7),
        SizedBox(
          height: pageHeight,
          child: PageView(
            controller: _pcPageCtrl,
            onPageChanged: (p) => setState(() => _pcPage = p),
            children: [
              _buildPcPageMain(keyHeight),
              _buildPcPageSecondary(keyHeight),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 2; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              GestureDetector(
                onTap: () {
                  _pcPageCtrl.animateToPage(
                    i,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                  );
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 18,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _pcPage == i
                        ? Colors.white.withValues(alpha: 0.90)
                        : Colors.white.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildPcPageMain(double keyHeight) {
    const row1 = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'];
    const row2 = ['Q', 'W', 'E', 'R', 'T', 'Y', 'U', 'I', 'O', 'P'];
    const row3 = ['A', 'S', 'D', 'F', 'G', 'H', 'J', 'K', 'L'];
    const row4 = ['Z', 'X', 'C', 'V', 'B', 'N', 'M'];

    Widget keyCell(String label, {int flex = 10, VoidCallback? onTap}) {
      return Expanded(
        flex: flex,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: _DarkKeyButton(
            label: label,
            height: keyHeight,
            onTap:
                onTap ??
                () {
                  final spec = WinKeys.byLabel[label];
                  if (spec != null) _tapPcKey(spec);
                },
          ),
        ),
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(children: [for (final k in row1) keyCell(k)]),
        Row(children: [for (final k in row2) keyCell(k)]),
        Row(
          children: [
            for (final k in row3) keyCell(k),
            Expanded(
              flex: 10,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: _DarkKeyButton(
                  height: keyHeight,
                  onTap: () => _tapPcKey(WinKeys.backspace),
                  child: const Icon(
                    Icons.keyboard_backspace_rounded,
                    size: 19,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
        Row(
          children: [
            for (final k in row4) keyCell(k),
            keyCell('Space', flex: 15, onTap: () => _tapPcKey(WinKeys.space)),
            keyCell('Enter', flex: 15, onTap: () => _tapPcKey(WinKeys.enter)),
          ],
        ),
      ],
    );
  }

  Widget _buildPcPageSecondary(double keyHeight) {
    final fnRow1 = <(String, WinKeySpec)>[
      for (var i = 0; i < 10; i++) ('F${i + 1}', _functionKeys[i]),
    ];
    final row2 = <(String, WinKeySpec)>[
      ('F11', WinKeys.f11),
      ('F12', WinKeys.f12),
      ('Esc', WinKeys.esc),
      ('Tab', WinKeys.tab),
      ('-', WinKeys.byLabel['-']!),
      ('=', WinKeys.byLabel['=']!),
      ('[', WinKeys.byLabel['[']!),
      (']', WinKeys.byLabel[']']!),
      (';', WinKeys.byLabel[';']!),
      ('\'', WinKeys.byLabel['\'']!),
    ];
    final row3 = <(String, WinKeySpec)>[
      ('`', WinKeys.byLabel['`']!),
      (',', WinKeys.byLabel[',']!),
      ('.', WinKeys.byLabel['.']!),
      ('/', WinKeys.byLabel['/']!),
      ('\\', WinKeys.byLabel['\\']!),
      ('Ins', WinKeys.insert),
      ('Del', WinKeys.delete),
      ('Home', WinKeys.home),
      ('End', WinKeys.end),
    ];
    final row4 = <(String, WinKeySpec)>[
      ('Caps', WinKeys.capsLock),
      ('PrtSc', WinKeys.printScreen),
      ('PgUp', WinKeys.pageUp),
      ('PgDn', WinKeys.pageDown),
      ('←', WinKeys.arrowLeft),
      ('↑', WinKeys.arrowUp),
      ('↓', WinKeys.arrowDown),
      ('→', WinKeys.arrowRight),
    ];

    Widget rowOf(List<(String, WinKeySpec)> keys) {
      return Row(
        children: [
          for (final (label, spec) in keys)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: _DarkKeyButton(
                  label: label,
                  height: keyHeight,
                  fontSize: label.length > 2 ? 11.5 : 14,
                  onTap: () => _tapPcKey(spec),
                ),
              ),
            ),
        ],
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [rowOf(fnRow1), rowOf(row2), rowOf(row3), rowOf(row4)],
    );
  }
}

class _DarkKeyButton extends StatefulWidget {
  const _DarkKeyButton({
    this.label,
    this.child,
    required this.onTap,
    this.active = false,
    this.height = 40,
    this.fontSize = 15,
  });

  final String? label;
  final Widget? child;
  final VoidCallback onTap;
  final bool active;
  final double height;
  final double fontSize;

  @override
  State<_DarkKeyButton> createState() => _DarkKeyButtonState();
}

class _DarkKeyButtonState extends State<_DarkKeyButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.active
        ? OsmiumColors.brandLight
        : (_down
              ? OsmiumColors.keyboardKeyPressed
              : OsmiumColors.keyboardKeyBg);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      child: Container(
        height: widget.height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(5),
        ),
        child:
            widget.child ??
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                widget.label ?? '',
                maxLines: 1,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: widget.fontSize,
                  fontWeight: FontWeight.w400,
                  color: widget.active
                      ? OsmiumColors.onBrand
                      : Colors.white.withValues(alpha: 0.94),
                ),
              ),
            ),
      ),
    );
  }
}

class _WinLogoGlyph extends StatelessWidget {
  const _WinLogoGlyph({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(15, 15),
      painter: _WinLogoGlyphPainter(color: color),
    );
  }
}

class _WinLogoGlyphPainter extends CustomPainter {
  const _WinLogoGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const gap = 1.6;
    final w = (size.width - gap) / 2;
    final h = (size.height - gap) / 2;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
    canvas.drawRect(Rect.fromLTWH(w + gap, 0, w, h), paint);
    canvas.drawRect(Rect.fromLTWH(0, h + gap, w, h), paint);
    canvas.drawRect(Rect.fromLTWH(w + gap, h + gap, w, h), paint);
  }

  @override
  bool shouldRepaint(covariant _WinLogoGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _MiniActionChip extends StatelessWidget {
  const _MiniActionChip({
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? OsmiumColors.brandLight : OsmiumColors.keyboardKeyBg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: OsmiumTheme.fontFamily,
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: active
                ? OsmiumColors.onBrand
                : Colors.white.withValues(alpha: 0.90),
          ),
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.icon,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: primary ? OsmiumColors.brandLight : OsmiumColors.keyboardKeyBg,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Icon(
          icon,
          size: 18,
          color: primary ? OsmiumColors.onBrand : Colors.white,
        ),
      ),
    );
  }
}

/// Bridges the platform soft keyboard directly to the remote host without a
/// visible local input box.
class _DirectImeClient with TextInputClient {
  _DirectImeClient({
    required this.onCommitText,
    required this.onBackspace,
    required this.onKey,
  });

  final ValueChanged<String> onCommitText;
  final ValueChanged<int> onBackspace;
  final ValueChanged<WinKeySpec> onKey;

  static const int _sentinelCodeUnit = 0x200B;
  static const String _sentinelChar = '\u200B';
  static const int _sentinelCount = 8;
  static const int _maxContextLength = 512;
  static final String _sentinel = _sentinelChar * _sentinelCount;
  static final TextEditingValue _idleValue = TextEditingValue(
    text: _sentinel,
    selection: const TextSelection.collapsed(offset: _sentinelCount),
  );

  static const TextInputConfiguration _config = TextInputConfiguration(
    inputType: TextInputType.multiline,
    inputAction: TextInputAction.newline,
    autocorrect: false,
    enableSuggestions: true,
    enableIMEPersonalizedLearning: false,
  );

  TextInputConnection? _connection;
  TextEditingValue _lastValue = _idleValue;
  int _anchorSentinels = _sentinelCount;
  String _committedText = '';

  void open() {
    if (_connection != null && _connection!.attached) {
      _connection!.show();
      return;
    }
    _connection = TextInput.attach(this, _config);
    _resetBuffer();
    _connection!.show();
  }

  void close() {
    final conn = _connection;
    connectionClosed();
    if (conn != null && conn.attached) {
      conn.close();
    }
  }

  void _resetBuffer() {
    _lastValue = _idleValue;
    _anchorSentinels = _sentinelCount;
    _committedText = '';
    final conn = _connection;
    if (conn != null && conn.attached) {
      conn.setEditingState(_idleValue);
    }
  }

  @override
  TextEditingValue? get currentTextEditingValue => _lastValue;

  bool _isComposing(TextEditingValue value) =>
      value.isComposingRangeValid && !value.composing.isCollapsed;

  static final _editingKeys = <LogicalKeyboardKey, WinKeySpec>{
    LogicalKeyboardKey.backspace: WinKeys.backspace,
    LogicalKeyboardKey.delete: WinKeys.delete,
    LogicalKeyboardKey.enter: WinKeys.enter,
    LogicalKeyboardKey.numpadEnter: WinKeys.enter,
    LogicalKeyboardKey.tab: WinKeys.tab,
    LogicalKeyboardKey.escape: WinKeys.esc,
    LogicalKeyboardKey.arrowLeft: WinKeys.arrowLeft,
    LogicalKeyboardKey.arrowRight: WinKeys.arrowRight,
    LogicalKeyboardKey.arrowUp: WinKeys.arrowUp,
    LogicalKeyboardKey.arrowDown: WinKeys.arrowDown,
    LogicalKeyboardKey.home: WinKeys.home,
    LogicalKeyboardKey.end: WinKeys.end,
    LogicalKeyboardKey.pageUp: WinKeys.pageUp,
    LogicalKeyboardKey.pageDown: WinKeys.pageDown,
  };

  bool handleKeyEvent(KeyEvent event) {
    if (_connection?.attached != true ||
        event.synthesized ||
        _isComposing(_lastValue)) {
      return false;
    }
    final key = _editingKeys[event.logicalKey];
    if (key == null) return false;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      onKey(key);
      if (_lastValue != _idleValue) _resetBuffer();
    }
    return true;
  }

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    final previous = _lastValue;
    if (value == previous) return;
    _lastValue = value;
    final text = value.text;
    final isComposing = _isComposing(value);
    final committedEnd = isComposing ? value.composing.start : text.length;
    var leadingSentinels = 0;
    while (leadingSentinels < math.min(committedEnd, _anchorSentinels) &&
        text.codeUnitAt(leadingSentinels) == _sentinelCodeUnit) {
      leadingSentinels++;
    }

    final committed = text.substring(leadingSentinels, committedEnd);
    if (isComposing &&
        (value.composing.end < text.length ||
            _committedText.startsWith(committed))) {
      return;
    }

    var deletedSentinels = 0;
    if (committed.isEmpty && !isComposing) {
      if (leadingSentinels > 0) {
        deletedSentinels = _anchorSentinels - leadingSentinels;
      } else if (_anchorSentinels > 0 &&
          _committedText.isEmpty &&
          !_isComposing(previous)) {
        deletedSentinels = 1;
      }
    }

    _sendCommittedChange(committed, deletedSentinels);

    _anchorSentinels = leadingSentinels;
    _committedText = committed;
    if (!isComposing &&
        value.selection.isCollapsed &&
        value.selection.extentOffset == text.length &&
        (committed.length >= _maxContextLength ||
            (committed.isEmpty && leadingSentinels <= 2))) {
      _resetBuffer();
    }
  }

  @override
  void performAction(TextInputAction action) {
    if (_isComposing(_lastValue) ||
        (action == TextInputAction.newline &&
            defaultTargetPlatform == TargetPlatform.iOS)) {
      return;
    }
    switch (action) {
      case TextInputAction.newline:
      case TextInputAction.done:
      case TextInputAction.send:
      case TextInputAction.go:
      case TextInputAction.search:
      case TextInputAction.unspecified:
        onKey(WinKeys.enter);
        if (_lastValue != _idleValue) _resetBuffer();
      default:
        break;
    }
  }

  void _sendCommittedChange(String committed, int deletedSentinels) {
    final previous = _committedText.characters.toList();
    final next = committed.characters.toList();
    var shared = 0;
    while (shared < math.min(previous.length, next.length) &&
        previous[shared] == next[shared]) {
      shared++;
    }
    final backspaces = previous.length - shared + deletedSentinels;
    if (backspaces > 0) onBackspace(backspaces);
    final added = next.skip(shared).join();
    if (added.isNotEmpty) onCommitText(added);
  }

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void connectionClosed() {
    _connection = null;
    _lastValue = _idleValue;
    _anchorSentinels = _sentinelCount;
    _committedText = '';
  }
}
