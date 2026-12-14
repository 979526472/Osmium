import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_ui/macos_ui.dart';

import '../../core/strings.dart';
import '../theme/osmium_typography.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../services/session/remote_session_controller.dart';
import '../../services/signaling/signaling_client.dart' show PeerSessionResult;
import '../../state/app_controller.dart';
import '../shell/shell_scope.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';
import 'device_hero.dart';
import 'device_annotations.dart';

/// Mirrors the Windows PeerDevicePage: header, active-session banner,
/// wallpaper hero with action dock, and the OS / IP / last-active strip.
class PeerDevicePage extends ConsumerStatefulWidget {
  const PeerDevicePage({super.key, required this.deviceId});

  final String deviceId;

  @override
  ConsumerState<PeerDevicePage> createState() => _PeerDevicePageState();
}

class _PeerDevicePageState extends ConsumerState<PeerDevicePage> {
  bool _applyingPeerAction = false;
  bool _invitingExtDisplay = false;
  bool _requestingRemoteUpdate = false;

  String get deviceId => widget.deviceId;

  bool _canDisconnect(AppController app, AccountDeviceDto device) =>
      app.isLoggedIn &&
      app.signaling.supportsPeerSessionActions &&
      device.isOnline &&
      device.isBeingControlled &&
      device.activeSessionId?.isNotEmpty == true &&
      device.controllerDeviceId?.isNotEmpty == true;

  bool _sameSession(AppController app, AccountDeviceDto device) {
    final current = app.findAccountDevice(deviceId);
    return current != null &&
        _canDisconnect(app, current) &&
        current.deviceId == device.deviceId &&
        current.activeSessionId == device.activeSessionId &&
        current.controllerDeviceId == device.controllerDeviceId &&
        current.controllerUserId == device.controllerUserId;
  }

  bool _canBlockController(AppController app, AccountDeviceDto device) {
    final account = app.account;
    final controllerId = device.controllerUserId;
    return _canDisconnect(app, device) &&
        device.isComputerDevice &&
        account != null &&
        !account.locked &&
        controllerId != null &&
        controllerId.isNotEmpty &&
        controllerId.toLowerCase() != account.userId.toLowerCase();
  }

  Future<void> _applyPeerAction(
    AppController app,
    AccountDeviceDto device, {
    required bool blacklist,
  }) async {
    final userId = app.account?.userId;
    if (_applyingPeerAction) return;
    _applyingPeerAction = true;
    try {
      final PeerSessionResult result;
      if (!_sameSession(app, device)) {
        result = PeerSessionResult.changed;
      } else if (blacklist && !_canBlockController(app, device)) {
        result = PeerSessionResult.failed;
      } else {
        result = await app.signaling.sendPeerSessionAction(
          device,
          blacklist: blacklist,
        );
      }
      if (app.account?.userId != userId) return;
      if (mounted && deviceId == device.deviceId) {
        final message = switch (result) {
          PeerSessionResult.applied => null,
          PeerSessionResult.changed => tr("远控已结束或控制方已变化，请查看当前会话。"),
          PeerSessionResult.failed => tr("操作失败，请刷新设备列表后重试。"),
          PeerSessionResult.unconfirmed => tr("未收到操作结果，请确认当前会话状态。"),
        };
        if (message != null) OsmiumToast.show(context, message);
      }
      await app.refreshAccountDevices();
    } finally {
      _applyingPeerAction = false;
    }
  }

  Future<void> _blockController(
    AppController app,
    AccountDeviceDto device,
  ) async {
    final userId = app.account?.userId;
    if (!_sameSession(app, device) || !_canBlockController(app, device)) return;
    final confirmed = await showOsmiumConfirm(
      context,
      title: tr("拉黑当前控制方？"),
      message: tr("这会断开当前远控，并阻止对方账号控制你账号下的设备。"),
      confirmLabel: tr("拉黑"),
      destructive: true,
    );
    if (!confirmed ||
        !mounted ||
        deviceId != device.deviceId ||
        app.account?.userId != userId) {
      return;
    }

    await _applyPeerAction(app, device, blacklist: true);
  }

  Future<void> _inviteAsLocalExtendedDisplay(
    BuildContext context,
    AppController app,
    AccountDeviceDto device,
  ) async {
    if (_invitingExtDisplay) return;
    setState(() => _invitingExtDisplay = true);
    OsmiumToast.show(
      context,
      tr("已向「{0}」发送扩展屏邀请，请在目标设备确认…", [device.displayName]),
    );
    try {
      final res = await app.inviteDeviceAsExtendedDisplay(device);
      if (!context.mounted) return;
      if (res.ok) {
        if (res.code == 'ALREADY_CONNECTED') {
          OsmiumToast.show(context, tr("「{0}」已作为扩展屏连接", [device.displayName]));
        } else {
          OsmiumToast.show(
            context,
            tr("「{0}」已接受，正在建立扩展屏…", [device.displayName]),
          );
        }
      } else {
        OsmiumToast.show(context, res.message);
      }
    } finally {
      if (mounted) setState(() => _invitingExtDisplay = false);
    }
  }

