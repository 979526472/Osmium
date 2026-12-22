import 'package:flutter/widgets.dart';

import '../../core/strings.dart';
import '../../services/engine/platform_bridge.dart';
import '../widgets/osmium_dialogs.dart';

Future<void> showMacPermissionHelp(
  BuildContext context,
  PlatformBridge platform,
) async {
  final app = await platform.systemServiceStatus();
  if (!context.mounted) return;
  final strings = context.l10n;
  final path = app.bundlePath;
  if (path.isEmpty || !app.bundleInApplications) {
    await showOsmiumAlert(
      context,
      title: strings.macPermissionHelp,
      message: path.isEmpty
          ? strings.macPermissionRepairHint
          : strings.macPermissionInstallHint,
    );
    return;
  }
  final reveal = await showOsmiumConfirm(
    context,
    title: strings.macPermissionHelp,
    message: '${strings.macPermissionRepairHint}\n\n$path',
    confirmLabel: strings.revealCurrentApp,
  );
  if (reveal) await platform.revealInFinder(path);
}
