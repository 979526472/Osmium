import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_message_center/osmium_message_center.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/services/signaling/signaling_client.dart';
import 'package:osmium_mobile/services/update/mobile_update_service.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/login_page.dart';
import 'package:osmium_mobile/ui/auth/qr_login_confirm_page.dart';
import 'package:osmium_mobile/ui/connect/connect_tab.dart';
import 'package:osmium_mobile/ui/devices/devices_tab.dart';
import 'package:osmium_mobile/ui/me/me_tab.dart';
import 'package:osmium_mobile/ui/quick_launch/quick_launch_tab.dart';
import 'package:osmium_mobile/ui/session/remote_session_page.dart';
import 'package:osmium_mobile/ui/messages/message_center_page.dart';
import 'package:osmium_mobile/ui/shared/extended_display_invite_dialog.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/update_dialog.dart';
import 'package:osmium_mobile/ui/widgets/osmium_container_route.dart';
import 'package:osmium_mobile/ui/widgets/osmium_dock_scope.dart';
import 'package:osmium_mobile/ui/widgets/osmium_tab_switcher.dart';

const double _dockHeight = 52;
const double _dockBottomGap = 12;
const double _tabletNavWidth = 104;
const double _tabletNavGap = 16;

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, this.onReady});

  final VoidCallback? onReady;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell>
    with WidgetsBindingObserver {
  int _tabIndex = 0;
  final ValueNotifier<bool> _dockHidden = ValueNotifier(false);
  StreamSubscription<void>? _unreachableSub;
  StreamSubscription<String>? _deepLinkSub;
  StreamSubscription<bool>? _vpnSub;
  Timer? _vpnNoticeTimer;
  bool _vpnActive = false;
  VoidCallback? _dismissVpnNotice;
  StreamSubscription<Map<String, dynamic>>? _messagesSub;
  StreamSubscription<AccountSessionData?>? _messageAccountSub;
  StreamSubscription<void>? _reviewSub;
  late final _reviews = AvatarReviewMonitor(
    refresh: () async {
      if (mounted && _messageAccount.isLoggedIn) await _messageAccount.fetchAccountStatus();
    },
    report: (state) {
      if (!mounted) return;
      final text = context.l10n;
      showMiuixToast(context, switch (state) {
        'approved' => text.avatarReviewApproved,
        'rejected' => text.avatarReviewRejected,
        _ => text.avatarReviewUnavailable,
      });
    },
  );
  late final _messageAccount = ref.read(accountServiceProvider);
  late final _messageCenter = MessageCenter(
    baseUrl: () => _messageAccount.apiBaseUrl,
    userId: () => _messageAccount.isLoggedIn && _messageAccount.session?.locked == false
        ? _messageAccount.session?.userId
        : null,
    token: (force) async => await _messageAccount.ensureAuthenticated(forceRotate: force)
        ? _messageAccount.currentLtoken
        : '',
    language: () => Localizations.localeOf(context).languageCode,
    shareTitle: () => context.l10n.layoutShareMessageTitle,
    rejection: (kind) => kind == 'layout_icon_rejected'
        ? (title: context.l10n.layoutIconRejectedTitle, body: context.l10n.layoutIconRejectedBody)
        : (title: context.l10n.avatarReviewRejectedTitle, body: context.l10n.avatarReviewRejectedBody),
    request: (uri, token, body) => fetchMessageJson(
      uri,
      body: body,
      token: token,
      version: OsmiumConstants.protocolVersion,
      createClient: HttpClient.new,
    ),
    dismiss: (id) async {
      if (mounted) await ref.read(platformBridgeProvider).dismissMessageNotification(id);
    },
    notify: (message) async {
      if (!mounted) return;
      await ref.read(platformBridgeProvider).postMessageNotification(
        message.id, message.title, message.preview, context.l10n.messageCenter,
      );
    },
  );
  StreamSubscription<ExtendedDisplayInviteEvent>? _extDisplayInviteSub;
  bool _showingExtDisplayInvite = false;
  bool _unreachableVisible = false;
  bool _handlingDeepLink = false;
  bool _remoteSessionOpen = false;
  bool _checkingForUpdate = false;
  MobileUpdate? _pendingUpdate;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unreachableSub?.cancel();
    _deepLinkSub?.cancel();
    _stopVpnMonitoring();
    _messagesSub?.cancel();
    _reviewSub?.cancel();
    _reviews.dispose();
    _messageAccountSub?.cancel();
    _messageCenter.dispose();
    _extDisplayInviteSub?.cancel();
    _dockHidden.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final app = ref.read(appControllerProvider);
    final bridge = ref.read(platformBridgeProvider);
    if (Platform.isAndroid || isHarmonyOS) {
      ref.listenManual(
        appControllerProvider.select((app) => app.initialized && app.isLoggedIn),
        (_, signedIn) {
          if (signedIn) {
            _vpnSub = bridge.vpnStatus.listen(
              _onVpnStatus,
              onError: (Object _) => _onVpnStatus(false),
            );
          } else {
            _stopVpnMonitoring();
          }
        },
        fireImmediately: true,
      );
    }
    _unreachableSub = app.serverUnreachable.listen((_) {
      if (mounted) setState(() => _unreachableVisible = true);
    });
    _deepLinkSub = bridge.deepLinks.listen((link) {
      unawaited(_handleExternalDeepLink(link));
    });
    _reviews.update(_messageAccount.session?.avatarReview ?? AvatarReview.none);
    _reviewSub = app.signaling.avatarReviewChanges.listen((_) => _reviews.request());
    _messageAccountSub = _messageAccount.sessionStream.listen((session) {
      _reviews.update(session?.avatarReview ?? AvatarReview.none);
      if (mounted) _messageCenter.accountChanged();
    });
    _messagesSub = app.signaling.messageCenterChanges.listen((change) {
      unawaited(_messageCenter.inboxChanged(change));
    });
    _extDisplayInviteSub = app.signaling.extendedDisplayInviteStream.listen((
      invite,
    ) {
      unawaited(_handleExtendedDisplayInvite(invite));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await app.initialize();
      } finally {
        if (mounted) widget.onReady?.call();
      }
      if (!mounted) return;
      unawaited(_checkForUpdate());
      unawaited(_messageCenter.refresh());
      final initialLink = await bridge.getInitialDeepLink();
      if (initialLink != null && mounted) {
        await _handleExternalDeepLink(initialLink);
      }
    });
  }

  void _stopVpnMonitoring() {
    _vpnSub?.cancel();
    _vpnSub = null;
    _onVpnStatus(false);
  }

  void _onVpnStatus(bool active) {
    _vpnActive = active;
    if (!active) {
      _vpnNoticeTimer?.cancel();
      _dismissVpnNotice?.call();
      _dismissVpnNotice = null;
      return;
    }
    _scheduleVpnNotice();
  }

  void _scheduleVpnNotice() {
    if (!_vpnActive ||
        _dismissVpnNotice != null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _vpnNoticeTimer?.cancel();
    _vpnNoticeTimer = Timer(const Duration(milliseconds: 800), () {
      if (!mounted || !ref.read(appControllerProvider).isLoggedIn) return;
      _dismissVpnNotice = showMiuixToast(
        context,
        context.l10n.vpnConnectionWarning,
        duration: const Duration(seconds: 5),
      );
    });
  }

  void _openMessageCenter() {
    unawaited(_messageCenter.enter());
    final bridge = ref.read(platformBridgeProvider);
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => MessageCenterPage(
      center: _messageCenter, openLink: bridge.openExternalUrl,
    )));
  }

  Future<void> _handleExtendedDisplayInvite(
    ExtendedDisplayInviteEvent invite,
  ) async {
    if (!mounted) return;
    final app = ref.read(appControllerProvider);
    if (_remoteSessionOpen || _showingExtDisplayInvite) {
      app.signaling.sendExtendedDisplayInviteReply(
        inviteId: invite.inviteId,
        hostDeviceId: invite.hostDeviceId,
        accepted: false,
        reason: 'BUSY',
      );
      return;
    }

    _showingExtDisplayInvite = true;
    try {
      final request = await chooseExtendedDisplaySession(
        context,
        app: app,
        platformBridge: ref.read(platformBridgeProvider),
        deviceId: invite.hostDeviceId,
        deviceName: invite.hostDeviceName,
        invite: invite,
      );
      if (!mounted) return;

      if (request == null) {
        app.signaling.sendExtendedDisplayInviteReply(
          inviteId: invite.inviteId,
          hostDeviceId: invite.hostDeviceId,
          accepted: false,
          reason: 'USER_DECLINED',
        );
        return;
      }

      app.signaling.sendExtendedDisplayInviteReply(
        inviteId: invite.inviteId,
        hostDeviceId: invite.hostDeviceId,
        accepted: true,
        displaySpec: {
          'width': request.extendedDisplayWidth,
          'height': request.extendedDisplayHeight,
          'refreshRate': request.extendedDisplayRefreshRate,
          if (request.extendedDisplayPhysicalWidthMm > 0)
            'physicalWidthMm': request.extendedDisplayPhysicalWidthMm,
          if (request.extendedDisplayPhysicalHeightMm > 0)
            'physicalHeightMm': request.extendedDisplayPhysicalHeightMm,
          'inviteId': invite.inviteId,
        },
      );

      await _openSession(request);
    } finally {
      _showingExtDisplayInvite = false;
    }
  }

  Future<void> _handleExternalDeepLink(String rawLink) async {
    if (_handlingDeepLink || !mounted) return;
    _handlingDeepLink = true;
    try {
      final app = ref.read(appControllerProvider);
      if (!app.initialized) {
        await app.initialize();
      }
      if (!mounted) return;
      final parsed = QrParsedRequest.tryParseExternalDeepLink(
        rawLink,
        expectedBaseUrl: app.accountService.apiBaseUrl,
      );
      if (parsed == null) return;

      if (!app.isLoggedIn) {
        final loggedIn = await Navigator.of(context).push<bool>(
          MaterialPageRoute(builder: (_) => const LoginPage()),
        );
        if (loggedIn != true || !mounted || !app.isLoggedIn) return;
      }

      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => QrLoginConfirmPage(request: parsed),
        ),
      );
    } finally {
      _handlingDeepLink = false;
    }
  }

  void _dismissUnreachable() {
    if (!_unreachableVisible) return;
    setState(() => _unreachableVisible = false);
  }

  void _retrySignaling() {
    _dismissUnreachable();
    ref.read(appControllerProvider).retrySignaling();
  }

  Future<void> _openSession(
    SessionConnectRequest request, {
    GlobalKey? sourceKey,
  }) async {
    if (_remoteSessionOpen) return;
    OsmiumHaptics.confirm();
    final route = OsmiumContainerRoute<void>(
      sourceKey: sourceKey,
      pageBuilder: (_) => RemoteSessionPage(request: request),
    );
    _remoteSessionOpen = true;
    try {
      await Navigator.of(context).push<void>(route);
      await route.completed;
    } finally {
      _remoteSessionOpen = false;
      if (mounted) {
        unawaited(_checkForUpdate());
      }
    }
  }

  Future<void> _checkForUpdate() async {
    if (_checkingForUpdate) return;
    _checkingForUpdate = true;
    try {
      final bridge = ref.read(platformBridgeProvider);
      final settings = ref.read(settingsRepositoryProvider);
      final baseUrl = ref.read(accountServiceProvider).apiBaseUrl;
      final installed = await bridge.getAppVersionCode();
      if (!mounted || installed == null) return;
      final update = await MobileUpdateService.check(
        installed,
        baseUrl: baseUrl,
        isIos: Platform.isIOS,
      );
      final lastAnnounced = await settings.loadLastAnnouncedUpdate();
      if (mounted) {
        _pendingUpdate = update?.announcementId == lastAnnounced ? null : update;
      }
    } catch (_) {
      // Background update checks are best effort.
    } finally {
      _checkingForUpdate = false;
    }
    if (mounted) await _showPendingUpdate();
  }

  Future<void> _showPendingUpdate() async {
    final update = _pendingUpdate;
    if (!mounted ||
        update == null ||
        _remoteSessionOpen ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    final bridge = ref.read(platformBridgeProvider);
    final settings = ref.read(settingsRepositoryProvider);
    final download = update.downloadUri;
    final dialog = showMobileUpdateDialog(context, update);
    _pendingUpdate = null;
    try {
      await settings.saveLastAnnouncedUpdate(update.announcementId);
    } catch (_) {
      // A preference write failure does not prevent downloading the update.
    }
    if (await dialog &&
        download != null &&
        mounted &&
        !_remoteSessionOpen) {
      final opened = await bridge.openExternalUrl(download.toString());
      if (!opened && mounted && !_remoteSessionOpen) {
        showMiuixToast(context, context.l10n.unableToOpenTheDownloadLink);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final app = ref.read(appControllerProvider);
    if (state == AppLifecycleState.resumed) {
      app.setAppLifecycleState(true);
      _scheduleVpnNotice();
      unawaited(app.onAppResumed());
      unawaited(_messageCenter.refresh());
      unawaited(_showPendingUpdate());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _vpnNoticeTimer?.cancel();
      app.setAppLifecycleState(false);
    }
  }

  void _selectTab(int index) {
    if (index == _tabIndex) return;
    OsmiumHaptics.selection();
    setState(() => _tabIndex = index);
    ref.read(appControllerProvider).setActiveTab(index);
  }

  void _openConnectTab() => _selectTab(_NavIconKind.assist.index);
  void _openMeTab() => _selectTab(_NavIconKind.me.index);

  @override
  Widget build(BuildContext context) {
    if (ModalRoute.isCurrentOf(context) == true && _pendingUpdate != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_showPendingUpdate());
      });
    }
    final media = MediaQuery.of(context);
    final bottomPad = media.padding.bottom;
    final tabletNavigation =
        Platform.isIOS && media.size.width >= 900 && media.size.height >= 500;
    final navBarReserve = tabletNavigation
        ? bottomPad + 16
        : bottomPad + _dockBottomGap + _dockHeight + 16;
    final keyboardOpen = media.viewInsets.bottom > 0;
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;
    final isDark = theme.brightness == Brightness.dark;
    final useTiffanyPill = OsmiumColors.usesTiffanyCream && !isDark;
    final selectedColor = useTiffanyPill
        ? colors.onPrimary
        : colors.onPrimaryContainer;
    final indicatorColor = useTiffanyPill
        ? colors.primary
        : colors.primary.withValues(alpha: 0.14);
    final lanLayout = appControllerProvider.select((app) => app.settings.showLanTab);
    final showLanTab = ref.watch(lanLayout);
    ref.listen(lanLayout, (_, enabled) {
      if (!enabled && _tabIndex == _NavIconKind.lan.index) {
        _selectTab(_NavIconKind.devices.index);
      }
    });
    final tabs = [
      (kind: _NavIconKind.devices, label: context.l10n.tabDevices),
      if (showLanTab) (kind: _NavIconKind.lan, label: context.l10n.lanTab),
      (kind: _NavIconKind.launch, label: context.l10n.tabLaunch),
      (kind: _NavIconKind.assist, label: context.l10n.tabConnect),
      (kind: _NavIconKind.me, label: context.l10n.tabMe),
    ];

    final navIndex = tabs.indexWhere((tab) => tab.kind.index == _tabIndex);
    void selectDestination(int index) => _selectTab(tabs[index].kind.index);

    ref.listen(appControllerProvider.select((c) => c.signalingState), (
      _,
      next,
    ) {
      if (next == SignalingConnectionState.connected) _dismissUnreachable();
    });

    return MiuixScaffold(
      content: (_) => OsmiumDockScope(
        hidden: _dockHidden,
        child: AppBackgroundStack(
          children: [
            Positioned.fill(
              left: tabletNavigation
                  ? media.padding.left + _tabletNavWidth + _tabletNavGap * 2
                  : 0,
              child: OsmiumTabSwitcher(
                index: _tabIndex,
                children: [
                  DevicesTab(
                    onConnect: _openSession,
                    onOpenConnect: _openConnectTab,
                    onOpenMe: _openMeTab,
                    messageEntry: MessageCenterEntry(center: _messageCenter, onTap: _openMessageCenter),
                    bottomInset: navBarReserve,
                  ),
                  if (showLanTab)
                    LanDevicesTab(
                      active: _tabIndex == _NavIconKind.lan.index,
                      bottomInset: navBarReserve,
                      onConnect: _openSession,
                    )
                  else
                    const SizedBox.shrink(),
                  QuickLaunchTab(
                    onConnect: _openSession,
                    bottomInset: navBarReserve,
                  ),
                  ConnectTab(
                    onConnect: _openSession,
                    bottomInset: navBarReserve,
                  ),
                  MeTab(bottomInset: navBarReserve, onConnect: _openSession,
                    messageEntry: MessageCenterEntry(center: _messageCenter, onTap: _openMessageCenter)),
                ],
              ),
            ),
            if (tabletNavigation)
              Positioned(
                left: media.padding.left + _tabletNavGap,
                top: media.padding.top + _tabletNavGap,
                bottom: bottomPad + _tabletNavGap,
                width: _tabletNavWidth,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: NavigationRail(
                    backgroundColor: colors.surfaceContainer,
                    minWidth: _tabletNavWidth,
                    scrollable: true,
                    labelType: NavigationRailLabelType.all,
                    leading: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Image.asset(
                        'assets/images/osmium_logo.png',
                        width: 42,
                        height: 42,
                        excludeFromSemantics: true,
                      ),
                    ),
                    indicatorColor: indicatorColor,
                    selectedIconTheme: IconThemeData(color: selectedColor),
                    unselectedIconTheme: IconThemeData(
                      color: colors.onSurface.withValues(alpha: 0.60),
                    ),
                    selectedLabelTextStyle: TextStyle(
                      color: selectedColor,
                      fontWeight: FontWeight.w600,
                    ),
                    unselectedLabelTextStyle: TextStyle(
                      color: colors.onSurface.withValues(alpha: 0.68),
                    ),
                    selectedIndex: navIndex < 0 ? 0 : navIndex,
                    onDestinationSelected: selectDestination,
                    destinations: [
                      for (final tab in tabs)
                        NavigationRailDestination(
                          icon: _RoundedNavIcon(
                            kind: tab.kind,
                            selected: false,
                          ),
                          selectedIcon: _RoundedNavIcon(
                            kind: tab.kind,
                            selected: true,
                          ),
                          label: Text(tab.label, textAlign: TextAlign.center),
                        ),
                    ],
                  ),
                ),
              )
            else
              Positioned(
                left: math.max(20.0, media.padding.left),
                right: math.max(20.0, media.padding.right),
                bottom: bottomPad + _dockBottomGap,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _dockHidden,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(_dockHeight / 2),
                        child: BackdropFilter(
                          filter: OsmiumGlass.filter(24),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: useTiffanyPill
                                  ? colors.surfaceContainer.withValues(alpha: 0.78)
                                  : null,
                              borderRadius: BorderRadius.circular(
                                _dockHeight / 2,
                              ),
                              border: Border.all(
                                color: OsmiumColors.glassBorder(isDark),
                                width: 0.9,
                              ),
                            ),
                            child: MiuixGlassNavigationBar(
                              selectedIndex: navIndex < 0 ? 0 : navIndex,
                              height: _dockHeight,
                              alpha: 0.54,
                              shape: const MiuixGlassShape(
                                cornerRadius: _dockHeight / 2,
                                smoothing: 0.25,
                              ),
                              selectedColor: selectedColor,
                              indicatorColor: indicatorColor,
                              indicatorPressedColor: useTiffanyPill
                                  ? colors.primaryVariant
                                  : colors.primary.withValues(alpha: 0.20),
                              unselectedColor: colors.onSurface.withValues(
                                alpha: 0.56,
                              ),
                              onSelect: selectDestination,
                              items: [
                                for (final (index, tab) in tabs.indexed)
                                  MiuixGlassNavigationItem(
                                    icon: _RoundedNavIcon(
                                      kind: tab.kind,
                                      selected: index == navIndex,
                                    ),
                                    label: tab.label,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  builder: (context, hidden, child) {
                    final away = keyboardOpen || hidden;
                    return IgnorePointer(
                      ignoring: away,
                      child: AnimatedSlide(
                        offset: away ? const Offset(0, 1.45) : Offset.zero,
                        duration: OsmiumMotion.durationOr(
                          context,
                          const Duration(milliseconds: 240),
                        ),
                        curve: MiuixMotion.standardDecelerate,
                        child: AnimatedOpacity(
                          opacity: away ? 0 : 1,
                          duration: OsmiumMotion.durationOr(
                            context,
                            const Duration(milliseconds: 180),
                          ),
                          child: child,
                        ),
                      ),
                    );
                  },
                ),
              ),
            MiuixOverlayDialog(
              show: _unreachableVisible,
              title: context.l10n.serverUnreachableTitle,
              onDismissRequest: _dismissUnreachable,
              content: Row(
                children: [
                  Expanded(
                    child: MiuixTextButton(
                      context.l10n.actionCancel,
                      onPressed: _dismissUnreachable,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MiuixTextButton(
                      context.l10n.actionRetry,
                      onPressed: _retrySignaling,
                      colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _NavIconKind { devices, lan, launch, assist, me }

/// Soft, plump, generously rounded custom vector icons for the floating glass
/// bottom navigation bar — smooth rounded outline when unselected, soft filled
/// silhouette when selected.
class _RoundedNavIcon extends StatelessWidget {
  const _RoundedNavIcon({required this.kind, required this.selected});

  final _NavIconKind kind;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final color =
        IconTheme.of(context).color ?? MiuixTheme.of(context).colors.onSurface;
    return SizedBox(
      width: 22,
      height: 22,
      child: CustomPaint(
        painter: _RoundedNavIconPainter(
          kind: kind,
          selected: selected,
          color: color,
        ),
      ),
    );
  }
}

class _RoundedNavIconPainter extends CustomPainter {
  const _RoundedNavIconPainter({
    required this.kind,
    required this.selected,
    required this.color,
  });

  final _NavIconKind kind;
  final bool selected;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    switch (kind) {
      case _NavIconKind.devices:
        // Soft rounded monitor + overlapping plump rounded phone (transparent cutout works on light & dark glass)
        final monitor = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.08, h * 0.14, w * 0.66, h * 0.50),
          Radius.circular(w * 0.17),
        );
        final phone = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.60, h * 0.36, w * 0.32, h * 0.50),
          Radius.circular(w * 0.11),
        );
        final clearPaint = Paint()..blendMode = BlendMode.clear;
        canvas.saveLayer(Offset.zero & size, Paint());
        if (selected) {
          canvas.drawRRect(monitor, fill);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(w * 0.24, h * 0.75, w * 0.28, h * 0.10),
              Radius.circular(h * 0.05),
            ),
            fill,
          );
          canvas.drawRRect(phone.inflate(1.4), clearPaint);
          canvas.drawRRect(phone, fill);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(w * 0.68, h * 0.46, w * 0.16, h * 0.28),
              Radius.circular(w * 0.05),
            ),
            clearPaint,
          );
        } else {
          canvas.drawRRect(monitor, stroke);
          canvas.drawLine(
            Offset(w * 0.26, h * 0.79),
            Offset(w * 0.48, h * 0.79),
            stroke,
          );
          canvas.drawRRect(phone.inflate(1.1), clearPaint);
          canvas.drawRRect(phone, stroke);
        }
        canvas.restore();
        break;

      case _NavIconKind.lan:
        final node = Rect.fromLTWH(w * 0.32, h * 0.05, w * 0.36, h * 0.27);
        for (final offset in [
          Offset.zero,
          Offset(-w * 0.26, h * 0.62),
          Offset(w * 0.26, h * 0.62),
        ]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(node.shift(offset), const Radius.circular(2)),
            selected ? fill : stroke,
          );
        }
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.50, h * 0.32)
            ..lineTo(w * 0.50, h * 0.49)
            ..moveTo(w * 0.24, h * 0.67)
            ..lineTo(w * 0.24, h * 0.49)
            ..lineTo(w * 0.76, h * 0.49)
            ..lineTo(w * 0.76, h * 0.67),
          stroke,
        );
        break;

      case _NavIconKind.launch:
        // Soft 2x2 plump squircles (top-right softly circular for a playful rounded touch)
        final r = Radius.circular(w * 0.16);
        final tl = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.11, h * 0.11, w * 0.34, h * 0.34),
          r,
        );
        final bl = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.11, h * 0.55, w * 0.34, h * 0.34),
          r,
        );
        final br = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.55, h * 0.55, w * 0.34, h * 0.34),
          r,
        );
        final trCenter = Offset(w * 0.72, h * 0.28);
        final trRadius = w * 0.175;
        final paint = selected ? fill : stroke;
        canvas.drawRRect(tl, paint);
        canvas.drawRRect(bl, paint);
        canvas.drawRRect(br, paint);
        canvas.drawCircle(trCenter, trRadius, paint);
        break;

      case _NavIconKind.assist:
        // Two plump rounded squares linked by smooth curved arcs
        final r = Radius.circular(w * 0.14);
        final topRight = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.54, h * 0.12, w * 0.34, h * 0.34),
          r,
        );
        final bottomLeft = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.12, h * 0.54, w * 0.34, h * 0.34),
          r,
        );
        final arcRect = Rect.fromLTWH(w * 0.14, h * 0.14, w * 0.72, h * 0.72);
        canvas.drawArc(arcRect, math.pi * 1.06, math.pi * 0.42, false, stroke);
        canvas.drawArc(arcRect, math.pi * 0.06, math.pi * 0.42, false, stroke);
        if (selected) {
          canvas.drawRRect(topRight, fill);
          canvas.drawRRect(bottomLeft, fill);
        } else {
          canvas.drawRRect(topRight, stroke);
          canvas.drawRRect(bottomLeft, stroke);
        }
        break;

      case _NavIconKind.me:
        // Plump circular head + soft continuous pill-dome shoulders
        final headCenter = Offset(w * 0.50, h * 0.30);
        final headRadius = w * 0.17;
        final bodyPath = Path()
          ..moveTo(w * 0.20, h * 0.80)
          ..cubicTo(
            w * 0.20,
            h * 0.59,
            w * 0.34,
            h * 0.54,
            w * 0.50,
            h * 0.54,
          )
          ..cubicTo(
            w * 0.66,
            h * 0.54,
            w * 0.80,
            h * 0.59,
            w * 0.80,
            h * 0.80,
          )
          ..arcToPoint(
            Offset(w * 0.72, h * 0.88),
            radius: Radius.circular(w * 0.08),
            clockwise: true,
          )
          ..lineTo(w * 0.28, h * 0.88)
          ..arcToPoint(
            Offset(w * 0.20, h * 0.80),
            radius: Radius.circular(w * 0.08),
            clockwise: true,
          )
          ..close();
        if (selected) {
          canvas.drawCircle(headCenter, headRadius + 0.5, fill);
          canvas.drawPath(bodyPath, fill);
        } else {
          canvas.drawCircle(headCenter, headRadius, stroke);
          canvas.drawPath(bodyPath, stroke);
        }
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _RoundedNavIconPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.selected != selected ||
      oldDelegate.color != color;
}
