import 'dart:typed_data';
import 'dart:ui' show Rect;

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
  });

  final int index;
  final int width;
  final int height;
  final int refreshRate;
  final bool isPrimary;
  final String name;
  final String deviceName;
  final String? displayKey;

  factory HostDisplayDto.fromJson(Map<String, dynamic> json) {
    return HostDisplayDto(
      index: (json['index'] as num?)?.toInt() ?? 0,
      width: (json['width'] as num?)?.toInt() ?? 1920,
      height: (json['height'] as num?)?.toInt() ?? 1080,
      refreshRate: (json['refreshRate'] as num?)?.toInt() ?? 60,
      isPrimary: json['isPrimary'] == true,
      name: (json['name'] ?? '').toString(),
      deviceName: (json['deviceName'] ?? '').toString(),
      displayKey: json['displayKey'] as String?,
    );
  }
}

enum HostDisplaySetting {
  scale(1),
  refreshRate(2),
  hdr(3),
  orientation(4);

  const HostDisplaySetting(this.wireValue);
  final int wireValue;
}

class HostSystemDisplayDto {
  const HostSystemDisplayDto({
    this.index = -1,
    this.token = 0,
    this.scale = 0,
    this.refreshRate = 0,
    this.orientation = -1,
    this.hdrSupported = false,
    this.hdrEnabled = false,
    this.scales = const [],
    this.refreshRates = const [],
    this.orientations = const [],
  });

  final int index;
  final int token;
  final int scale;
  final int refreshRate;
  final int orientation;
  final bool hdrSupported;
  final bool hdrEnabled;
  final List<int> scales;
  final List<int> refreshRates;
  final List<int> orientations;

  bool get isValid => token != 0 && index >= 0;

  bool get hasAnySetting =>
      scales.isNotEmpty ||
      refreshRates.isNotEmpty ||
      orientations.length > 1 ||
      hdrSupported;

  /// Maps Windows DMDO_* orientation values (0..3) to clockwise quarter turns
  /// (0 = default, 1 = 90° CW, 2 = 180°, 3 = 90° CCW), matching the Windows client.
  static int clockwiseQuarterTurns(int dmdoOrientation) =>
      (4 - (dmdoOrientation & 3)) & 3;

  static HostSystemDisplayDto? fromEnvelopeJson(Map<String, dynamic> json) {
    final inner = json['systemDisplay'];
    if (inner is Map<String, dynamic>) {
      return fromJson(inner);
    }
    return fromJson(json);
  }

  static HostSystemDisplayDto? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final token = (raw['token'] as num?)?.toInt() ?? 0;
    final index = (raw['index'] as num?)?.toInt() ?? -1;
    if (token == 0 || index < 0) return null;

    List<int> parsePositiveList(dynamic value) {
      if (value is! List) return const [];
      final unique = <int>{};
      for (final item in value) {
        final n = (item as num?)?.toInt();
        if (n != null && n > 0) unique.add(n);
      }
      return unique.toList(growable: false);
    }

    List<int> parseOrientations(dynamic value) {
      if (value is! List) return const [];
      final unique = <int>{};
      for (final item in value) {
        final n = (item as num?)?.toInt();
        if (n != null && n >= 0 && n <= 3) unique.add(n);
      }
      return unique.toList(growable: false);
    }

    return HostSystemDisplayDto(
      index: index,
      token: token,
      scale: (raw['scale'] as num?)?.toInt() ?? 0,
      refreshRate: (raw['refreshRate'] as num?)?.toInt() ?? 0,
      orientation: (raw['orientation'] as num?)?.toInt() ?? -1,
      hdrSupported: raw['hdrSupported'] == true,
      hdrEnabled: raw['hdrEnabled'] == true,
      scales: parsePositiveList(raw['scales']),
      refreshRates: parsePositiveList(raw['refreshRates']),
      orientations: parseOrientations(raw['orientations']),
    );
  }

  static bool _listEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is HostSystemDisplayDto &&
      other.index == index &&
      other.token == token &&
      other.scale == scale &&
      other.refreshRate == refreshRate &&
      other.orientation == orientation &&
      other.hdrSupported == hdrSupported &&
      other.hdrEnabled == hdrEnabled &&
      _listEquals(other.scales, scales) &&
      _listEquals(other.refreshRates, refreshRates) &&
      _listEquals(other.orientations, orientations);

  @override
  int get hashCode => Object.hash(
        index,
        token,
        scale,
        refreshRate,
        orientation,
        hdrSupported,
        hdrEnabled,
        Object.hashAll(scales),
        Object.hashAll(refreshRates),
        Object.hashAll(orientations),
      );
}

enum HostMicMode { unknown, unavailable, virtualInput, playback }

enum SmartMouseMode { absolute, confined, relative }

enum SmartMouseVisibility { unknown, visible, hidden }

