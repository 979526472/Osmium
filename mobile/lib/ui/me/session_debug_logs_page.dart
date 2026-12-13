import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_mobile/services/storage/session_debug_log.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

class SessionDebugLogsPage extends StatefulWidget {
  const SessionDebugLogsPage({super.key, required this.platformBridge});

  final PlatformBridge platformBridge;

  @override
  State<SessionDebugLogsPage> createState() => _SessionDebugLogsPageState();
}

class _SessionDebugLogsPageState extends State<SessionDebugLogsPage> {
  var _logs = SessionDebugLog.listSaved();
  bool _busy = false;

  Future<void> _share(String name) async {
    if (_busy) return;
    setState(() => _busy = true);
    final shared = await widget.platformBridge.shareSessionDebugLog(name);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!shared) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.sessionDebugLogShareFailed)),
      );
    }
  }

  Future<void> _delete(String name) async {
    if (_busy) return;
    setState(() => _busy = true);
    final l10n = context.l10n;
    try {
      final confirmed = await showMiuixConfirmDialog(
        context: context,
        title: l10n.sessionDebugLogDelete,
        message: name,
        confirmLabel: l10n.actionDelete,
        destructive: true,
      );
      if (!mounted || !confirmed) return;
      final deleted = await SessionDebugLog.deleteSaved(name);
      if (!mounted) return;
      if (deleted) {
        setState(() => _logs = SessionDebugLog.listSaved());
      } else {
        showMiuixToast(context, l10n.sessionDebugLogDeleteFailed);
      }
    } catch (_) {
      if (mounted) showMiuixToast(context, l10n.sessionDebugLogDeleteFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(title: context.l10n.sessionDebugLogs),
          Expanded(
            child: FutureBuilder<List<SavedSessionDebugLog>>(
              future: _logs,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Text(context.l10n.sessionDebugLogsLoadFailed),
                  );
                }
                final logs = snapshot.data ?? [];
                if (logs.isEmpty) {
                  return Center(
                    child: Text(context.l10n.sessionDebugLogsEmpty),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: logs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final log = logs[index];
                    final date = localizations.formatShortDate(log.startedAt);
                    final time = localizations.formatTimeOfDay(
                      TimeOfDay.fromDateTime(log.startedAt),
                    );
                    return MobileCard(
                      child: MobileListTile(
                        title: log.name,
                        subtitle: '$date $time',
                        icon: Icons.description_outlined,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: context.l10n.sessionDebugLogShare,
                              icon: const Icon(Icons.share_outlined),
                              onPressed: _busy ? null : () => _share(log.name),
                            ),
                            IconButton(
                              tooltip: context.l10n.sessionDebugLogDelete,
                              icon: const Icon(Icons.delete_outline_rounded),
                              onPressed: _busy ? null : () => _delete(log.name),
                            ),
                          ],
                        ),
                        showChevron: false,
                        enabled: !_busy,
                        onTap: () => _share(log.name),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
