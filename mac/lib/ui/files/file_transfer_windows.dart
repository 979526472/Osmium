import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/strings.dart';
import '../shell/window_language.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/osmium_settings.dart';
import '../../services/session/remote_session_controller.dart';
import '../../services/signaling/signaling_client.dart';
import '../../state/app_controller.dart';
import 'standalone_file_page.dart';

const _fileWindowChannel = MethodChannel('com.osmium.mac/file_window');
const _native = MethodChannel('com.osmium.mac/native');

/// The main isolate owns registration and forwards only this window's file sessions.
class FileTransferWindows {
  FileTransferWindows(this._app);

  final AppController _app;
  final _windows = <String, _FileWindow>{};
  final _sessions = <String, _FileWindow>{};

  Future<bool> open(SessionConnectRequest request) async {
    final user = _app.accountService.session?.userId;
    if (user == null || user.isEmpty) return false;
    final target = DeviceIdentity.normalizeDeviceId(request.targetDeviceId);
    if (_windows.containsKey(target)) return true;
    final port = ReceivePort();
    final name = 'osmium-file-${DeviceIdentity.generateDeviceSecret()}';
    if (!IsolateNameServer.registerPortWithName(port.sendPort, name)) {
      port.close();
      return false;
    }
    final window = _FileWindow(target, name, port, user, _app.accountService.apiBaseUrl);
    _windows[target] = window;
    final signaling = _app.signaling;
    if (_windows.length == 1) {
      signaling.forwardFileWindowMessage = _forward;
    }
    void publish() => _publish(window);
    _app.addListener(publish);
    final state = signaling.stateStream.listen((_) => _publish(window));
    final auth = signaling.accountAuthStatusStream.listen(
      (_) => _publish(window),
    );
    final account = _app.accountService.sessionStream.listen((session) {
      if (session?.userId != user) window.revoke();
    });
    port.listen((message) => unawaited(_receive(window, request, message)));
    try {
      return await _native.invokeMethod<bool>('openFileTransferWindow', {
            'port': name,
            'title': appStrings.fileTransferTitle(request.targetDeviceName),
          }) ??
          false;
    } finally {
      _app.removeListener(publish);
      await account.cancel();
      await state.cancel();
      await auth.cancel();
      _detach(window);
    }
  }

  Map<String, Object> _state() => {
    'language': _app.settings.languagePreference.name,
    'signaling': _app.signaling.sessionWindowState,
    'proxy': _app.signaling.proxy.systemProxy,
    'bypass': _app.signaling.proxy.bypass,
  };

  bool _owns(_FileWindow window) =>
      !window.revoked && _app.accountService.session?.userId == window.user &&
      _app.accountService.apiBaseUrl == window.server;

  void _publish(_FileWindow window) {
    if (_owns(window)) window.client?.send(['state', jsonEncode(_state())]);
  }

  bool _forward(String session, String raw) {
    final window = _sessions[session.toUpperCase()];
    if (window == null || !_owns(window)) return false;
    final client = window.client;
    if (client == null) return false;
    client.send(['signal', raw]);
    return true;
  }

  Future<void> _receive(
    _FileWindow window,
    SessionConnectRequest request,
    Object? message,
  ) async {
    if (!identical(_windows[window.target], window)) return;
    if (message case ['hello', final SendPort client]
        when window.client == null) {
      window.client = client;
      if (!_owns(window)) {
        window.revoke();
        return;
      }
      client.send([
        'ready',
        jsonEncode({
          ..._state(),
          'target': window.target,
          'name': request.targetDeviceName,
          'osVersion': request.targetOsVersion,
          'settings': _app.settings.toJson(),
        }),
      ]);
    } else if (!_owns(window)) {
      return;
    } else if (message case ['send', final String payload]) {
      _send(window, jsonDecode(payload) as Map<String, dynamic>);
    } else if (message case [
      'call',
      final String action,
      final Object? value,
      final SendPort reply,
    ]) {
      try {
        final result = switch (action) {
          'ensure' => await _app.signaling.ensureConnectedAndResponsive(
            timeout: Duration(milliseconds: value as int),
          ),
          'token' =>
            await _app.refreshLtokenForRemoteConnect() ??
                _app.accountService.currentLtoken,
          _ => null,
        };
        _publish(window);
        reply.send(_owns(window) ? result : null);
      } catch (_) {
        reply.send(null);
      }
    }
  }

  void _send(_FileWindow window, Map<String, dynamic> message) {
    final sid = message['sessionId'];
    if (sid is! String || sid.isEmpty) return;
    final key = sid.toUpperCase();
    final type = message['type'];
    if (type == 'connect_request') {
      final owner = _sessions[key];
      if (_app.host.windowLocked ||
          !isFileWorkspaceRequest(message) ||
          message['targetDeviceId'] != window.target ||
          (owner != null && !identical(owner, window))) {
        window.client?.send([
          'signal',
          jsonEncode({
            'type': 'connect_reject',
            'sessionId': sid,
            'code': 'FILE_TRANSFER_NOT_ALLOWED',
          }),
        ]);
        return;
      }
      _sessions[key] = window;
      window.sessions[key] = sid;
    }
    if (!identical(_sessions[key], window)) return;
    switch (type) {
      case 'session_end':
        _end(
          window,
          key,
          sid,
          reason: message['reason'] as String?,
          failed: message['failed'] == true,
        );
      case 'connect_request':
      case 'connect_auth':
      case 'bridge_candidates':
        _app.signaling.sendJson(message);
    }
  }

