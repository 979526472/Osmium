import 'dart:async';
import 'dart:io';

import '../../core/constants/osmium_constants.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/osmium_settings.dart';
import '../engine/platform_bridge.dart';
import '../network/wake_on_lan_service.dart';
import '../signaling/signaling_client.dart';
import 'host_session_controller.dart';

class _HostedLaunch {
  _HostedLaunch(this.id, this.peer, this.user);
  final String id;
  final String peer;
  final String user;
  final key = DeviceIdentity.generateDeviceSecret();
  Timer? deadline;
  String? sessionId;
  bool ready = false;
}

class HostAccountActions {
  HostAccountActions(
    this._signaling,
    this._platform,
    this._host,
    this._settings,
    this._userId,
    this._deviceId,
  ) {
    _host.onDesktopStarted = _desktopStarted;
    _host.onDesktopEnded = _desktopEnded;
  }

  final SignalingClient _signaling;
  final PlatformBridge _platform;
  final HostSessionController _host;
  final OsmiumSettings Function() _settings;
  final String? Function() _userId;
  final String Function() _deviceId;
  final _seen = <String, DateTime>{};
  _HostedLaunch? _launch;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    _host.onDesktopStarted = null;
    _host.onDesktopEnded = null;
    cancelLaunch();
  }

  void cancelLaunch() {
    final launch = _launch;
    if (launch != null) _finishLaunch(launch);
  }

  void _finishLaunch(_HostedLaunch launch) {
    if (!identical(_launch, launch)) return;
    _launch = null;
    launch.deadline?.cancel();
    unawaited(_platform.endQuickLaunch(launch.key));
  }

  void _desktopStarted(IncomingConnectEvent request) {
    final launch = _launch;
    if (launch == null) return;
    if (!launch.ready || !request.sameAccountVerified || request.clientId != launch.peer ||
        _userId()?.toLowerCase() != launch.user.toLowerCase()) {
      _finishLaunch(launch);
      return;
    }
    launch.deadline?.cancel();
    launch.sessionId = request.sessionId;
  }

  void _desktopEnded(String sessionId, bool interrupted) {
    final launch = _launch;
    if (launch == null || launch.sessionId != sessionId) return;
    launch.sessionId = null;
    if (interrupted) {
      launch.deadline = Timer(const Duration(seconds: 15), () => _finishLaunch(launch));
    } else {
      _finishLaunch(launch);
    }
  }

  bool _authorized(String requester) =>
      !_disposed &&
      _signaling.isAccountAuthenticated &&
      requester.isNotEmpty &&
      _userId()?.toLowerCase() == requester.toLowerCase();

  bool _first(String id) {
    final now = DateTime.now();
    _seen.removeWhere(
      (_, time) => now.difference(time) > const Duration(minutes: 5),
    );
    if (id.isEmpty || id.length > 128 || _seen.containsKey(id)) return false;
    if (_seen.length >= 512) return false;
    _seen[id] = now;
    return true;
  }

  Future<void> handle(Map<String, dynamic> command) async {
    final requester = (command['requesterUserId'] ?? '').toString();
    final peer = DeviceIdentity.normalizeDeviceId(
      (command['requesterDeviceId'] ?? '').toString(),
    );
    final type = command['type'];
    if (type is! String) return;
    if (type == 'quick_launch_cancel') {
      final launch = _launch;
      if (launch != null && launch.peer == peer && launch.id == command['requestId'] &&
          _authorized(launch.user)) {
        _finishLaunch(launch);
      }
      return;
    }
    if (!_authorized(requester)) return;
    final issued = command['issuedAt'];
    final stale =
        issued is int &&
        issued > 0 &&
        (DateTime.now().millisecondsSinceEpoch - issued).abs() > 60000;
    if (type == 'power_wol_relay') {
      final commandId = command['commandId'];
      final macs = switch (command['macs']) {
        final List values => values.whereType<String>().take(6).toList(),
        _ => const <String>[],
      };
      if (stale ||
          commandId is! String ||
          commandId.isEmpty ||
          macs.isEmpty ||
          !_first('wake:$commandId')) {
        return;
      }
      await WakeOnLanService.sendMagicPackets(
        macAddresses: macs,
        targetBroadcasts: switch (command['broadcasts']) {
          final List values => values.whereType<String>().take(8).toList(),
          _ => const <String>[],
        },
      );
      return;
    }
    if (type == 'power_command') {
      final target = DeviceIdentity.normalizeDeviceId(
        (command['targetDeviceId'] ?? '').toString(),
      );
      final action = command['action'];
      final commandId = command['commandId'];
      if (!_settings().hostAllowRemotePower ||
          target != _deviceId() ||
          stale ||
          (action != 'restart' && action != 'shutdown') ||
          commandId is! String ||
          commandId.isEmpty ||
          !_first('power:$commandId')) {
        return;
      }
      final delay = command['delaySeconds'];
      await Future<void>.delayed(
        Duration(seconds: delay is int ? delay.clamp(1, 30) : 3),
      );
      if (_authorized(requester) &&
          _settings().hostAllowRemotePower &&
          target == _deviceId()) {
        await _platform.performPowerAction(action as String);
      }
      return;
    }

    final id = (command['requestId'] ?? '').toString();
    if (peer.length < 6 || peer.length > 12 || id.isEmpty || id.length > 128) {
      return;
    }
    bool reply(Map<String, dynamic> payload) {
      if (!_authorized(requester)) return false;
      return _signaling.sendJson({
        'type': '${type.substring(0, type.length - 4)}_res',
        'requestId': id,
        'requesterDeviceId': peer,
        ...payload,
      });
    }

    void fail(int code, String reason) => reply({
      if (type == 'quick_launch_start_req') 'status': 'failed',
      'ok': false,
      'code': code,
      'reason': reason,
    });

    if (!_settings().hostAllowQuickLaunch) {
      return fail(OsmiumErrorCode.quickLaunchDisabled, 'QUICK_LAUNCH_DISABLED');
    }
    const missing = OsmiumErrorCode.quickLaunchNotFound;
    try {
      final path = (command['path'] ?? command['exePath'] ?? '').toString();
      switch (type) {
        case 'quick_launch_browse_req':
          reply(await browse(path));
        case 'quick_launch_validate_req':
          reply(await validate(path));
        case 'quick_launch_start_req':
          if (_host.isControllingDevice(peer)) {
            return fail(OsmiumErrorCode.reverseSession, '');
          }
          if (!_host.canAcceptConnection) {
            return fail(OsmiumErrorCode.remoteDisabled, 'REMOTE_DISABLED');
          }
          if (_launch != null) {
            return fail(OsmiumErrorCode.concurrentOperation, 'HOST_BUSY');
          }
          if (!_first('launch:$peer:$id')) return;
          final launch = _launch = _HostedLaunch(id, peer, requester);
          try {
            final resolved = await _resolve(path, await _roots());
            if (!_authorized(requester) || !identical(_launch, launch)) return;
            if (_host.isControllingDevice(peer)) {
              return fail(OsmiumErrorCode.reverseSession, '');
            }
            if (!_settings().hostAllowQuickLaunch ||
                !_host.canAcceptConnection) {
              return fail(OsmiumErrorCode.remoteDisabled, 'REMOTE_DISABLED');
            }
            if (resolved == null || !resolved.toLowerCase().endsWith('.app')) {
              return fail(missing, 'BINARY_NOT_FOUND');
            }
            if (!reply({'status': 'launching', 'ok': true, 'code': 0})) return;
            final pid = await _platform.launchApplication(resolved, launchKey: launch.key)
                .timeout(const Duration(seconds: 35), onTimeout: () => null);
            if (!identical(_launch, launch)) return;
            if (pid == null || pid <= 0) return fail(missing, 'LAUNCH_FAILED');
            if (!reply({'status': 'ready', 'ok': true, 'code': 0, 'pid': pid})) return;
            launch.ready = true;
            launch.deadline = Timer(const Duration(minutes: 1), () => _finishLaunch(launch));
          } finally {
            if (!launch.ready) _finishLaunch(launch);
          }
      }
    } on FileSystemException {
      fail(missing, 'PATH_NOT_FOUND');
    }
  }

  // Used by the on-device picker and by authenticated remote requests.
  static Future<Map<String, dynamic>> browse(String path) async {
    final roots = await _roots();
    final requested = path.isEmpty ? '' : await _resolve(path, roots);
    if (requested == null || requested.toLowerCase().endsWith('.app')) {
      return _missing('DIRECTORY_NOT_FOUND');
    }
    final entries = requested.isEmpty
        ? roots.map(Directory.new).toList()
        : await Directory(requested)
              .list(followLinks: false)
              .where((e) => e is Directory)
              .take(500)
              .toList();
    entries.sort(
      (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
    );
    final directories = <Map<String, String>>[];
    final applications = <Map<String, String>>[];
    for (final entry in entries) {
      final app = entry.path.toLowerCase().endsWith('.app');
      (app ? applications : directories).add(_entry(entry.path));
    }
    return {
      'ok': true,
      'code': 0,
      'currentPath': requested,
      'parentPath': requested.isEmpty || roots.contains(requested)
          ? ''
          : Directory(requested).parent.path,
      'directories': directories,
      'executables': applications,
    };
  }

  static Future<Map<String, dynamic>> validate(String path) async {
    final resolved = await _resolve(path, await _roots());
    if (resolved == null) return _missing('BINARY_NOT_FOUND');
    final app = resolved.toLowerCase().endsWith('.app');
    final candidates = app
        ? const <Map<String, String>>[]
        : await Directory(resolved)
              .list(followLinks: false)
              .where(
                (e) => e is Directory && e.path.toLowerCase().endsWith('.app'),
              )
              .take(500)
              .map((e) => _entry(e.path))
              .toList();
    if (!app && candidates.isEmpty) {
      return _missing('BINARY_NOT_FOUND');
    }
    return {
      'ok': true,
      'code': 0,
      'needsExeSelection': !app,
      'directoryPath': app ? Directory(resolved).parent.path : resolved,
      'resolvedExePath': app ? resolved : '',
      'suggestedName': _entry(resolved)['name'],
      'candidates': candidates,
    };
  }

  static Map<String, dynamic> _missing(String reason) => {
    'ok': false,
    'code': OsmiumErrorCode.quickLaunchNotFound,
    'reason': reason,
  };

  static Map<String, String> _entry(String path) {
    final name = Directory(path).uri.pathSegments
        .where((s) => s.isNotEmpty)
        .last;
    return {
      'name': name.replaceFirst(RegExp(r'\.app$', caseSensitive: false), ''),
      'path': path,
    };
  }

  static Future<List<String>> _roots() async {
    final home = Platform.environment['HOME'];
    final paths = [
      '/Applications',
      '/System/Applications',
      if (home != null) '$home/Applications',
    ];
    return [
      for (final path in paths)
        if (await Directory(path).exists())
          await Directory(path).resolveSymbolicLinks(),
    ];
  }

  static Future<String?> _resolve(String path, List<String> roots) async {
    if (!path.startsWith('/') ||
        path.length > 4096 ||
        path.contains('\u0000')) {
      return null;
    }
    final dir = Directory(path);
    if (!await dir.exists()) return null;
    final resolved = await dir.resolveSymbolicLinks();
    return roots.any(
          (root) => resolved == root || resolved.startsWith('$root/'),
        )
        ? resolved
        : null;
  }
}