  Future<void> _power(
    BuildContext context,
    AppController app,
    AccountDeviceDto device,
    String action,
    String label,
  ) async {
    if (action != 'wake' &&
        !await showOsmiumConfirm(
          context,
          title: '$label「${device.displayName}」？',
          confirmLabel: label,
          destructive: true,
        )) {
      return;
    }
    final res = await app.executeRemotePowerAction(device, action);
    if (context.mounted) {
      OsmiumToast.show(context, res.ok ? tr("已发送{0}指令", [label]) : res.message);
    }
  }

  Future<void> _remoteUpdate(AppController app, AccountDeviceDto device) async {
    final userId = app.account?.userId;
    if (_requestingRemoteUpdate || userId == null) return;
    setState(() => _requestingRemoteUpdate = true);
    try {
      final confirmed = await showOsmiumConfirm(
        context,
        title: tr("远程更新"),
        message: tr("让{0}检查并安装最新可用版本？更新期间，该设备会暂时离线。", [device.displayName]),
        confirmLabel: tr("更新"),
      );
      if (!mounted || !confirmed || app.account?.userId != userId) return;
      final status = await app.accountService.requestDeviceUpdate(
        device.deviceId,
        userId,
      );
      if (!mounted || app.account?.userId != userId) return;
      OsmiumToast.show(context, switch (status) {
        'started' => tr("目标设备已启动更新。"),
        'current' => tr("目标设备已是最新可用版本。"),
        'busy' => tr("目标设备正在使用中，请等设备空闲后重试。"),
        'unavailable' => tr("目标设备已离线或暂不支持远程更新。"),
        'unconfirmed' => tr("未收到目标设备的确认，请稍后查看设备状态。"),
        _ => tr("未能启动远程更新，请稍后重试。"),
      });
    } finally {
      if (mounted) setState(() => _requestingRemoteUpdate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final d = app.findAccountDevice(deviceId);
    if (d == null) {
      return OsmiumPage(
        title: tr("设备"),
        children: [
          EmptyState(icon: CupertinoIcons.desktopcomputer, title: tr("设备已移除")),
        ],
      );
    }
    return ListenableBuilder(
      listenable: app.host,
      builder: (context, _) => _buildContent(context, app, d),
    );
  }

  Widget _buildContent(
    BuildContext context,
    AppController app,
    AccountDeviceDto d,
  ) {
    final hostStreaming = app.host.streaming;
    final canConnect = d.isOnline && d.allowRemote;
    final viewOnly = canConnect && !d.allowInput;
    final canInviteExtClient =
        app.isLoggedIn && AppController.canBeExtendedDisplayClient(d);
    final extDisplayActive = app.host.isDeviceExtendedDisplayActive(deviceId);
    final canConnectAsExtDisplay =
        app.isLoggedIn &&
        AppController.canBeExtendedDisplayHost(d) &&
        d.isOnline;
    final controlled = d.isBeingControlled;
    final uid = app.account?.userId ?? '';
    final selfController =
        uid.isNotEmpty &&
        (d.controllerUserId ?? '').toLowerCase() == uid.toLowerCase();
    final supportsPower = d.isComputerDevice && d.allowRemotePower;
    final canPower = !hostStreaming && app.isLoggedIn;
    final canUpdate =
        d.isOnline &&
        d.supportsRemoteUpdate &&
        d.deviceId != app.identity.deviceId &&
        app.isLoggedIn &&
        app.account?.locked == false;

    void connect({required bool viewOnly}) {
      final current = app.findAccountDevice(d.deviceId);
      if (!mounted ||
          deviceId != d.deviceId ||
          current == null ||
          !current.isOnline ||
          !current.allowRemote ||
          (!viewOnly && !current.allowInput)) {
        return;
      }
      ShellScope.of(context).openSession(
        SessionConnectRequest(
          targetDeviceId: d.deviceId,
          targetDeviceName: current.displayName,
          sameAccount: true,
          viewOnly: viewOnly,
        ),
      );
    }

    final startViewing = canConnect ? () => connect(viewOnly: true) : null;
    final startRemoteControl = canConnect && d.allowInput
        ? () => connect(viewOnly: false)
        : null;

    Future<void> openFiles() => ShellScope.of(context).openSession(
      SessionConnectRequest(
        targetDeviceId: deviceId,
        targetDeviceName: d.displayName,
        targetOsVersion: d.osVersion,
        sameAccount: true,
        fileTransferOnly: true,
      ),
    );

    void connectAsExtendedDisplay() {
      final spec = RemoteSessionController.resolveNativeExtendedDisplaySpec();
      ShellScope.of(context).openSession(
        SessionConnectRequest(
          targetDeviceId: deviceId,
          targetDeviceName: d.displayName,
          sameAccount: true,
          extendedDisplay: true,
          extendedDisplayWidth: spec.width,
          extendedDisplayHeight: spec.height,
          extendedDisplayRefreshRate: spec.refreshRate,
        ),
      );
    }

    Future<void> rename() async {
      final name = await showOsmiumTextInput(
        context,
        title: tr("重命名设备"),
        initial: d.displayName,
        maxLength: 32,
      );
      if (name == null || name.isEmpty) return;
      final ok = await app.renameRemoteDevice(deviceId, name);
      if (!ok && context.mounted) OsmiumToast.show(context, tr("重命名失败"));
    }

    void copyId() => Clipboard.setData(
      ClipboardData(text: DeviceIdentity.formatDeviceId(deviceId)),
    );

    String? title;
    if (controlled) {
      String pick(List<String?> names, String fallback) => names
          .map((n) => n?.trim() ?? '')
          .firstWhere((n) => n.isNotEmpty, orElse: () => fallback);
      final controllerId = d.controllerDeviceId ?? '';
      final who = selfController
          ? pick([
              app.findAccountDevice(controllerId)?.displayName,
              d.controllerDeviceName,
            ], DeviceIdentity.formatDeviceId(controllerId))
          : pick([d.controllerUserName, d.controllerDeviceName], tr("远控用户"));
      final whom = selfController
          ? d.displayName
          : pick([d.hostDisplayName], d.displayName);
      title = tr("{0}正在远控{1}", [who, whom]);
    }

    return OsmiumPage(
      title: '',
      spacing: 18,
      children: [
        DeviceHeader(
          name: d.displayName,
          subtitle: DeviceIdentity.formatDeviceId(deviceId),
          online: d.isOnline,
          controlled: controlled,
          menu: [
            MacosPulldownMenuItem(
              title: viewOnly
                  ? MacosTooltip(
                      message: tr("目标设备尚未授权键鼠控制"),
                      child: OsmiumText(tr("远程控制")),
                    )
                  : OsmiumText(tr("远程控制")),
              enabled: startRemoteControl != null,
              onTap: startRemoteControl,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(tr("仅观看")),
              enabled: canConnect,
              onTap: startViewing,
            ),
            if (canConnectAsExtDisplay)
              MacosPulldownMenuItem(
                title: OsmiumText(tr("作为扩展显示器")),
                onTap: connectAsExtendedDisplay,
              ),
            if (extDisplayActive || (canInviteExtClient && d.isOnline))
              MacosPulldownMenuItem(
                title: OsmiumText(
                  extDisplayActive ? tr("断开扩展屏") : tr("作为本机扩展屏"),
                ),
                enabled:
                    extDisplayActive ||
                    (app.host.isVirtualDisplaySupported &&
                        !_invitingExtDisplay),
                onTap: extDisplayActive
                    ? () => app.host.disconnectExtendedDisplayByDevice(deviceId)
                    : () => _inviteAsLocalExtendedDisplay(context, app, d),
              ),
            if (canUpdate)
              MacosPulldownMenuItem(
                title: OsmiumText(tr("远程更新")),
                enabled: !_requestingRemoteUpdate,
                onTap: () => _remoteUpdate(app, d),
              ),
            if (_canBlockController(app, d))
              MacosPulldownMenuItem(
                title: OsmiumText(tr("拉黑控制方…")),
                onTap: () => _blockController(app, d),
              ),
            const MacosPulldownMenuDivider(),
            MacosPulldownMenuItem(
              title: OsmiumText(tr("重命名设备")),
              enabled: !hostStreaming,
              onTap: rename,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(tr("备注和颜色标签")),
              enabled: !hostStreaming && app.account?.locked == false,
              onTap: () => editDeviceAnnotations(context, app, d),
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(tr("复制识别码")),
              onTap: copyId,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(tr("刷新")),
              onTap: app.refreshAccountDevices,
            ),
          ],
        ),
        if (title != null && d.isOnline && app.isLoggedIn)
          _PeerControlBanner(
            title: title,
            onDisconnect: _canDisconnect(app, d)
                ? () => _applyPeerAction(app, d, blacklist: false)
                : null,
          ),
        DeviceHero(
          wallpaper: app.wallpaperPathFor(deviceId),
          wallpaperAction: DockAction(
            CupertinoIcons.desktopcomputer,
            viewOnly ? tr("开始观看") : tr("开始远控"),
            viewOnly ? startViewing : startRemoteControl,
          ),
          overlayTitle: title,
          overlaySince: d.sessionStartedAt > 0
              ? DateTime.fromMillisecondsSinceEpoch(d.sessionStartedAt)
              : null,
          actions: [
            if (app.isLoggedIn && d.isComputerDevice)
              DockAction(
                CupertinoIcons.folder,
                tr("文件传输"),
                d.isOnline ? openFiles : null,
              ),
            DockAction(CupertinoIcons.eye, tr("仅观看"), startViewing),
            if (app.isLoggedIn && AppController.canBeExtendedDisplayHost(d))
              DockAction(
                CupertinoIcons.rectangle_on_rectangle,
                tr("作为扩展显示器"),
                canConnectAsExtDisplay ? connectAsExtendedDisplay : null,
              ),
            if (extDisplayActive || canInviteExtClient)
              DockAction(
                extDisplayActive
                    ? CupertinoIcons.xmark_rectangle
                    : CupertinoIcons.plus_rectangle_on_rectangle,
                extDisplayActive
                    ? tr("断开扩展屏")
                    : (_invitingExtDisplay ? tr("邀请中…") : tr("作为本机扩展屏")),
                extDisplayActive
                    ? () => app.host.disconnectExtendedDisplayByDevice(deviceId)
                    : (d.isOnline &&
                              app.host.isVirtualDisplaySupported &&
                              !_invitingExtDisplay
                          ? () => _inviteAsLocalExtendedDisplay(context, app, d)
                          : null),
              ),
            if (supportsPower && !d.isOnline)
              DockAction(
                CupertinoIcons.power,
                tr("远程开机"),
                canPower && d.wolMacs.isNotEmpty
                    ? () => _power(context, app, d, 'wake', tr("远程开机"))
                    : null,
              ),
            if (supportsPower && d.isOnline) ...[
              DockAction(
                CupertinoIcons.arrow_clockwise,
                tr("远程重启"),
                canPower
                    ? () => _power(context, app, d, 'restart', tr("远程重启"))
                    : null,
              ),
              DockAction(
                CupertinoIcons.power,
                tr("远程关机"),
                canPower
                    ? () => _power(context, app, d, 'shutdown', tr("远程关机"))
                    : null,
                danger: true,
              ),
            ],
          ],
          more: [
            MacosPulldownMenuItem(
              title: OsmiumText(tr("重命名设备")),
              enabled: !hostStreaming,
              onTap: rename,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(tr("复制识别码")),
              onTap: copyId,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(tr("刷新")),
              onTap: app.refreshAccountDevices,
            ),
            const MacosPulldownMenuDivider(),
            MacosPulldownMenuItem(
              title: OsmiumText(tr("已登录设备")),
              onTap: () =>
                  ShellScope.of(context).navigate(ShellDestination.account),
            ),
          ],
        ),
        if (d.note case final note? when note.isNotEmpty)
          OsmiumText(
            note,
            style: TextStyle(color: OsmiumMacTheme.secondaryText(context)),
          ),
        OsmiumCard(
          child: Row(
            children: [
              _Meta(tr("操作系统"), d.osVersion.isEmpty ? '-' : d.osVersion),
              _Meta(tr("最近登录IP"), d.lastIp.isEmpty ? '-' : d.lastIp),
              _Meta(tr("最近活跃时间"), _formatTime(d.lastActiveAt)),
            ],
          ),
        ),
      ],
    );
  }
}

String _formatTime(int raw) {
  if (raw <= 0) return '-';
  // The server sends milliseconds; ISO strings are parsed to seconds.
  final t = DateTime.fromMillisecondsSinceEpoch(
    raw < 100000000000 ? raw * 1000 : raw,
  );
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

class _Meta extends StatelessWidget {
  const _Meta(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          OsmiumText(
            label,
            style: TextStyle(
              fontSize: 12,
              color: OsmiumMacTheme.secondaryText(context),
            ),
          ),
          OsmiumText(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

class _PeerControlBanner extends StatelessWidget {
  const _PeerControlBanner({required this.title, required this.onDisconnect});

  final String title;
  final VoidCallback? onDisconnect;

  @override
  Widget build(BuildContext context) => OsmiumCard(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: Row(
      spacing: 12,
      children: [
        Expanded(
          child: OsmiumText(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MacosTheme.of(context).typography.headline,
          ),
        ),
        OsmiumButton(
          secondary: true,
          onPressed: onDisconnect,
          child: OsmiumText(tr("断开远控")),
        ),
      ],
    ),
  );
}
