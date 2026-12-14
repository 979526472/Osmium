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
  // Read the saved sign-in before the first frame, so a returning user opens
  // signed in while the token and device list refresh behind it.
  final session = await SecureStorageService().loadAccountSession().timeout(
    const Duration(seconds: 2),
    onTimeout: () => null,
  );
  runApp(
    ProviderScope(
      overrides: [savedAccountSessionProvider.overrideWithValue(session)],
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
                          waiting ? tr("正在准备文件传输…") : tr("无法打开文件传输窗口，请关闭后重试。"),
                        ),
                        OsmiumButton(
                          secondary: true,
                          onPressed: closeFileTransferWindow,
                          child: Text(waiting ? tr("取消") : tr("关闭")),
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
                          ? tr("正在准备远程连接…")
                          : tr("远控窗口未能取得连接资料，请关闭后重新连接。"),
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