  void _end(
    _FileWindow window,
    String key,
    String sid, {
    String? reason,
    bool failed = false,
  }) {
    _sessions.remove(key);
    window.sessions.remove(key);
    _app.signaling.sendSessionEnd(
      sessionId: sid,
      targetDeviceId: window.target,
      reason: reason ?? 'client_disconnect',
      failed: failed,
    );
  }

  void _detach(_FileWindow window) {
    if (!identical(_windows[window.target], window)) return;
    _windows.remove(window.target);
    IsolateNameServer.removePortNameMapping(window.name);
    window.port.close();
    for (final entry in window.sessions.entries.toList()) {
      _end(window, entry.key, entry.value);
    }
    if (_windows.isEmpty &&
        _app.signaling.forwardFileWindowMessage == _forward) {
      _app.signaling.forwardFileWindowMessage = null;
    }
  }

  void dispose() {
    for (final window in _windows.values.toList()) {
      window.revoke();
      _detach(window);
    }
  }
}

class _FileWindow {
  _FileWindow(this.target, this.name, this.port, this.user, this.server);
  final String server;
  final String target;
  final String user;
  final String name;
  final ReceivePort port;
  final sessions = <String, String>{};
  SendPort? client;
  bool revoked = false;

  void revoke() {
    revoked = true;
    client?.send(['close']);
  }
}

class FileTransferWindowClient {
  FileTransferWindowClient(this._owner) {
    signaling = SignalingClient.sessionWindow(
      send: (message) {
        _owner.send(['send', jsonEncode(message)]);
        return signaling.state == SignalingConnectionState.connected;
      },
      ensureConnected: (timeout) async =>
          await call<bool>('ensure', timeout.inMilliseconds) ?? false,
    );
  }

  final SendPort _owner;
  late final SignalingClient signaling;
  final _boot = Completer<Map<String, dynamic>>();
  // An account change can race the first frame, before the page is listening.
  final closeRequests = StreamController<void>();

  void _receive(Object? message) {
    if (message case ['ready' || 'state', final String payload]) {
      final state = jsonDecode(payload) as Map<String, dynamic>;
      updateWindowLanguage(state['language']);
      signaling.updateSessionWindowState(
        state['signaling'] as Map<String, dynamic>,
      );
      signaling.proxy.systemProxy = Map<String, String>.from(
        state['proxy'] as Map,
      );
      signaling.proxy.bypass = state['bypass'] == true;
      if (message case ['ready', _] when !_boot.isCompleted) {
        _boot.complete(state);
      }
    } else if (message case ['signal', final String raw]) {
      signaling.receiveSessionWindowMessage(raw);
    } else if (message case ['close']) {
      if (_boot.isCompleted) {
        closeRequests.add(null);
      } else {
        close();
      }
    }
  }

  Future<T?> call<T>(String action, [Object? value]) async {
    final reply = ReceivePort();
    try {
      _owner.send(['call', action, value, reply.sendPort]);
      final result = await reply.first.timeout(const Duration(seconds: 20));
      return result is T ? result : null;
    } on TimeoutException {
      return null;
    } finally {
      reply.close();
    }
  }

  void ready() => unawaited(_fileWindowChannel.invokeMethod<void>('ready'));
  void close() => unawaited(closeFileTransferWindow());
}

Future<(Widget, ThemePreference)?> startFileTransferWindow(String name) async {
  final owner = IsolateNameServer.lookupPortByName(name);
  if (owner == null) return null;
  final client = FileTransferWindowClient(owner);
  final receive = ReceivePort();
  receive.listen(client._receive);
  _fileWindowChannel.setMethodCallHandler((call) async {
    if (call.method == 'closeRequested') client.closeRequests.add(null);
  });
  owner.send(['hello', receive.sendPort]);
  try {
    final data = await client._boot.future.timeout(const Duration(seconds: 10));
    final settings = OsmiumSettings.fromJson(
      data['settings'] as Map<String, dynamic>,
    );
    final request = SessionConnectRequest(
      targetDeviceId: data['target'] as String,
      targetDeviceName: data['name'] as String,
      targetOsVersion: data['osVersion'] as String,
      sameAccount: true,
      fileTransferOnly: true,
    );
    return (
      StandaloneFilePage(request: request, window: client, settings: settings),
      settings.themePreference,
    );
  } on TimeoutException {
    receive.close();
    _fileWindowChannel.setMethodCallHandler(null);
    unawaited(client.closeRequests.close());
    return null;
  }
}

Future<void> closeFileTransferWindow() =>
    _fileWindowChannel.invokeMethod<void>('close');
