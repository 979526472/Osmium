import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:osmium_network/session_hint.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/ui/auth/login_page.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/session_launcher.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/widgets/osmium_motion_widgets.dart';

class ConnectTab extends ConsumerStatefulWidget {
  const ConnectTab({
    super.key,
    required this.onConnect,
    required this.bottomInset,
  });

  final SessionLauncher onConnect;
  final double bottomInset;

  @override
  ConsumerState<ConnectTab> createState() => _ConnectTabState();
}

class _ConnectTabState extends ConsumerState<ConnectTab> {
  final _deviceIdCtrl = TextEditingController();
  final _accessCodeCtrl = TextEditingController();
  final _deviceIdShake = GlobalKey<OsmiumShakeState>();
  final _connectButtonKey = GlobalKey();
  final Map<String, GlobalKey> _historyKeys = {};

  bool _viewOnly = false;
  bool _obscureAccess = true;
  bool _formattingDeviceId = false;
  bool _formattingAccessCode = false;
  bool _launching = false;
  bool _showPasswordField = false;
  String? _error;

  GlobalKey _historyKey(String deviceId) =>
      _historyKeys.putIfAbsent(deviceId, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    _deviceIdCtrl.addListener(_formatDeviceIdField);
    _accessCodeCtrl.addListener(_normalizeAccessCodeField);
  }

  @override
  void dispose() {
    _deviceIdCtrl.removeListener(_formatDeviceIdField);
    _accessCodeCtrl.removeListener(_normalizeAccessCodeField);
    _deviceIdCtrl.dispose();
    _accessCodeCtrl.dispose();
    super.dispose();
  }

  void _formatDeviceIdField() {
    if (_formattingDeviceId) return;
    final digits = DeviceIdentity.normalizeDeviceId(_deviceIdCtrl.text);
    final clipped = digits.length > 9 ? digits.substring(0, 9) : digits;
    final formatted = DeviceIdentity.formatDeviceId(clipped);
    if (_deviceIdCtrl.text != formatted) {
      _formattingDeviceId = true;
      _deviceIdCtrl.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
      _formattingDeviceId = false;
    }
    if (!mounted) return;
    setState(() {
      if (_error != null && clipped.length == 9) _error = null;
    });
  }

  void _normalizeAccessCodeField() {
    if (_formattingAccessCode) return;
    final current = _accessCodeCtrl.text;
    final normalized = current.toUpperCase();
    if (normalized != current) {
      _formattingAccessCode = true;
      final offset = _accessCodeCtrl.selection.baseOffset.clamp(
        0,
        normalized.length,
      );
      _accessCodeCtrl.value = TextEditingValue(
        text: normalized,
        selection: TextSelection.collapsed(offset: offset),
      );
      _formattingAccessCode = false;
    }
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _pasteDeviceId() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    final digits = DeviceIdentity.normalizeDeviceId(text);
    if (digits.isNotEmpty) {
      OsmiumHaptics.selection();
      final clipped = digits.length > 9 ? digits.substring(0, 9) : digits;
      _deviceIdCtrl.text = DeviceIdentity.formatDeviceId(clipped);
    }
  }

  bool _requiresLogin(AppController app) =>
      !app.isLoggedIn && !app.signaling.guestControllerEnabled;

