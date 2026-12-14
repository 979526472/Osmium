import 'package:flutter/widgets.dart';

import '../../core/strings.dart';
import '../widgets/osmium_dialogs.dart';

import '../../core/models/device_identity.dart';
import '../../services/signaling/signaling_client.dart';

/// Confirmation dialog shown when a same-account host invites this Mac to act
/// as a wireless extended display.
Future<bool> showExtendedDisplayInviteDialog(
  BuildContext context,
  ExtendedDisplayInviteEvent invite,
) async {
  final hostName = invite.hostDeviceName.trim().isNotEmpty
      ? invite.hostDeviceName.trim()
      : DeviceIdentity.formatDeviceId(invite.hostDeviceId);
  final formattedId = DeviceIdentity.formatDeviceId(invite.hostDeviceId);

  return showOsmiumConfirm(
    context,
    title: tr("收到无线扩展屏邀请"),
    message: tr(
      "同账号设备「{0}」({1}) 邀请将此 Mac 作为无线扩展显示器。\n\n接受后将全屏或窗口显示该设备的扩展桌面，是否允许？",
      [hostName, formattedId],
    ),
    confirmLabel: tr("作为扩展屏连接"),
    cancelLabel: tr("拒绝"),
  );
}