class HostSmartMouseStatusDto {
  const HostSmartMouseStatusDto({
    required this.sequence,
    this.displayIndex = -1,
    this.mode = SmartMouseMode.absolute,
    this.visibility = SmartMouseVisibility.unknown,
    this.x,
    this.y,
  });

  final int sequence;
  final int displayIndex;
  final SmartMouseMode mode;
  final SmartMouseVisibility visibility;
  final double? x;
  final double? y;

  static HostSmartMouseStatusDto? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final modeIndex = (raw['mode'] as num?)?.toInt();
    final visibilityIndex = (raw['visibility'] as num?)?.toInt();
    if (modeIndex == null ||
        modeIndex < 0 ||
        modeIndex >= SmartMouseMode.values.length ||
        visibilityIndex == null ||
        visibilityIndex < 0 ||
        visibilityIndex >= SmartMouseVisibility.values.length) {
      return null;
    }
    return HostSmartMouseStatusDto(
      sequence: (raw['sequence'] as num?)?.toInt() ?? 0,
      displayIndex: (raw['displayIndex'] as num?)?.toInt() ?? -1,
      mode: SmartMouseMode.values[modeIndex],
      visibility: SmartMouseVisibility.values[visibilityIndex],
      x: (raw['x'] as num?)?.toDouble(),
      y: (raw['y'] as num?)?.toDouble(),
    );
  }
}

enum SessionVirtualDisplayResult {
  none(0),
  created(1),
  removed(2),
  invalidMode(3),
  driverUnavailable(4),
  failed(5),
  restricted(6);

  const SessionVirtualDisplayResult(this.wireValue);
  final int wireValue;

  static SessionVirtualDisplayResult fromWire(int? value) => switch (value) {
    1 => SessionVirtualDisplayResult.created,
    2 => SessionVirtualDisplayResult.removed,
    3 => SessionVirtualDisplayResult.invalidMode,
    4 => SessionVirtualDisplayResult.driverUnavailable,
    5 => SessionVirtualDisplayResult.failed,
    6 => SessionVirtualDisplayResult.restricted,
    _ => SessionVirtualDisplayResult.none,
  };
}

class HostSessionVirtualDisplayDto {
  const HostSessionVirtualDisplayDto({
    this.ready = false,
    this.requestId = 0,
    this.result = SessionVirtualDisplayResult.none,
    this.index = -1,
    this.width = 0,
    this.height = 0,
    this.refreshRate = 0,
    this.streamFailed = false,
  });

  final bool ready;
  final int requestId;
  final SessionVirtualDisplayResult result;
  final int index;
  final int width;
  final int height;
  final int refreshRate;
  final bool streamFailed;

  bool get exists => width > 0 && height > 0;

  static bool isValidMode(int width, int height, int refreshRate) {
    final shorter = width < height ? width : height;
    final longer = width > height ? width : height;
    return shorter >= 320 &&
        shorter <= 2160 &&
        longer <= 3840 &&
        width.isEven &&
        height.isEven &&
        refreshRate >= 30 &&
        refreshRate <= 240;
  }

  static HostSessionVirtualDisplayDto? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    return HostSessionVirtualDisplayDto(
      ready: raw['ready'] == true,
      requestId: (raw['requestId'] as num?)?.toInt() ?? 0,
      result: SessionVirtualDisplayResult.fromWire(
        (raw['result'] as num?)?.toInt(),
      ),
      index: (raw['index'] as num?)?.toInt() ?? -1,
      width: (raw['width'] as num?)?.toInt() ?? 0,
      height: (raw['height'] as num?)?.toInt() ?? 0,
      refreshRate: (raw['refreshRate'] as num?)?.toInt() ?? 0,
      streamFailed: raw['streamFailed'] == true,
    );
  }
}

class HostSessionStatusDto {
  const HostSessionStatusDto({
    this.platform = '',
    this.inputAllowed = true,
    this.activeDisplayIndex = 0,
    this.nativeWidth = 1920,
    this.nativeHeight = 1080,
    this.streamWidth = 1920,
    this.streamHeight = 1080,
    this.fps = 60,
    this.windowsFpsLimit,
    this.transportRoute = 0,
    this.hostHdrEnabled = false,
    this.hdr = false,
    this.yuv444 = false,
    this.mouseMode = 0,
    this.smartMouse,
    this.systemDisplay,
    this.sessionVirtualDisplay,
    this.virtualSpeakerActive = false,
    this.speakerMuteSupported = false,
    this.virtualMicActive = false,
    this.micMode = HostMicMode.unknown,
    this.screenLocked = false,
    this.secureDesktopActive = false,
    this.lockPinSupported = false,
    this.lockPinReadyAt = 0,
    this.allowPrivacyScreen = false,
    this.privacyScreenActive = false,
    this.extendedDisplay = false,
    this.touchInput = false,
    this.lastAction = '',
    this.lastActionSeq = 0,
    this.displays = const [],
  });

