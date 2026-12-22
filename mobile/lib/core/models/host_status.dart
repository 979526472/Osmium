import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:osmium_network/session_virtual_display.dart';

export 'package:osmium_network/session_virtual_display.dart';

class HostDisplayDto {
  const HostDisplayDto({
    required this.index,
    required this.width,
    required this.height,
    required this.refreshRate,
    required this.isPrimary,
    required this.name,
    required this.deviceName,
    this.displayKey,
    this.left,
    this.top,
  });

  final int index;
  final int width;
  final int height;
  final int refreshRate;
  final bool isPrimary;
  final String name;
  final String deviceName;
  final String? displayKey;
  final int? left;
  final int? top;

  factory HostDisplayDto.fromJson(Map<String, dynamic> json) {
    return HostDisplayDto(
      index: (json['index'] as num?)?.toInt() ?? 0,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      refreshRate: (json['refreshRate'] as num?)?.toInt() ?? 0,
      isPrimary: json['isPrimary'] == true,
      name: (json['name'] ?? '').toString(),
      deviceName: (json['deviceName'] ?? '').toString(),
      displayKey: json['displayKey'] as String?,
      left: (json['left'] as num?)?.toInt(),
      top: (json['top'] as num?)?.toInt(),
    );
  }
}

class HostDisplayScaleDto {
  const HostDisplayScaleDto._(this.index, this.token, this.current, this.options);

  final int index;
  final int token;
  final int current;
  final List<int> options;

  static HostDisplayScaleDto? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final index = json['index'];
    final token = json['token'];
    final current = json['scale'];
    final rawOptions = json['scales'];
    if (index is! int ||
        index < 0 ||
        index > 0x7fffffff ||
        token is! int ||
        token <= 0 ||
        token > 0xffffffff ||
        current is! int ||
        rawOptions is! List) {
      return null;
    }
    final options = rawOptions
        .whereType<int>()
        .where((scale) => scale > 0 && scale <= 0x7fffffff)
        .toSet();
    if (options.length < 2 || !options.contains(current)) return null;
    return HostDisplayScaleDto._(
      index,
      token,
      current,
      List.unmodifiable(options),
    );
  }
}

enum HostMicMode { unknown, unavailable, virtualInput, playback }

enum RemoteInputBackend {
  user(0),
  hidMaestro(3),
  usbIp(2);

  const RemoteInputBackend(this.wireValue);
  final int wireValue;
}

typedef HostInputBackend = ({
  RemoteInputBackend selected,
  bool allowed,
  bool installed,
  bool? hidMaestroAvailable,
  int failedBackend,
  bool restricted,
  int status,
});

class HostSessionStatusDto {
  const HostSessionStatusDto({
    this.activeDisplayIndex = 0,
    this.displayFirstFrameId = 0,
    this.nativeWidth = 1920,
    this.nativeHeight = 1080,
    this.streamWidth = 1920,
    this.streamHeight = 1080,
    this.fps = 60,
    this.windowsFpsLimit,
    this.transportRoute = 0,
    this.bitrateCeilingKbps,
    this.encoderBitrateKbps,
    this.hostHdrEnabled = false,
    this.hdr = false,
    this.yuv444 = false,
    this.mouseMode = 0,
    this.inputBackend,
    this.virtualSpeakerActive = false,
    this.virtualMicActive = false,
    this.micMode = HostMicMode.unknown,
    this.screenLocked = false,
    this.secureDesktopActive = false,
    this.lockPinSupported = false,
    this.lockPinReadyAt = 0,
    this.allowPrivacyScreen = false,
    this.privacyScreenActive = false,
    this.touchInput = false,
    this.touchTap = false,
    this.mouseClick = false,
    this.extendedDisplay = false,
    this.lastAction = '',
    this.lastActionSeq = 0,
    this.displays = const [],
    this.sessionVirtualDisplay,
  });