  bool _openLoginIfNeeded() {
    if (!_requiresLogin(ref.read(appControllerProvider))) return false;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LoginPage()));
    return true;
  }

  void _connectNow() {
    if (_launching || _openLoginIfNeeded()) return;
    final digits = DeviceIdentity.normalizeDeviceId(_deviceIdCtrl.text);
    if (digits.length != 9) {
      HapticFeedback.mediumImpact();
      _deviceIdShake.currentState?.shake();
      setState(() => _error = context.l10n.enterThe9DigitDeviceCode);
      return;
    }
    final app = ref.read(appControllerProvider);
    final matched = app.findAccountDevice(digits);
    final accessCode = DeviceIdentity.normalizeAccessCode(_accessCodeCtrl.text);
    final sameAccount = matched != null && accessCode.isEmpty;

    _launch(
      SessionConnectRequest(
        targetDeviceId: digits,
        targetDeviceName:
            matched?.displayName ?? DeviceIdentity.formatDeviceId(digits),
        accessCode: accessCode,
        sameAccount: sameAccount,
        viewOnly: _viewOnly || matched?.allowInput == false,
      ),
      sourceKey: _connectButtonKey,
    );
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
      _deviceIdCtrl.text = DeviceIdentity.formatDeviceId(hint.target);
      _accessCodeCtrl.clear();
      setState(() {
        _viewOnly = hint.viewOnly;
        _showPasswordField = true;
      });
      return;
    }
    _launch(SessionConnectRequest(
      targetDeviceId: hint.target,
      targetDeviceName: peer?.name ?? device!.displayName,
      sameAccount: device != null,
      viewOnly: hint.viewOnly || device?.allowInput == false,
      lanPeer: peer,
    ));
  }

  void _connectHistory(ConnectionHistoryEntry entry) {
    if (_launching || _openLoginIfNeeded()) return;
    _deviceIdCtrl.text = DeviceIdentity.formatDeviceId(entry.deviceId);
    _accessCodeCtrl.text = entry.savedAccessCode;
    final matched = ref
        .read(appControllerProvider)
        .findAccountDevice(entry.deviceId);
    _launch(
      SessionConnectRequest(
        targetDeviceId: entry.deviceId,
        targetDeviceName: entry.deviceName,
        accessCode: entry.savedAccessCode,
        sameAccount: entry.sameAccount,
        viewOnly: _viewOnly || matched?.allowInput == false,
      ),
      sourceKey: _historyKey(entry.deviceId),
    );
  }

  void _launch(SessionConnectRequest request, {GlobalKey? sourceKey}) {
    if (request.lanPeer == null && _openLoginIfNeeded()) return;
    final device = request.lanPeer != null ? null : ref.read(appControllerProvider).findAccountDevice(request.targetDeviceId);
    if (device != null && !device.canViewDesktop) {
      showMiuixToast(
        context,
        device.isOnline
            ? context.l10n.remoteControlIsDisabledOnTheTargetDevice
            : context.l10n.theTargetDeviceIsOffline,
      );
      return;
    }
    setState(() => _launching = true);
    widget.onConnect(request, sourceKey: sourceKey);
    Future<void>.delayed(OsmiumMotion.containerTransform).then((_) {
      if (mounted) setState(() => _launching = false);
    });
  }

  void _openHistorySheet(AppController app) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    OsmiumHaptics.selection();
    showMiuixModalSheet<void>(
      context: context,
      title: context.l10n.recentConnections,
      builder: (ctx) {
        if (app.history.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 36),
            child: Center(
              child: Text(
                isZh ? '暂无最近连接记录' : 'No recent connections yet',
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 14,
                  color: OsmiumColors.textSecondary(isDark),
                ),
              ),
            ),
          );
        }
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.52,
          ),
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            itemCount: app.history.length,
            separatorBuilder: (_, _) => const MobileDivider(),
            itemBuilder: (_, i) {
              final entry = app.history[i];
              final matched = app.accountDevices
                  .where((d) => d.deviceId == entry.deviceId)
                  .firstOrNull;
              return _HistoryRow(
                entry: entry,
                wallpaperPath: app.wallpaperPathFor(entry.deviceId),
                offline: matched != null && !matched.isOnline,
                onTap: () {
                  Navigator.of(ctx).pop();
                  _connectHistory(entry);
                },
                onDelete: () {
                  app.removeHistoryEntry(entry.deviceId);
                  Navigator.of(ctx).pop();
                },
              );
            },
          ),
        );
      },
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final topPad = MediaQuery.paddingOf(context).top;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final scrollBottom = keyboardInset > 0 ? 20.0 : widget.bottomInset + 24;

    final digits = DeviceIdentity.normalizeDeviceId(_deviceIdCtrl.text);
    final requiresLogin = _requiresLogin(app);
    final ready = !requiresLogin && digits.length == 9;
    final matched = ready ? app.findAccountDevice(digits) : null;
    final viewOnlyRequired =
        matched != null && matched.canViewDesktop && !matched.allowInput;
    final accessCodeEmpty = DeviceIdentity.normalizeAccessCode(
      _accessCodeCtrl.text,
    ).isEmpty;
    final sameAccount = matched != null && accessCodeEmpty;

    return SizedBox.expand(
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final hPad = responsiveHorizontalPadding(constraints.maxWidth);
            return ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: EdgeInsets.fromLTRB(
                hPad,
                topPad + 8,
                hPad,
                scrollBottom,
              ),
              children: [
                // Top left bold header ("远程协助")
                MobilePageHeader(
                  title: context.l10n.tabConnect,
                  padding: const EdgeInsets.fromLTRB(0, 10, 0, 18),
                ),

                // Main white assist card copied directly from Image 3
                MobileCard(
                  radius: 16,
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        isZh ? '远控伙伴设备' : 'Control a partner device',
                        style: TextStyle(
                          fontFamily: OsmiumTheme.fontFamily,
                          fontSize: 17.5,
                          fontWeight: FontWeight.w600,
                          color: OsmiumColors.textPrimary(isDark),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isZh
                            ? '通过其他设备的【设备ID】及【访问密码】启动远程控制'
                            : 'Enter another device\'s ID and access code to start remote control.',
                        style: TextStyle(
                          fontFamily: OsmiumTheme.fontFamily,
                          fontSize: 13.5,
                          height: 1.5,
                          color: OsmiumColors.textSecondary(isDark),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          Text(
                            isZh ? '伙伴的设备ID' : context.l10n.str9DigitDeviceCode,
                            style: TextStyle(
                              fontFamily: OsmiumTheme.fontFamily,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: OsmiumColors.textPrimary(isDark),
                            ),
                          ),
                          const Spacer(),
                          if (sameAccount)
                            Text(
                              context.l10n.noPassword,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: OsmiumColors.onlineFg(isDark),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      OsmiumShake(
                        key: _deviceIdShake,
                        child: Container(
                          height: 50,
                          decoration: BoxDecoration(
                            color: OsmiumColors.inputFill(isDark),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.only(left: 16, right: 8),
                          alignment: Alignment.center,
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _deviceIdCtrl,
                                  keyboardType: TextInputType.number,
                                  textInputAction: TextInputAction.next,
                                  style: OsmiumTheme.monoStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 1.2,
                                    color: OsmiumColors.textPrimary(isDark),
                                  ),
                                  decoration: InputDecoration(
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: EdgeInsets.zero,
                                    hintText: isZh
                                        ? '请输入设备ID'
                                        : context.l10n.str9DigitDeviceCode,
                                    hintStyle: TextStyle(
                                      fontFamily: OsmiumTheme.fontFamily,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w400,
                                      letterSpacing: 0,
                                      color: OsmiumColors.textMuted(isDark),
                                    ),
                                  ),
                                ),
                              ),
                              if (_deviceIdCtrl.text.isNotEmpty)
                                IconButton(
                                  onPressed: () {
                                    _deviceIdCtrl.clear();
                                    OsmiumHaptics.selection();
                                  },
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.cancel_rounded,
                                    size: 18,
                                    color: OsmiumColors.textMuted(isDark),
                                  ),
                                )
                              else
                                IconButton(
                                  onPressed: _pasteDeviceId,
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.content_paste_rounded,
                                    size: 18,
                                    color: OsmiumColors.textSecondary(isDark),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),

                      // Access password (clean compact toggle or inline field)
                      if (_showPasswordField ||
                          _accessCodeCtrl.text.isNotEmpty ||
                          (ready && !sameAccount)) ...[
                        const SizedBox(height: 14),
                        Text(
                          isZh
                              ? '访问密码（选填，同账号设备免密）'
                              : context.l10n.accessPassword,
                          style: TextStyle(
                            fontFamily: OsmiumTheme.fontFamily,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: OsmiumColors.textSecondary(isDark),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          height: 48,
                          decoration: BoxDecoration(
                            color: OsmiumColors.inputFill(isDark),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.only(left: 16, right: 8),
                          alignment: Alignment.center,
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _accessCodeCtrl,
                                  obscureText: _obscureAccess,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  textInputAction: TextInputAction.done,
                                  onSubmitted: (_) => _connectNow(),
                                  style: OsmiumTheme.monoStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: 1.0,
                                    color: OsmiumColors.textPrimary(isDark),
                                  ),
                                  decoration: InputDecoration(
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: EdgeInsets.zero,
                                    hintText: isZh
                                        ? '请输入访问密码'
                                        : context.l10n.accessPassword,
                                    hintStyle: TextStyle(
                                      fontFamily: OsmiumTheme.fontFamily,
                                      fontSize: 15,
                                      letterSpacing: 0,
                                      color: OsmiumColors.textMuted(isDark),
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: () {
                                  OsmiumHaptics.selection();
                                  setState(
                                    () => _obscureAccess = !_obscureAccess,
                                  );
                                },
                                visualDensity: VisualDensity.compact,
                                icon: Icon(
                                  _obscureAccess
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 18,
                                  color: OsmiumColors.textSecondary(isDark),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      OsmiumAnimatedReveal(
                        visible: _error != null,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: OsmiumColors.dangerBg(isDark),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _error ?? context.l10n.enterThe9DigitDeviceCode,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 13,
                                color: OsmiumColors.dangerFg(isDark),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),

                      SizedBox(
                        key: _connectButtonKey,
                        height: 50,
                        child: GestureDetector(
                          onTap: _connectNow,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            decoration: BoxDecoration(
                              color: ready
                                  ? OsmiumColors.brandLight
                                  : OsmiumColors.brandSoftDisabled(isDark),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: _launching
                                ? MiuixCircularProgressIndicator(
                                    size: 20,
                                    strokeWidth: 2.2,
                                    colors: MiuixProgressIndicatorColors(
                                      foregroundColor: OsmiumColors.onBrand,
                                      disabledForegroundColor: Colors.white54,
                                      backgroundColor: const Color(0x40FFFFFF),
                                    ),
                                  )
                                : Text(
                                    requiresLogin ? context.l10n.signIn : viewOnlyRequired
                                        ? context.l10n.startViewing
                                        : context.l10n.connectNow,
                                    style: TextStyle(
                                      fontFamily: OsmiumTheme.fontFamily,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: ready || !isDark
                                          ? OsmiumColors.onBrand
                                          : Colors.white,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),

                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          _CardTextLink(
                            label: context.l10n.recentConnections,
                            color: OsmiumColors.brand(isDark),
                            onTap: () => _openHistorySheet(app),
                          ),
                          _CardTextLink(
                            label: _viewOnly || viewOnlyRequired
                                ? '${context.l10n.viewOnly} ✓'
                                : context.l10n.viewOnly,
                            color: OsmiumColors.brand(isDark),
                            bold: _viewOnly || viewOnlyRequired,
                            onTap: () {
                              if (viewOnlyRequired) {
                                showMiuixToast(
                                  context,
                                  context.l10n.hostInputNotAllowed,
                                );
                                return;
                              }
                              OsmiumHaptics.selection();
                              setState(() => _viewOnly = !_viewOnly);
                            },
                          ),
                          if (!_showPasswordField &&
                              _accessCodeCtrl.text.isEmpty &&
                              !(ready && !sameAccount))
                            _CardTextLink(
                              label: context.l10n.accessPassword,
                              color: OsmiumColors.brand(isDark),
                              onTap: () {
                                OsmiumHaptics.selection();
                                setState(() => _showPasswordField = true);
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Inline recent connections preview below the card if non-empty
                if (_interrupted != null)
                  FutureBuilder<SessionHint?>(
                    future: _interrupted,
                    builder: (context, snapshot) {
                      final hint = snapshot.data;
                      if (hint == null) return const SizedBox.shrink();
                      final target = hint.peer?.name ?? DeviceIdentity.formatDeviceId(hint.target);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: _CardTextLink(
                          label: '${context.l10n.resumeInterruptedSession} - $target',
                          color: OsmiumColors.brand(isDark),
                          onTap: () => _restore(hint),
                        ),
                      );
                    },
                  ),
                if (app.history.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
                    child: Text(
                      context.l10n.recentConnections,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: OsmiumColors.textSecondary(isDark),
                      ),
                    ),
                  ),
                  MobileCard(
                    child: Column(
                      children: [
                        for (int i = 0; i < app.history.length; i++) ...[
                          if (i > 0) const MobileDivider(indent: 72),
                          Builder(
                            builder: (_) {
                              final entry = app.history[i];
                              final matchedDev = app.accountDevices
                                  .where((d) => d.deviceId == entry.deviceId)
                                  .firstOrNull;
                              return _HistoryRow(
                                key: _historyKey(entry.deviceId),
                                entry: entry,
                                wallpaperPath: app.wallpaperPathFor(
                                  entry.deviceId,
                                ),
                                offline:
                                    matchedDev != null && !matchedDev.isOnline,
                                onTap: () => _connectHistory(entry),
                                onDelete: () =>
                                    app.removeHistoryEntry(entry.deviceId),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CardTextLink extends StatelessWidget {
  const _CardTextLink({
    required this.label,
    required this.color,
    required this.onTap,
    this.bold = false,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: OsmiumTheme.fontFamily,
            fontSize: 14,
            fontWeight: bold ? FontWeight.w600 : FontWeight.w500,
            color: color,
          ),
        ),
      ),
    );
  }
}

class _HistoryRow extends StatefulWidget {
  const _HistoryRow({
    super.key,
    required this.entry,
    this.wallpaperPath,
    this.offline = false,
    required this.onTap,
    required this.onDelete,
  });

  final ConnectionHistoryEntry entry;
  final String? wallpaperPath;
  final bool offline;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  State<_HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends State<_HistoryRow> {
  bool _removing = false;

  void _delete() {
    if (_removing) return;
    OsmiumHaptics.selection();
    setState(() => _removing = true);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final entry = widget.entry;
    final offline = widget.offline;
    final hasWallpaper =
        widget.wallpaperPath != null && widget.wallpaperPath!.isNotEmpty;
    final defaultWallpaper = MobileWallpaperBackdrop(
      online: !offline,
      isDesktop: true,
    );

    Widget thumb = hasWallpaper
        ? Image.file(
            File(widget.wallpaperPath!),
            width: 48,
            height: 36,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => defaultWallpaper,
          )
        : defaultWallpaper;

    if (offline && hasWallpaper) {
      thumb = ColorFiltered(
        colorFilter: OsmiumColors.grayscaleFilter,
        child: Opacity(opacity: 0.78, child: thumb),
      );
    }

    return OsmiumCollapse(
      collapsed: _removing,
      onCollapsed: widget.onDelete,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(width: 48, height: 36, child: thumb),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: offline
                            ? OsmiumColors.textSecondary(isDark)
                            : OsmiumColors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            DeviceIdentity.formatDeviceId(entry.deviceId),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: OsmiumTheme.monoStyle(
                              fontSize: 12,
                              color: OsmiumColors.textSecondary(isDark),
                            ),
                          ),
                        ),
                        if (entry.sameAccount) ...[
                          const SizedBox(width: 8),
                          Container(
                            width: 1,
                            height: 10,
                            color: OsmiumColors.divider(isDark),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            context.l10n.noPassword,
                            style: TextStyle(
                              fontFamily: OsmiumTheme.fontFamily,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: OsmiumColors.directFg(isDark),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _delete,
                visualDensity: VisualDensity.compact,
                tooltip: context.l10n.deleteRecord,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: OsmiumColors.textMuted(isDark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
