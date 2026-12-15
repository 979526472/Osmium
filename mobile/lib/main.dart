import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/app.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/services/engine/harmony_platform.dart';
import 'package:osmium_mobile/services/storage/crash_log.dart';
import 'package:osmium_mobile/services/storage/secure_storage_service.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shell/mobile_launch_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (isHarmonyOS) HarmonyPlatform.registerPlugins();
  LicenseRegistry.addLicense(() async* {
    for (final project in ['Osmium', 'Touch2Key', 'TouchPort', 'FufuLauncher']) {
      final license = await rootBundle.loadString(
        'assets/licenses/$project.txt',
      );
      final notice = project == 'Osmium'
          ? await rootBundle.loadString('assets/licenses/Osmium-NOTICE.txt')
          : '';
      yield LicenseEntryWithLineBreaks(
        [project],
        notice.isEmpty ? license : '$license\n\n$notice',
      );
    }
  });

  final platformReady = _initializePlatform();
  final savedAccount = await SecureStorageService()
      .loadAccountSession()
      .then(
        (session) =>
            (session: session, signedOut: session?.isStokenValid != true),
      )
      .timeout(
        const Duration(seconds: 2),
        onTimeout: () => (session: null, signedOut: false),
      );

  if (savedAccount.signedOut) {
    final homeReady = Completer<void>();
    runApp(
      MobileLaunchScreen(
        app: platformReady.then(
          (_) => _createApp(
            savedAccount.session,
            onHomeReady: () {
              if (!homeReady.isCompleted) homeReady.complete();
            },
          ),
        ),
        homeReady: homeReady.future,
      ),
    );
  } else {
    await platformReady;
    runApp(_createApp(savedAccount.session));
  }
}

Future<void> _initializePlatform() async {
  await CrashLog.initialize();
  try {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  } on PlatformException catch (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(exception: error, stack: stack),
    );
  }
}

Widget _createApp(AccountSessionData? session, {VoidCallback? onHomeReady}) {
  return ProviderScope(
    overrides: [savedAccountSessionProvider.overrideWithValue(session)],
    child: OsmiumApp(onHomeReady: onHomeReady),
  );
}
