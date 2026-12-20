import 'package:flutter/widgets.dart';

import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../services/session/remote_session_controller.dart';

enum ShellSection {
  localDevice,
  peerDevice,
  connect,
  quickLaunch,
  gamepad,
  portMapping,
  lan,
  messages,
  account,
  settings,
}

/// A sidebar destination. [deviceId] identifies an account peer or LAN fingerprint,
/// [tab] only for [ShellSection.settings].
@immutable
class ShellDestination {
  const ShellDestination(this.section, {this.deviceId, this.tab = 0});

  static const localDevice = ShellDestination(ShellSection.localDevice);
  static const connect = ShellDestination(ShellSection.connect);
  static const quickLaunch = ShellDestination(ShellSection.quickLaunch);
  static const gamepad = ShellDestination(ShellSection.gamepad);
  static const portMapping = ShellDestination(ShellSection.portMapping);
  static const lan = ShellDestination(ShellSection.lan);
  static const messages = ShellDestination(ShellSection.messages);
  static const account = ShellDestination(ShellSection.account);
  static const settings = ShellDestination(ShellSection.settings);
  static const hostSettings = ShellDestination(ShellSection.settings, tab: 1);

  const ShellDestination.lanPeer(String fingerprint)
    : this(ShellSection.lan, deviceId: fingerprint);

  const ShellDestination.peer(String id)
    : this(ShellSection.peerDevice, deviceId: id);

  final ShellSection section;
  final String? deviceId;
  final int tab;

  @override
  bool operator ==(Object other) =>
      other is ShellDestination &&
      other.section == section &&
      other.deviceId == deviceId &&
      other.tab == tab;

  @override
  int get hashCode => Object.hash(section, deviceId, tab);
}

/// What pages can ask of the main window: switch sidebar destination or open
/// a remote session (which takes over the whole window).
class ShellScope extends InheritedWidget {
  const ShellScope({
    super.key,
    required this.navigate,
    required this.openSession,
    required this.sessionOpen,
    this.viewOnlyByTarget = const {},
    required super.child,
  });

  final void Function(ShellDestination destination) navigate;
  final Future<void> Function(SessionConnectRequest request) openSession;

  /// True while a remote session window is up.
  final bool sessionOpen;

  // Absent until the first frame, and while reconnecting.
  final Map<String, bool> viewOnlyByTarget;

  bool? viewingOnly(AccountDeviceDto peer) {
    final target = DeviceIdentity.normalizeDeviceId(peer.deviceId);
    final viewOnly = viewOnlyByTarget[target];
    return viewOnly == null ? null : viewOnly || peer.requiresViewOnly;
  }

  static ShellScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ShellScope>();
    assert(scope != null, 'ShellScope missing above $context');
    return scope!;
  }

  @override
  bool updateShouldNotify(ShellScope oldWidget) =>
      sessionOpen != oldWidget.sessionOpen ||
      viewOnlyByTarget != oldWidget.viewOnlyByTarget;
}
