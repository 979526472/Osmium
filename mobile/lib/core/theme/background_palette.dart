import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

typedef BackgroundPalette = ({int? accentArgb, double brightness});

Future<BackgroundPalette> sampleBackground(ui.Image image) async {
  final scale = math.min(1.0, 160 / math.max(image.width, image.height));
  final width = math.max(1, (image.width * scale).round());
  final height = math.max(1, (image.height * scale).round());
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  ui.Image? sample;
  try {
    sample = await picture.toImage(width, height);
    final data = await sample.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) return (accentArgb: null, brightness: 0.5);
    return await compute(_analyze, (
      bytes: Uint8List.sublistView(data),
      width: width,
    ));
  } on Exception {
    return (accentArgb: null, brightness: 0.5);
  } finally {
    sample?.dispose();
    picture.dispose();
  }
}

class _HueGroup {
  int count = 0;
  int flat = 0;
  double weight = 0;
  double red = 0;
  double green = 0;
  double blue = 0;
  double saturation = 0;

  bool isFill(double share) =>
      share >= 0.65 ||
      share >= 0.35 && saturation < 0.22 * count ||
      share >= 0.45 && flat >= 0.35 * count ||
      share >= 0.30 && flat >= 0.55 * count;

  int accent() {
    final hsl = HSLColor.fromColor(
      ui.Color.fromARGB(
        255,
        (red / weight).round(),
        (green / weight).round(),
        (blue / weight).round(),
      ),
    );
    return hsl
        .withSaturation((hsl.saturation * 1.1 + 0.10).clamp(0.42, 0.82))
        .withLightness(hsl.lightness.clamp(0.38, 0.66))
        .toColor()
        .toARGB32();
  }
}

BackgroundPalette _analyze(({Uint8List bytes, int width}) sample) {
  final groups = List.generate(18, (_) => _HueGroup());
  final rgba = sample.bytes;
  final row = 4 * sample.width;
  var samples = 0;
  var brightness = 0.0;
  for (int i = 0; i < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    samples++;
    brightness += (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
    final hsl = HSLColor.fromColor(ui.Color.fromARGB(255, r, g, b));
    if (hsl.saturation < 0.10) continue;
    final group = groups[math.min(17, (hsl.hue / 20).floor())];
    final t = ((hsl.saturation - 0.1) / 0.4).clamp(0.0, 1.0);
    final quality = 1 - 0.65 * math.pow((2 * hsl.lightness - 1).abs(), 2.2);
    final weight = math.max(0.001, t * t * (3 - 2 * t) * quality);
    group.count++;
    group.saturation += hsl.saturation;
    group.weight += weight;
    group.red += r * weight;
    group.green += g * weight;
    group.blue += b * weight;
    var delta = 0, neighbors = 0;
    void compare(int other) {
      if (rgba[other + 3] < 128) return;
      delta +=
          (r - rgba[other]).abs() +
          (g - rgba[other + 1]).abs() +
          (b - rgba[other + 2]).abs();
      neighbors++;
    }

    if ((i + 4) % row != 0) compare(i + 4);
    if (i + row < rgba.length) compare(i + row);
    if (neighbors != 0 && delta <= 32 * neighbors) group.flat++;
  }

  final ranked = <({_HueGroup group, double share, bool fill, double score})>[];
  var fillShare = 0.0;
  for (final group in groups) {
    if (group.count < math.max(2, samples * 0.004)) continue;
    final share = group.count / samples;
    final fill = group.isFill(share);
    if (fill) fillShare += share;
    ranked.add((
      group: group,
      share: share,
      fill: fill,
      score: math.pow(share, 0.85) * group.weight / group.count,
    ));
  }
  final light = samples == 0 ? 0.5 : brightness / samples;
  if (ranked.isEmpty) return (accentArgb: null, brightness: light);
  ranked.sort((a, b) => b.score.compareTo(a.score));
  var best = ranked.first;
  if (best.fill && fillShare <= 0.85) {
    for (final candidate in ranked) {
      if (!candidate.fill &&
          candidate.share >= 0.03 &&
          candidate.score >= best.score * 0.30) {
        best = candidate;
        break;
      }
    }
  }
  return (accentArgb: best.group.accent(), brightness: light);
}