  final int activeDisplayIndex;
  final int displayFirstFrameId;
  final int nativeWidth;
  final int nativeHeight;
  final int streamWidth;
  final int streamHeight;
  final int fps;
  final ({int requested, int max})? windowsFpsLimit;
  final int transportRoute;
  final int? bitrateCeilingKbps;
  final int? encoderBitrateKbps;
  final bool hostHdrEnabled;
  final bool hdr;
  final bool yuv444;
  final int mouseMode;
  final HostInputBackend? inputBackend;
  final bool virtualSpeakerActive;
  final bool virtualMicActive;
  final HostMicMode micMode;
  final bool screenLocked;
  final bool secureDesktopActive;
  final bool lockPinSupported;
  final int lockPinReadyAt;
  bool get requiresSecureDesktopInput => screenLocked || secureDesktopActive;
  final bool allowPrivacyScreen;
  final bool privacyScreenActive;

  /// The host injects Windows touch input (protocol `InputTouch`); older
  /// hosts only take mouse events.
  final bool touchInput;
  final bool touchTap;
  final bool mouseClick;
  final bool extendedDisplay;
  final String lastAction;
  final int lastActionSeq;
  final List<HostDisplayDto> displays;
  final HostSessionVirtualDisplayDto? sessionVirtualDisplay;

  factory HostSessionStatusDto.fromJson(Map<String, dynamic> json) {
    final displays = hostDisplayEntries(json).map(HostDisplayDto.fromJson).toList();
    final desktopPair = json['desktopPair'];
    return HostSessionStatusDto(
      activeDisplayIndex: (json['activeDisplayIndex'] as num?)?.toInt() ?? 0,
      displayFirstFrameId: (json['displayFirstFrameId'] as num?)?.toInt() ?? 0,
      nativeWidth: (json['nativeWidth'] as num?)?.toInt() ?? 1920,
      nativeHeight: (json['nativeHeight'] as num?)?.toInt() ?? 1080,
      streamWidth: (json['streamWidth'] as num?)?.toInt() ?? 1920,
      streamHeight: (json['streamHeight'] as num?)?.toInt() ?? 1080,
      fps: (json['fps'] as num?)?.toInt() ?? 60,
      windowsFpsLimit: switch (json['windowsFpsLimit']) {
        {'requested': final int requested, 'max': final int max}
            when max > 0 && requested > max => (requested: requested, max: max),
        _ => null,
      },
      transportRoute: (json['transportRoute'] as num?)?.toInt() ?? 0,
      bitrateCeilingKbps: (json['bitrateKbps'] as num?)?.toInt(),
      encoderBitrateKbps: (json['encoderBitrateKbps'] as num?)?.toInt(),
      hostHdrEnabled: json['hostHdrEnabled'] == true,
      hdr: json['hdr'] == true,
      yuv444: json['yuv444'] == true,
      mouseMode: (json['mouseMode'] as num?)?.toInt() ?? 0,
      inputBackend: switch (json['keyboard']) {
        {
          'protocol': 1,
          'inputAllowed': true,
          'inputBackend': int backend,
          'virtualStatus': int status,
          'virtualAllowed': bool allowed,
        } => (
          selected: switch (backend) {
            3 => RemoteInputBackend.hidMaestro,
            2 => RemoteInputBackend.usbIp,
            _ => RemoteInputBackend.user,
          },
          allowed: allowed,
          installed: json['hasUsbIpDriver'] == true,
          hidMaestroAvailable: switch (json['keyboard']) {
            {'hidMaestroAvailable': bool value} => value,
            _ => null,
          },
          failedBackend: switch (json['keyboard']) {
            {'failedBackend': int value} => value,
            _ => 0,
          },
          restricted: json['screenLocked'] == true ||
              json['secureDesktopActive'] == true ||
              (desktopPair is Map && desktopPair['active'] == true),
          status: status,
        ),
        _ => null,
      },
      virtualSpeakerActive: json['virtualSpeakerActive'] == true,
      virtualMicActive: json['virtualMicActive'] == true,
      // Windows reports virtualMicActive even when off, but omits platform.
      micMode: switch (json) {
        {'inputAllowed': false} => HostMicMode.unavailable,
        {'micPlayback': true} => HostMicMode.playback,
        {'platform': 'windows'} => HostMicMode.virtualInput,
        {'virtualMicActive': bool _} when json['platform'] == null =>
          HostMicMode.virtualInput,
        {'micPlayback': false} => HostMicMode.unavailable,
        _ => HostMicMode.unknown,
      },
      screenLocked: json['screenLocked'] == true,
      secureDesktopActive: json['secureDesktopActive'] == true,
      lockPinSupported: json['lockPinSupported'] == true,
      lockPinReadyAt: (json['lockPinReadyAt'] as num?)?.toInt() ?? 0,
      allowPrivacyScreen: json['allowPrivacyScreen'] == true,
      privacyScreenActive: json['privacyScreenActive'] == true,
      touchInput: json['touchInput'] == true,
      touchTap: json['touchTap'] == true,
      mouseClick: json['mouseClick'] == true,
      extendedDisplay: json['extendedDisplay'] == true,
      lastAction: (json['lastAction'] ?? '').toString(),
      lastActionSeq: (json['lastActionSeq'] as num?)?.toInt() ?? 0,
      displays: displays,
      sessionVirtualDisplay: HostSessionVirtualDisplayDto.fromJson(
        json['sessionVirtualDisplay'],
      ),
    );
  }
}

