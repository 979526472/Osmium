import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/storage/app_background_store.dart';
import 'package:osmium_mobile/state/app_background.dart';

class BackgroundReveal extends InheritedWidget {
  const BackgroundReveal({
    super.key,
    required this.ready,
    required super.child,
  });

  final bool ready;

  @override
  bool updateShouldNotify(BackgroundReveal oldWidget) =>
      ready != oldWidget.ready;
}

class AppBackgroundScaffold extends StatelessWidget {
  const AppBackgroundScaffold({
    super.key,
    required this.body,
    required this.backgroundColor,
  });

  final Widget body;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: backgroundColor,
    body: AppBackgroundStack(children: [body]),
  );
}

class AppBackgroundStack extends ConsumerWidget {
  const AppBackgroundStack({super.key, required this.children});

  final List<Widget> children;

  static bool visible(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BackgroundScope>()?.active ??
      false;

  static Color cardColor(BuildContext context, bool isDark) {
    final base = OsmiumColors.cardBg(isDark);
    if (!visible(context)) return base;
    return Color.lerp(
      base,
      OsmiumColors.brand(isDark),
      isDark ? 0.045 : 0.018,
    )!.withValues(alpha: isDark ? 0.92 : 0.96);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picture = ref.watch(
      appBackgroundProvider.select((state) => state.picture),
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = OsmiumColors.pageBg(dark);
    final ready =
        context.dependOnInheritedWidgetOfExactType<BackgroundReveal>()?.ready ??
        true;
    final active =
        picture != null && ready && !MediaQuery.highContrastOf(context);
    final animate =
        TickerMode.valuesOf(context).enabled && !OsmiumMotion.reduced(context);
    return _BackgroundScope(
      active: active,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: surface,
                child: AnimatedSwitcher(
                  key: ValueKey(animate),
                  duration: animate
                      ? const Duration(milliseconds: 400)
                      : Duration.zero,
                  switchInCurve: Curves.easeOutCirc,
                  switchOutCurve: Curves.easeInCirc,
                  layoutBuilder: (current, previous) => Stack(
                    fit: StackFit.expand,
                    children: [...previous, ?current],
                  ),
                  child: active
                      ? _BackgroundLayer(
                          key: ObjectKey(picture),
                          picture: picture,
                        )
                      : null,
                ),
              ),
            ),
          ),
          ...children,
        ],
      ),
    );
  }
}

class _BackgroundScope extends InheritedWidget {
  const _BackgroundScope({required this.active, required super.child});

  final bool active;

  @override
  bool updateShouldNotify(_BackgroundScope oldWidget) =>
      active != oldWidget.active;
}

class _BackgroundLayer extends StatefulWidget {
  const _BackgroundLayer({required super.key, required this.picture});

  final BackgroundPicture picture;

  @override
  State<_BackgroundLayer> createState() => _BackgroundLayerState();
}

class _BackgroundLayerState extends State<_BackgroundLayer> {
  late final ui.Image _image;

  @override
  void initState() {
    super.initState();
    _image = widget.picture.image.clone();
  }

  @override
  void dispose() {
    _image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final light = widget.picture.palette.brightness;
    final veil = Color.lerp(
      OsmiumColors.pageBg(dark),
      OsmiumColors.brand(dark),
      dark ? 0.045 : 0.028,
    )!;
    final opacity = dark ? 0.56 + 0.20 * light : 0.71 - 0.18 * light;
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RawImage(image: _image, fit: BoxFit.cover),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.24, 0.65, 1],
                colors: [
                  veil.withValues(alpha: opacity + 0.17),
                  veil.withValues(alpha: opacity + 0.06),
                  veil.withValues(alpha: opacity),
                  veil.withValues(alpha: opacity + 0.13),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
