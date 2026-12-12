import 'dart:io' show Platform;

import '../../core/constants/osmium_constants.dart';
import '../../core/models/osmium_settings.dart';

/// Host-side capture and encode limits handed to AppleHost, the macOS
/// counterpart of the Windows `OsmiumHostConfig`.
class HostCaptureConfig {
  const HostCaptureConfig({
    this.displayIndex = 0,
    this.x11Monitor = '',
    this.macDisplayId,
    this.maxWidth = 0,
    this.maxHeight = 0,
    this.maxFps = 0,
    this.maxBitrateKbps = 0,
    this.codec = 0,
    this.encoder = 0,
    this.udpVideoMtu = 0,
    this.fixedFrameRate = false,
    this.allowPrivacyScreen = false,
    this.privacyWallpaperPath,
  });

  /// Index into the host's display order: primary first, then left to right.
  final int displayIndex;
  final String x11Monitor;
  final int? macDisplayId;

  /// 0 keeps the native size.
  final int maxWidth;
  final int maxHeight;

  /// 0 leaves the controller's request unlimited by the host.
  final int maxFps;
  final int maxBitrateKbps;

  /// Wire `VideoCodecId` (1 H.264, 2 HEVC) or 0 for auto.
  final int codec;

  /// [HostEncoderMode] index.
  final int encoder;

  /// Maximum direct-video IP packet size, or 0 for the protocol default.
  final int udpVideoMtu;
  static const minUdpVideoMtu = 1000;
  static const maxUdpVideoMtu = 1280;
  final bool fixedFrameRate;
  final bool allowPrivacyScreen;
  final String? privacyWallpaperPath;

  static const fpsOptions = OsmiumConstants.fpsPresets;
  static const resolutionOptions = <(int, int, String)>[
    (7680, 4320, '8K'),
    (5120, 2880, '5K'),
    (3840, 2160, '4K'),
    (3440, 1440, 'UWQHD'),
    (2560, 1440, '2K'),
    (1920, 1080, '1080p'),
    (1280, 720, '720p'),
  ];
  static const minBitrateKbps = 2000;
  static const maxBitrateKbps_ = 500000;

  /// VideoToolbox encodes H.264 and HEVC; AV1 is decode-only on Apple
  /// silicon, so an AV1 preference falls back to auto.
  static int codecId(VideoCodecPref pref) => switch (pref) {
    VideoCodecPref.h264 => 1,
    VideoCodecPref.hevc => 2,
    _ => 0,
  };

  factory HostCaptureConfig.fromSettings(
    OsmiumSettings s, {
    required bool viewOnly,
    int? macDisplayId,
    String? privacyWallpaperPath,
  }) {
    final limit = s.hostLimitVideoRates;
    final allowPrivacy =
        s.hostAllowPrivacyScreen && s.hostAllowInputControl && !viewOnly;
    return HostCaptureConfig(
      displayIndex: s.hostDisplayIndex < 0 ? 0 : s.hostDisplayIndex,
      x11Monitor: s.hostX11Monitor,
      macDisplayId: macDisplayId,
      maxWidth: s.hostMaxHeight > 0 ? s.hostMaxWidth : 0,
      maxHeight: s.hostMaxWidth > 0 ? s.hostMaxHeight : 0,
      maxFps: limit ? s.hostMaxFps.clamp(10, fpsOptions.last) : 0,
      maxBitrateKbps: limit
          ? s.hostMaxBitrateKbps.clamp(minBitrateKbps, maxBitrateKbps_)
          : 0,
      codec: codecId(s.hostCodec),
      encoder: Platform.isLinux
          ? HostEncoderMode.software.index
          : s.hostEncoderMode.index,
      udpVideoMtu: s.udpVideoMtu == 0
          ? 0
          : s.udpVideoMtu.clamp(minUdpVideoMtu, maxUdpVideoMtu),
      fixedFrameRate: s.hostFixedFrameRate,
      allowPrivacyScreen: allowPrivacy,
      privacyWallpaperPath: allowPrivacy && s.hostUsePrivacyWallpaper
          ? privacyWallpaperPath
          : null,
    );
  }
}

/// Windows `_pendingHostRefreshTempCode`: a session verified by code (not by
/// the same account) consumes the temporary code unless it is manual-only.
bool refreshesCodeAfterSession(
  AccessCodeRefreshPolicy policy, {
  required bool sameAccount,
}) => !sameAccount && policy != AccessCodeRefreshPolicy.manualOnly;