/// Which control has keyboard focus on the host; protocol
/// `HostTextFocusPayload`, native event 6.
class HostTextFocus {
  const HostTextFocus({this.active = false, this.serial = 0, this.caret});

  static const none = HostTextFocus();

  /// An editable control has keyboard focus.
  final bool active;

  /// Moves whenever focus lands on another control.
  final int serial;

  /// The caret (or the field), normalized to the streamed display.
  final Rect? caret;

  static HostTextFocus? fromBytes(Uint8List bytes) {
    if (bytes.length < 20) return null;
    final data = ByteData.sublistView(bytes);
    return HostTextFocus(
      active: data.getUint8(0) != 0,
      serial: data.getUint16(2, Endian.little),
      caret: data.getUint8(1) != 0
          ? Rect.fromLTWH(
              data.getFloat32(4, Endian.little),
              data.getFloat32(8, Endian.little),
              data.getFloat32(12, Endian.little),
              data.getFloat32(16, Endian.little),
            )
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HostTextFocus &&
      other.active == active &&
      other.serial == serial &&
      other.caret == caret;

  @override
  int get hashCode => Object.hash(active, serial, caret);
}

/// Protocol `TouchPhase` order, offset by one on the wire.
enum TouchPhase { down, move, up, cancel, tap }

/// One finger in an `InputTouch` frame; [x] and [y] are normalized to the
/// streamed display.
class TouchContact {
  const TouchContact({
    required this.id,
    required this.phase,
    required this.x,
    required this.y,
  });

  static const maxContacts = 10;
  static const byteSize = 12;

  /// 0..9, stable while the finger stays down.
  final int id;
  final TouchPhase phase;
  final double x;
  final double y;
}

class SessionStatsSnapshot {
  const SessionStatsSnapshot({
    this.fps = 0,
    this.rttMs = 0,
    this.bitrateKbps = 0,
    this.packetLossPercent = 0.0,
    this.decodeTimeMs = 0.0,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.codecId = 0,
    this.colorFlags = 0,
    this.transportRoute = 0,
    this.relayLocation = '',
    this.signalProtocol,
    this.relayProtocol,
    this.receivedFrames = 0,
    this.droppedFrames = 0,
    this.firstFrameRendered = false,
    this.sessionActive = false,
  });

  final int fps;
  final int rttMs;
  final int bitrateKbps;
  final double packetLossPercent;
  final double decodeTimeMs;
  final int videoWidth;
  final int videoHeight;
  final int codecId;
  final int colorFlags;
  final int transportRoute;
  final String relayLocation;
  final String? signalProtocol;
  final String? relayProtocol;
  final int receivedFrames;
  final int droppedFrames;
  final bool firstFrameRendered;
  final bool sessionActive;

  SessionStatsSnapshot withTransport(String location, String? signal, String? relay) =>
      SessionStatsSnapshot(
        fps: fps,
        rttMs: rttMs,
        bitrateKbps: bitrateKbps,
        packetLossPercent: packetLossPercent,
        decodeTimeMs: decodeTimeMs,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
        codecId: codecId,
        colorFlags: colorFlags,
        transportRoute: transportRoute,
        relayLocation: location,
        signalProtocol: signal,
        relayProtocol: transportRoute == 4 ? relay : null,
        receivedFrames: receivedFrames,
        droppedFrames: droppedFrames,
        firstFrameRendered: firstFrameRendered,
        sessionActive: sessionActive,
      );

  String get routeLabel => switch (transportRoute) {
    1 => 'LAN',
    2 => 'IPv6',
    3 => 'P2P',
    4 => relayLocation.isNotEmpty ? 'Relay | $relayLocation' : 'Relay',
    _ => '--',
  };

  SessionStatsSnapshot withReadouts({
    required int fps,
    required int rttMs,
    required int bitrateKbps,
    required double packetLossPercent,
    required double decodeTimeMs,
  }) =>
      SessionStatsSnapshot(
        fps: fps,
        rttMs: rttMs,
        bitrateKbps: bitrateKbps,
        packetLossPercent: packetLossPercent,
        decodeTimeMs: decodeTimeMs,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
        codecId: codecId,
        colorFlags: colorFlags,
        transportRoute: transportRoute,
        relayLocation: relayLocation,
        signalProtocol: signalProtocol,
        relayProtocol: relayProtocol,
        receivedFrames: receivedFrames,
        droppedFrames: droppedFrames,
        firstFrameRendered: firstFrameRendered,
        sessionActive: sessionActive,
      );

  String get codecLabel => switch (codecId) {
    1 => 'H.264',
    2 => 'HEVC',
    3 => 'AV1',
    _ => '--',
  };

  bool get isHdr => (colorFlags & 0x01) != 0;
  bool get isYuv444 => (colorFlags & 0x02) != 0;
  bool get yuv420FallbackActive => (colorFlags & 0x100) != 0;
}

/// Holds on-screen readouts for [windowMs] and then shows the mean of the
/// samples taken in that window, so the numbers stay readable.
class SessionStatsAverager {
  SessionStatsAverager({this.windowMs = 2000});

  final int windowMs;
  final _clock = Stopwatch()..start();
  SessionStatsSnapshot? _held;
  int _windowStart = 0;
  int _count = 0;
  int _rttCount = 0;
  double _fps = 0;
  double _rtt = 0;
  double _bitrate = 0;
  double _loss = 0;
  double _decode = 0;

  void reset() {
    _held = null;
    _count = _rttCount = 0;
    _fps = _rtt = _bitrate = _loss = _decode = 0;
  }

  SessionStatsSnapshot add(SessionStatsSnapshot sample) {
    if (!sample.sessionActive) {
      reset();
      return sample;
    }
    ++_count;
    _fps += sample.fps;
    _bitrate += sample.bitrateKbps;
    _loss += sample.packetLossPercent;
    _decode += sample.decodeTimeMs;
    if (sample.rttMs > 0) {
      ++_rttCount;
      _rtt += sample.rttMs;
    }
    final now = _clock.elapsedMilliseconds;
    var held = _held;
    if (held == null || now - _windowStart >= windowMs) {
      held = sample.withReadouts(
        fps: (_fps / _count).round(),
        rttMs: _rttCount == 0 ? 0 : (_rtt / _rttCount).round(),
        bitrateKbps: (_bitrate / _count).round(),
        packetLossPercent: _loss / _count,
        decodeTimeMs: _decode / _count,
      );
      _held = held;
      _windowStart = now;
      _count = _rttCount = 0;
      _fps = _rtt = _bitrate = _loss = _decode = 0;
    }
    return sample.withReadouts(
      fps: held.fps,
      rttMs: held.rttMs,
      bitrateKbps: held.bitrateKbps,
      packetLossPercent: held.packetLossPercent,
      decodeTimeMs: held.decodeTimeMs,
    );
  }
}
