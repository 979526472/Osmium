import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/cupertino.dart' show showCupertinoDialog;
import 'package:flutter/services.dart';

import '../../core/strings.dart';
import 'osmium_card.dart';

import 'package:macos_ui/macos_ui.dart';

import '../theme/osmium_typography.dart';
import '../theme/osmium_mac_theme.dart';

/// Single-button information alert.
Future<void> showOsmiumAlert(
  BuildContext context, {
  required String title,
  String message = '',
  String? okLabel,
}) {
  return showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => OsmiumSheet(
      title: title,
      width: 440,
      actions: [
        OsmiumButton(
          onPressed: () => Navigator.pop(ctx),
          child: OsmiumText(okLabel ?? ctx.l10n.actionOk),
        ),
      ],
      child: OsmiumText(message),
    ),
  );
}

/// Two-button confirmation. Returns true when confirmed.
Future<bool> showOsmiumConfirm(
  BuildContext context, {
  required String title,
  String message = '',
  String? confirmLabel,
  String? cancelLabel,
  bool destructive = false,
  Future<void>? dismissOn,
}) async {
  return showSessionAlert(
    dismissOn: dismissOn,
    context: context,
    builder: (ctx) => OsmiumSheet(
      title: title,
      width: 460,
      actions: [
        OsmiumButton(
          destructive: destructive,
          onPressed: () => Navigator.pop(ctx, true),
          child: OsmiumText(confirmLabel ?? ctx.l10n.actionConfirm),
        ),
        OsmiumButton(
          secondary: true,
          onPressed: () => Navigator.pop(ctx, false),
          child: OsmiumText(cancelLabel ?? ctx.l10n.actionCancel),
        ),
      ],
      child: OsmiumText(message),
    ),
  );
}

Future<bool> showSessionAlert({
  required BuildContext context,
  required WidgetBuilder builder,
  Future<void>? dismissOn,
}) async {
  ModalRoute<dynamic>? dialog;
  var expired = false;
  void dismiss() {
    final route = dialog;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }
  if (dismissOn != null) {
    unawaited(dismissOn.then((_) {
      expired = true;
      dismiss();
    }));
  }
  final res = await showMacosAlertDialog<bool>(
    context: context,
    builder: (ctx) {
      dialog = ModalRoute.of(ctx);
      if (expired) WidgetsBinding.instance.addPostFrameCallback((_) => dismiss());
      return builder(ctx);
    },
  );
  dialog = null;
  return !expired && res == true;
}

/// Sheet with one text field (rename, enter code, ...). Returns the trimmed
/// text, or null when cancelled.
Future<String?> showOsmiumTextInput(
  BuildContext context, {
  required String title,
  String initial = '',
  String placeholder = '',
  String? confirmLabel,
  int? maxLength,
  bool obscure = false,
  bool trim = true,
  String? Function(String)? validate,
}) {
  return showMacosSheet<String>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _TextInputSheet(
      title: title,
      initial: initial,
      placeholder: placeholder,
      confirmLabel: confirmLabel ?? ctx.l10n.actionConfirm,
      maxLength: maxLength,
      obscure: obscure,
      trim: trim,
      validate: validate,
    ),
  );
}

class _TextInputSheet extends StatefulWidget {
  const _TextInputSheet({
    required this.title,
    required this.initial,
    required this.placeholder,
    required this.confirmLabel,
    required this.maxLength,
    required this.obscure,
    required this.trim,
    required this.validate,
  });

  final String title;
  final String initial;
  final String placeholder;
  final String confirmLabel;
  final int? maxLength;
  final bool obscure;
  final bool trim;
  final String? Function(String)? validate;

  @override
  State<_TextInputSheet> createState() => _TextInputSheetState();
}

class _TextInputSheetState extends State<_TextInputSheet> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String? _error;

  void _submit() {
    final text = widget.trim ? _ctrl.text.trim() : _ctrl.text;
    final error = widget.validate?.call(text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return OsmiumSheet(
      title: widget.title,
      width: 420,
      actions: [
        OsmiumButton(
          controlSize: ControlSize.large,
          secondary: true,
          onPressed: () => Navigator.of(context).pop(),
          child: OsmiumText(context.l10n.actionCancel),
        ),
        OsmiumButton(
          controlSize: ControlSize.large,
          onPressed: _submit,
          child: OsmiumText(widget.confirmLabel),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          OsmiumField(
            controller: _ctrl,
            autofocus: true,
            placeholder: widget.placeholder,
            secret: widget.obscure,
            inputFormatters: [
              if (widget.maxLength != null)
                LengthLimitingTextInputFormatter(widget.maxLength),
            ],
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null)
            OsmiumText(
              _error!,
              style: const TextStyle(color: OsmiumMacTheme.danger),
            ),
        ],
      ),
    );
  }
}

/// Sheet frame: title, body, right-aligned buttons.
class OsmiumSheet extends StatelessWidget {
  const OsmiumSheet({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.width = 520,
    this.maxHeight = 640,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final double width;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final theme = MacosTheme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: OsmiumMacTheme.isDark(context)
                ? const Color(0xff2c2c2c)
                : const Color(0xffffffff),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 28,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OsmiumText(
                  title,
                  style: theme.typography.title2.copyWith(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 16),
                Flexible(child: SingleChildScrollView(child: child)),
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(width: 10),
                        actions[i],
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Transient HUD message near the bottom of the window.
class OsmiumToast {
  OsmiumToast._();

  static OverlayEntry? _entry;
  static Timer? _timer;

  static void show(BuildContext context, String message) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null || message.isEmpty) return;
    _timer?.cancel();
    _entry?.remove();
    final entry = OverlayEntry(
      builder: (ctx) => Positioned(
        left: 0,
        right: 0,
        bottom: 36,
        child: IgnorePointer(
          child: Center(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 180),
              builder: (ctx, t, child) => Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, (1 - t) * 8),
                  child: child,
                ),
              ),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 420),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xE6202020),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: OsmiumText(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 13,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    _timer = Timer(const Duration(milliseconds: 2200), () {
      if (_entry == entry) {
        entry.remove();
        _entry = null;
      }
    });
  }
}
