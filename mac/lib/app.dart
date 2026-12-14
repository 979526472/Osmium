import 'package:flutter/material.dart' show Material, MaterialType, ThemeMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_glass/macos_glass.dart';
import 'package:macos_ui/macos_ui.dart';

import 'core/models/osmium_settings.dart';
import 'core/strings.dart';
import 'ui/shell/window_language.dart';
import 'state/app_controller.dart';
import 'ui/shell/mac_shell.dart';
import 'ui/theme/osmium_mac_theme.dart';

class OsmiumMacApp extends ConsumerStatefulWidget {
  const OsmiumMacApp({
    super.key,
    this.disableWallpaperTinting = false,
    this.sessionPage,
    this.sessionTheme,
  });

  final bool disableWallpaperTinting;
  final Widget? sessionPage;
  final ThemePreference? sessionTheme;

  @override
  ConsumerState<OsmiumMacApp> createState() => _OsmiumMacAppState();
}

class _OsmiumMacAppState extends ConsumerState<OsmiumMacApp>
    with WidgetsBindingObserver {
  bool? _nativeEnglish;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    windowLanguage.addListener(_refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    windowLanguage.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => setState(() {});
  @override
  void didChangeLocales(List<Locale>? locales) => _refresh();
  @override
  Widget build(BuildContext context) {
    final sessionTheme = widget.sessionTheme;
    final language = sessionTheme == null
        ? ref.watch(
            appControllerProvider.select((c) => c.settings.languagePreference),
          )
        : windowLanguage.value;
    useEnglish =
        language == AppLanguage.en ||
        (language == AppLanguage.system &&
            WidgetsBinding.instance.platformDispatcher.locale.languageCode !=
                'zh');
    if (sessionTheme == null && _nativeEnglish != useEnglish) {
      _nativeEnglish = useEnglish;
      ref.read(platformBridgeProvider).setEnglish(useEnglish);
    }

    final pref =
        sessionTheme ??
        ref.watch<ThemePreference>(
          appControllerProvider.select((c) => c.settings.themePreference),
        );
    return MacosApp(
      title: 'Osmium',
      debugShowCheckedModeBanner: false,
      theme: OsmiumMacTheme.light(),
      darkTheme: OsmiumMacTheme.dark(),
      themeMode: switch (pref) {
        ThemePreference.light => ThemeMode.light,
        ThemePreference.dark => ThemeMode.dark,
        ThemePreference.system => ThemeMode.system,
      },
      locale: useEnglish ? const Locale('en', 'US') : const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      // Material ancestor so the few material primitives (selection areas,
      // tooltips) render without a Scaffold.
      builder: (context, child) => GlassTheme(
        data: switch (pref) {
          ThemePreference.dark => GlassThemeData.dark(),
          ThemePreference.light => GlassThemeData.light(),
          ThemePreference.system =>
            MediaQuery.platformBrightnessOf(context) == Brightness.dark
                ? GlassThemeData.dark()
                : GlassThemeData.light(),
        },
        child: ColoredBox(
          // Linux has no macOS vibrancy layer behind the window: without an
          // explicit backdrop the transparent Material below shows black.
          color: switch (pref) {
            ThemePreference.dark => OsmiumMacTheme.windowBackdropDark,
            ThemePreference.light => OsmiumMacTheme.windowBackdropLight,
            ThemePreference.system =>
              MediaQuery.platformBrightnessOf(context) == Brightness.dark
                  ? OsmiumMacTheme.windowBackdropDark
                  : OsmiumMacTheme.windowBackdropLight,
          },
          child: Material(
            type: MaterialType.transparency,
            // Without this, Material applies the fallback light theme's text color.
            textStyle: MacosTheme.of(context).typography.body,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
      home:
          widget.sessionPage ??
          MacShell(disableWallpaperTinting: widget.disableWallpaperTinting),
    );
  }
}