  final String platform;
  final bool inputAllowed;
  final int activeDisplayIndex;
  final int nativeWidth;
  final int nativeHeight;
  final int streamWidth;
  final int streamHeight;
  final int fps;
  final ({int requested, int max})? windowsFpsLimit;
  final int transportRoute;
  final bool hostHdrEnabled;
  final bool hdr;
  final bool yuv444;
  final int mouseMode;
  final HostSmartMouseStatusDto? smartMouse;
  final HostSystemDisplayDto? systemDisplay;
  final HostSessionVirtualDisplayDto? sessionVirtualDisplay;
  bool get isViewingSessionVirtualDisplay =>
      sessionVirtualDisplay != null &&
      sessionVirtualDisplay!.index >= 0 &&
      sessionVirtualDisplay!.index == activeDisplayIndex;
  final bool virtualSpeakerActive;
  final bool speakerMuteSupported;
  final bool virtualMicActive;
  final HostMicMode micMode;
  bool get supportsVirtualMic => micMode == HostMicMode.virtualInput;
  bool get supportsMic => micMode != HostMicMode.unavailable;
  bool get supportsSpeakerToggle =>
      platform == 'windows' || speakerMuteSupported || virtualSpeakerActive;
  final bool screenLocked;
  final bool secureDesktopActive;
  final bool lockPinSupported;
  final int lockPinReadyAt;
  bool get requiresSecureDesktopInput => screenLocked || secureDesktopActive;
  final bool allowPrivacyScreen;
  final bool privacyScreenActive;
  final bool extendedDisplay;

  /// The host injects Windows touch input (protocol `InputTouch`); older
  /// hosts only take mouse events.
  final bool touchInput;
  final String lastAction;
  final int lastActionSeq;
  final List<HostDisplayDto> displays;

  factory HostSessionStatusDto.fromJson(Map<String, dynamic> json) {
    final rawDisplays = json['displays'];
    final displays = <HostDisplayDto>[];
    if (rawDisplays is List) {
      for (final item in rawDisplays) {
        if (item is Map<String, dynamic>) {
          displays.add(HostDisplayDto.fromJson(item));
        }
      }
    }
    final sessionVirtualDisplay = HostSessionVirtualDisplayDto.fromJson(
      json['sessionVirtualDisplay'],
    );
    if (sessionVirtualDisplay != null &&
        sessionVirtualDisplay.index >= 0 &&
        sessionVirtualDisplay.exists &&
        !displays.any((d) => d.index == sessionVirtualDisplay.index)) {
      displays.add(
        HostDisplayDto(
          index: sessionVirtualDisplay.index,
          width: sessionVirtualDisplay.width,
          height: sessionVirtualDisplay.height,
          refreshRate: sessionVirtualDisplay.refreshRate,
          isPrimary: false,
          name: '',
          deviceName: '',
        ),
      );
    }
    return HostSessionStatusDto(
      // Windows sends no platform field. An initial, unreported status stays unknown.
      platform: (json['platform'] ?? 'windows').toString(),
      inputAllowed: json['inputAllowed'] != false &&
          switch (json['keyboard']) {
            {'inputAllowed': false} => false,
            _ => true,
          },
      activeDisplayIndex: (json['activeDisplayIndex'] as num?)?.toInt() ?? 0,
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
      hostHdrEnabled: json['hostHdrEnabled'] == true,
      hdr: json['hdr'] == true,
      yuv444: json['yuv444'] == true,
      mouseMode: (json['mouseMode'] as num?)?.toInt() ?? 0,
      smartMouse: HostSmartMouseStatusDto.fromJson(json['smartMouse']),
      systemDisplay: HostSystemDisplayDto.fromJson(json['systemDisplay']),
      sessionVirtualDisplay: sessionVirtualDisplay,
      virtualSpeakerActive: json['virtualSpeakerActive'] == true,
      speakerMuteSupported: json['speakerMuteSupported'] == true,
      virtualMicActive: json['virtualMicActive'] == true,
      // A missing playback flag alone doesn't identify a Windows virtual mic.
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
      extendedDisplay: json['extendedDisplay'] == true,
      touchInput: json['touchInput'] == true,
      lastAction: (json['lastAction'] ?? '').toString(),
      lastActionSeq: (json['lastActionSeq'] as num?)?.toInt() ?? 0,
      displays: displays,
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
enum TouchPhase { down, move, up, cancel }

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
  final int receivedFrames;
  final int droppedFrames;
  final bool firstFrameRendered;
  final bool sessionActive;

  SessionStatsSnapshot withRelayLocation(String location) =>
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
        receivedFrames: receivedFrames,
        droppedFrames: droppedFrames,
        firstFrameRendered: firstFrameRendered,
        sessionActive: sessionActive,
      );

  String get routeLabel => switch (transportRoute) {
    1 => 'LAN',
    2 => 'IPv6',
    3 => 'P2P',
    4 => relayLocation.isNotEmpty ? 'Relay · $relayLocation' : 'Relay',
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
