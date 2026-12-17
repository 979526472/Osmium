import 'dart:math' as math;
import 'dart:ui';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';

/// Concrete resolution, refresh rate and physical size for a wireless
/// extended display, resolved from the phone screen and user preferences.
class ResolvedExtendedDisplaySpec {
  const ResolvedExtendedDisplaySpec({
    required this.width,
    required this.height,
    required this.refreshRate,
    required this.physicalWidthMm,
    required this.physicalHeightMm,
    required this.isPortrait,
  });

  final int width;
  final int height;
  final int refreshRate;
  final int physicalWidthMm;
  final int physicalHeightMm;
  final bool isPortrait;

  Map<String, dynamic> toSignalingSpec({String inviteId = ''}) => {
    'width': width,
    'height': height,
    'refreshRate': refreshRate,
    if (physicalWidthMm > 0) 'physicalWidthMm': physicalWidthMm,
    if (physicalHeightMm > 0) 'physicalHeightMm': physicalHeightMm,
    if (inviteId.isNotEmpty) 'inviteId': inviteId,
  };
}

/// Resolves the virtual display geometry the host should create.
ResolvedExtendedDisplaySpec resolveExtendedDisplaySpec({
  NativeDisplayMetrics? metrics,
  ExtendedDisplayScalePreset scalePreset = ExtendedDisplayScalePreset.native,
  ExtendedDisplayOrientation orientation =
      ExtendedDisplayOrientation.landscape,
  int maxFps = 0,
}) {
  var rawWidth = metrics != null && metrics.widthPx > 0 ? metrics.widthPx : 0;
  var rawHeight = metrics != null && metrics.heightPx > 0 ? metrics.heightPx : 0;
  var rawRefresh = metrics != null && metrics.refreshRate > 0
      ? metrics.refreshRate.round()
      : 0;
  var nativePortrait = metrics?.isPortrait ?? false;

  if (rawWidth <= 0 || rawHeight <= 0 || rawRefresh <= 0) {
    try {
      final views = PlatformDispatcher.instance.views;
      if (views.isNotEmpty) {
        final view = views.first;
        if (rawWidth <= 0 || rawHeight <= 0) {
          final phys = view.physicalSize;
          final w = phys.width.round();
          final h = phys.height.round();
          if (w > 0 && h > 0) {
            rawWidth = w;
            rawHeight = h;
            nativePortrait = h > w;
          }
        }
        if (rawRefresh <= 0) {
          final hz = view.display.refreshRate.round();
          if (hz > 0) rawRefresh = hz;
        }
      }
    } catch (_) {}
  }

  if (rawWidth <= 0 || rawHeight <= 0) {
    rawWidth = 1920;
    rawHeight = 1080;
    nativePortrait = false;
  }
  if (rawRefresh <= 0) rawRefresh = 60;

  final bool isPortrait = switch (orientation) {
    ExtendedDisplayOrientation.portrait => true,
    ExtendedDisplayOrientation.landscape => false,
    ExtendedDisplayOrientation.followDevice => nativePortrait,
  };

  var longSide = math.max(rawWidth, rawHeight).toDouble();
  var shortSide = math.min(rawWidth, rawHeight).toDouble();

  switch (scalePreset) {
    case ExtendedDisplayScalePreset.native:
      break;
    case ExtendedDisplayScalePreset.comfortable:
      if (longSide >= 2200) {
        longSide /= 1.5;
        shortSide /= 1.5;
      } else if (longSide >= 1800) {
        longSide /= 1.25;
        shortSide /= 1.25;
      }
      break;
    case ExtendedDisplayScalePreset.fhd1080p:
      if (longSide > 1920.0) {
        final factor = longSide / 1920.0;
        longSide /= factor;
        shortSide /= factor;
      }
      break;
    case ExtendedDisplayScalePreset.qhd1440p:
      if (longSide > 2560.0) {
        final factor = longSide / 2560.0;
        longSide /= factor;
        shortSide /= factor;
      }
      break;
  }

  final targetWidth = isPortrait ? shortSide : longSide;
  final targetHeight = isPortrait ? longSide : shortSide;
  final width = (targetWidth.round() & ~1)
      .clamp(320, OsmiumConstants.maxStreamWidth)
      .toInt();
  final height = (targetHeight.round() & ~1)
      .clamp(320, OsmiumConstants.maxStreamHeight)
      .toInt();

  var refreshRate = rawRefresh;
  if (maxFps > 0 && refreshRate > maxFps) refreshRate = maxFps;
  refreshRate = refreshRate.clamp(30, OsmiumConstants.maxStreamFps).toInt();

  var physicalWidthMm = metrics?.physicalWidthMm.round() ?? 0;
  var physicalHeightMm = metrics?.physicalHeightMm.round() ?? 0;
  if (metrics != null && metrics.isPortrait != isPortrait) {
    final swap = physicalWidthMm;
    physicalWidthMm = physicalHeightMm;
    physicalHeightMm = swap;
  }
  physicalWidthMm = physicalWidthMm.clamp(0, 1500).toInt();
  physicalHeightMm = physicalHeightMm.clamp(0, 1000).toInt();

  return ResolvedExtendedDisplaySpec(
    width: width,
    height: height,
    refreshRate: refreshRate,
    physicalWidthMm: physicalWidthMm,
    physicalHeightMm: physicalHeightMm,
    isPortrait: isPortrait,
  );
}
