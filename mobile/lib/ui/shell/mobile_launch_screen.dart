import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/ui/widgets/osmium_logo_animation.dart';

class MobileLaunchScreen extends StatefulWidget {
  const MobileLaunchScreen({
    super.key,
    required this.app,
    required this.homeReady,
  });

  final Future<Widget> app;
  final Future<void> homeReady;

  @override
  State<MobileLaunchScreen> createState() => _MobileLaunchScreenState();
}

class _MobileLaunchScreenState extends State<MobileLaunchScreen> {
  final _logoFinished = Completer<void>();
  Widget? _app;
  bool _started = false;
  bool _playLogo = false;
  bool _dismissing = false;
  bool _splashVisible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _playLogo = !OsmiumMotion.reduced(context);
    unawaited(_launch());
  }

  Future<void> _launch() async {
    await Future.wait<void>([_mountApp(), if (_playLogo) _logoFinished.future]);
    if (!mounted) return;
    if (_playLogo && !OsmiumMotion.reduced(context)) {
      setState(() => _dismissing = true);
    } else {
      _removeSplash();
    }
  }

  Future<void> _mountApp() async {
    final app = await widget.app;
    if (!mounted) return;
    setState(() => _app = app);
    await widget.homeReady.timeout(
      const Duration(milliseconds: 800),
      onTimeout: () {},
    );
    if (mounted) await WidgetsBinding.instance.endOfFrame;
  }

  void _finishLogo() {
    if (!_logoFinished.isCompleted) _logoFinished.complete();
  }

  void _removeSplash() {
    setState(() => _splashVisible = false);
  }

  @override
  void dispose() {
    _finishLogo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final icons = isDark ? Brightness.light : Brightness.dark;
    return Stack(
      alignment: Alignment.center,
      fit: StackFit.expand,
      children: [
        if (_app case final app?)
          ExcludeSemantics(
            excluding: _splashVisible,
            child: BackgroundReveal(
              ready: !_splashVisible || _dismissing,
              child: app,
            ),
          ),
        if (_splashVisible)
          AnimatedOpacity(
            opacity: _dismissing ? 0 : 1,
            duration: OsmiumMotion.durationOr(context, OsmiumMotion.tabSwitch),
            curve: Curves.easeInOutCubic,
            onEnd: _removeSplash,
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: icons,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarIconBrightness: icons,
                systemNavigationBarContrastEnforced: false,
              ),
              child: AbsorbPointer(
                child: ColoredBox(
                  color: OsmiumColors.pageBg(isDark),
                  child: Center(
                    child: _playLogo
                        ? OsmiumLogoAnimation(
                            size: 144,
                            onFinished: _finishLogo,
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
