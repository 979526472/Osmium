import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/strings.dart';
import 'app.dart';
import 'core/models/osmium_settings.dart';
import 'ui/session/remote_session_page.dart';
import 'services/storage/crash_log.dart';
import 'services/storage/secure_storage_service.dart';
import 'services/storage/unattended_host_snapshot.dart';
import 'state/app_controller.dart';
import 'ui/session/session_windows.dart';
import 'ui/files/file_transfer_windows.dart';
import 'ui/widgets/osmium_card.dart';

Future<void> main(List<String> args) async {
  if (Platform.isLinux &&
      args.length == 2 &&
      args.first == '--osmium-file-window') {
    fileTransferWindowMain([args.last]);
    return;
  }
  WidgetsFlutterBinding.ensureInitialized();
  await CrashLog.initialize();
  final launchMode = UnattendedLaunchMode.fromArgs([
    ...args,
    ...Platform.executableArguments,
  ]);

  if (launchMode.isLoginWindow) {
    final snapshotStore = UnattendedHostSnapshotStore();
    final snapshot = await snapshotStore.load();
    final ephemeralStorage = EphemeralSecureStorageService(
      initialSession: snapshot?.accountSession,
      fixedAccessCode: snapshot?.fixedAccessCode ?? '',
      temporaryCode: snapshot?.temporaryCode ?? '',
    );
    runApp(
      ProviderScope(
        overrides: [
          unattendedLaunchModeProvider.overrideWithValue(launchMode),
          unattendedSnapshotStoreProvider.overrideWithValue(snapshotStore),
          secureStorageProvider.overrideWithValue(ephemeralStorage),
          savedAccountSessionProvider.overrideWithValue(
            snapshot?.accountSession,
          ),
        ],
        child: const OsmiumMacApp(disableWallpaperTinting: true),
      ),
    );
    return;
  }

  // Read the saved sign-in before the first frame, so a returning user opens
  // signed in while the token and device list refresh behind it.
  final session = await SecureStorageService().loadAccountSession().timeout(
    const Duration(seconds: 2),
    onTimeout: () => null,
  );
  runApp(
    ProviderScope(
      overrides: [
        unattendedLaunchModeProvider.overrideWithValue(launchMode),
        savedAccountSessionProvider.overrideWithValue(session),
      ],
      child: OsmiumMacApp(disableWallpaperTinting: Platform.isLinux),
    ),
  );
}

@pragma('vm:entry-point')
void fileTransferWindowMain(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final start = args.length == 1
      ? startFileTransferWindow(args.single)
      : Future<(Widget, ThemePreference)?>.value();
  runApp(
    ProviderScope(
      child: FutureBuilder(
        future: start,
        builder: (context, snapshot) {
          final session = snapshot.data;
          final waiting = snapshot.connectionState != ConnectionState.done;
          return OsmiumMacApp(
            sessionTheme: session?.$2 ?? ThemePreference.system,
            sessionPage:
                session?.$1 ??
                Builder(
                  builder: (context) => Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 12,
                      children: [
                        if (waiting) const CupertinoActivityIndicator(),
                        Text(
                          waiting ? appStrings.preparingFileTransfer : appStrings.closeTheFileTransferWindowAndTryAgain,
                        ),
                        OsmiumButton(
                          secondary: true,
                          onPressed: closeFileTransferWindow,
                          child: Text(waiting ? appStrings.actionCancel : appStrings.off),
                        ),
                      ],
                    ),
                  ),
                ),
          );
        },
      ),
    ),
  );
}

@pragma('vm:entry-point')
void sessionWindowMain(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ProviderScope(
      child: FutureBuilder(
        future: startSessionWindow(args),
        builder: (context, snapshot) {
          final session = snapshot.data;
          final waiting = snapshot.connectionState != ConnectionState.done;
          return OsmiumMacApp(
            key: ValueKey(waiting),
            sessionTheme: session?.$2 ?? ThemePreference.system,
            sessionPage:
                session?.$1 ??
                Builder(
                  builder: (context) => ColoredBox(
                    color: const Color(0xFF000000),
                    child: SessionConnectionPanel(
                      message: waiting
                          ? appStrings.preparingRemoteConnection
                          : appStrings.sessionLoadFailed,
                      failed: !waiting,
                      onClose: closeSessionWindow,
                    ),
                  ),
                ),
          );
        },
      ),
    ),
  );
}
