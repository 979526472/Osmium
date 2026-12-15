import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:osmium_network/session_hint.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_ui/macos_ui.dart';

import '../../core/strings.dart';
import '../theme/osmium_typography.dart';
import '../../core/models/device_identity.dart';
import '../../services/session/remote_session_controller.dart';
import '../../state/app_controller.dart';
import '../devices/local_access_card.dart';
import '../shell/shell_scope.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/glass_focus.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';

/// Mirrors the Windows RemoteConnectPage: "本设备" card, then the partner
/// card with ID / code / connect on one row and the recent-session chips.
class ConnectPage extends ConsumerStatefulWidget {
  const ConnectPage({super.key});

  @override
  ConsumerState<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends ConsumerState<ConnectPage> {
  final _id = TextEditingController();
  final _code = TextEditingController();
  String? _error;
  String? _resumeViewOnly;

  @override
  void dispose() {
    _id.dispose();
    _code.dispose();
    super.dispose();
  }

  String? _scope;
  Future<SessionHint?>? _interrupted;

  void _restore(SessionHint hint) {
    final app = ref.read(appControllerProvider);
    final account = app.accountService;
    final peer = hint.peer;
    if (peer == null && hint.owner != SessionHint.scope(account.session?.userId, account.apiBaseUrl)) {
      return;
    }
    setState(() => _interrupted = null);
    final device = peer == null ? app.findAccountDevice(hint.target) : null;
    if (peer == null && device == null) {
      _id.text = DeviceIdentity.formatDeviceId(hint.target);
      _code.clear();
      setState(() {
        _resumeViewOnly = hint.viewOnly ? hint.target : null;
        _error = appStrings.resumeEnterCode;
      });
      return;
    }
    ShellScope.of(context).openSession(SessionConnectRequest(
      targetDeviceId: hint.target,
      targetDeviceName: peer?.name ?? device!.displayName,
      sameAccount: device != null,
      viewOnly: hint.viewOnly || device?.requiresViewOnly == true,
      lanPeer: peer,
    ));
  }

  void _connect() {
    final app = ref.read(appControllerProvider);
    final scope = ShellScope.of(context);
    if (!app.isLoggedIn && !app.signaling.guestControllerEnabled) {
      scope.navigate(ShellDestination.account);
      return;
    }
    final id = DeviceIdentity.normalizeDeviceId(_id.text);
    final peer = app.findAccountDevice(id);
    final code = DeviceIdentity.normalizeAccessCode(_code.text);
    if (id.length != 9 || id == app.identity.deviceId) {
      setState(() => _error = appStrings.enterAnotherDeviceS9DigitId);
      return;
    }
    if (code.isEmpty && peer == null) {
      setState(() => _error = appStrings.accessCode);
      return;
    }
    setState(() => _error = null);
    scope.openSession(
      SessionConnectRequest(
        targetDeviceId: id,
        targetDeviceName:
            peer?.displayName ?? DeviceIdentity.formatDeviceId(id),
        accessCode: code,
        sameAccount: peer != null && code.isEmpty,
        viewOnly: _resumeViewOnly == id || peer?.requiresViewOnly == true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final account = app.accountService;
    final scope = SessionHint.scope(account.session?.userId, account.apiBaseUrl);
    if (scope != _scope) {
      _scope = scope;
      _interrupted = SessionHint.previous(scope);
    }
    final label = TextStyle(
      fontSize: 12,
      color: OsmiumMacTheme.secondaryText(context),
    );
    final hostControlled = app.host.streaming;
    return OsmiumPage(
      title: context.l10n.connectDevice,
      children: [
        LocalAccessCard(app: app),
        OsmiumCard(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Row(
                spacing: 6,
                children: [
                  Expanded(
                    child: OsmiumText(
                      context.l10n.controlPartnerDevice,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!app.isLoggedIn &&
                      !app.signaling.guestControllerEnabled) ...[
                    OsmiumText(context.l10n.signInToInitiateRemoteControl, style: label),
                    _Link(
                      context.l10n.signIn,
                      () =>
                          ShellScope.of(context)
                              .navigate(ShellDestination.account),
                    ),
                  ],
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 12,
                children: [
                  Expanded(
                    flex: 115,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 6,
                      children: [
                        OsmiumText(context.l10n.partnerDeviceId, style: label),
                        OsmiumField(
                          controller: _id,
                          placeholder: context.l10n.enterDeviceId,
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9 ]'),
                            ),
                            LengthLimitingTextInputFormatter(11),
                          ],
                          onSubmitted: (_) => _connect(),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 100,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 6,
                      children: [
                        OsmiumText(context.l10n.accessCodeLabel, style: label),
                        OsmiumField(
                          controller: _code,
                          placeholder: context.l10n.accessCode,
                          secret: true,
                          onSubmitted: (_) => _connect(),
                        ),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 106),
                    child: OsmiumButton(
                      controlSize: ControlSize.large,
                      onPressed: _connect,
                      child: OsmiumText(context.l10n.connect),
                    ),
                  ),
                ],
              ),
              if (_error case final error?)
                OsmiumText(
                  error,
                  style: const TextStyle(color: OsmiumMacTheme.danger),
                ),
              Container(
                height: 1,
                margin: const EdgeInsets.only(top: 4),
                color: OsmiumMacTheme.divider(context),
              ),
              Row(
                children: [
                  Expanded(
                    child: OsmiumText(
                      context.l10n.recentConnections,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (app.history.isNotEmpty)
                    _Link(
                      context.l10n.clear,
                      hostControlled
                          ? null
                          : () async {
                              if (await showOsmiumConfirm(
                                context,
                                title: context.l10n.clearRecentConnections,
                                destructive: true,
                              )) {
                                await app.clearConnectionHistory();
                              }
                            },
                      icon: CupertinoIcons.trash,
                      muted: true,
                    ),
                ],
              ),
              if (_interrupted != null)
                  FutureBuilder<SessionHint?>(
                    future: _interrupted,
                    builder: (context, snapshot) {
                      final hint = snapshot.data;
                      if (hint == null) return const SizedBox.shrink();
                      final target = hint.peer?.name ?? DeviceIdentity.formatDeviceId(hint.target);
                      return _Link(context.l10n.resumeConnectionTo(target), () => _restore(hint),
                          icon: CupertinoIcons.arrow_clockwise);
                    },
                  ),
              if (app.history.isEmpty)
                OsmiumText(context.l10n.noRecentConnections, style: label)
              else
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final entry in app.history)
                      _RecentTile(
                        id: DeviceIdentity.formatDeviceId(entry.deviceId),
                        name: entry.deviceName,
                        onTap: () {
                          _id.text = DeviceIdentity.formatDeviceId(
                            entry.deviceId,
                          );
                          _code.clear();
                          if (app.findAccountDevice(entry.deviceId) != null) {
                            _connect();
                          }
                        },
                        onRemove: () => app.removeHistoryEntry(entry.deviceId),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Borderless text button (Windows HyperlinkButton / transparent button).
class _Link extends StatelessWidget {
  const _Link(this.text, this.onTap, {this.icon, this.muted = false});

  final String text;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final color = muted
        ? OsmiumMacTheme.secondaryText(context)
        : OsmiumMacTheme.brand(context);
    return GlassFocus(
      onActivate: onTap,
      child: MouseRegion(
        cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Opacity(
            opacity: onTap == null ? 0.4 : 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  if (icon != null) MacosIcon(icon, size: 14, color: color),
                  OsmiumText(
                    text,
                    style: TextStyle(fontSize: 12, color: color),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Windows recent-session chip: 172×36, icon, formatted ID, remove button.
class _RecentTile extends StatelessWidget {
  const _RecentTile({
    required this.id,
    required this.name,
    required this.onTap,
    required this.onRemove,
  });

  final String id;
  final String name;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final secondary = OsmiumMacTheme.secondaryText(context);
    return MacosTooltip(
      message: name,
      child: GlassFocus(
        onActivate: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              width: 172,
              height: 36,
              padding: const EdgeInsets.only(left: 10, right: 4),
              decoration: BoxDecoration(
                color: OsmiumMacTheme.cardFill(context),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
              ),
              child: Row(
                spacing: 8,
                children: [
                  MacosIcon(
                    CupertinoIcons.desktopcomputer,
                    size: 15,
                    color: secondary,
                  ),
                  Expanded(
                    child: OsmiumText(
                      id,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 13,
                        fontFeatures: OsmiumMacTheme.tabular,
                      ),
                    ),
                  ),
                  MacosIconButton(
                    icon: MacosIcon(
                      CupertinoIcons.xmark,
                      size: 12,
                      color: secondary,
                    ),
                    boxConstraints: const BoxConstraints.tightFor(
                      width: 24,
                      height: 24,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: onRemove,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
