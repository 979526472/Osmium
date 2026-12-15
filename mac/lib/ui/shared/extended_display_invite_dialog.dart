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
    title: appStrings.wirelessDisplayInvitation,
    message: appStrings.wirelessDisplayInvite(hostName, formattedId),
    confirmLabel: appStrings.connectAsDisplay,
    cancelLabel: appStrings.deny,
  );
}
