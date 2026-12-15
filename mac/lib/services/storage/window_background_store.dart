import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

/// Dominant accent color and average luminance extracted from a window
/// background image, mirroring Windows `BackgroundPalette`.
class BackgroundPalette {
  const BackgroundPalette({required this.accent, required this.brightness});

  final ui.Color? accent;
  final double brightness;

  /// Analyzes premultiplied RGBA pixels (`[R, G, B, A]`, matching
  /// `ui.ImageByteFormat.rawRgba`) using the same 18-bucket hue/flatness
  /// scoring as the Windows desktop client.
  static BackgroundPalette analyzeRgba(Uint8List rgba, int width, int height) {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return const BackgroundPalette(accent: null, brightness: 0.5);
    }

    final groups = List<_HueGroup?>.filled(18, null);
    final stride = (math.max(width, height) + 159) ~/ 160;
    var samples = 0;
    var brightness = 0.0;

    for (var y = 0; y < height; y += stride) {
      for (var x = 0; x < width; x += stride) {
        final i = (y * width + x) * 4;
        final alpha = rgba[i + 3];
        if (alpha < 128) continue;

        final r = math.min(255, (rgba[i] * 255 + alpha ~/ 2) ~/ alpha);
        final g = math.min(255, (rgba[i + 1] * 255 + alpha ~/ 2) ~/ alpha);
        final b = math.min(255, (rgba[i + 2] * 255 + alpha ~/ 2) ~/ alpha);

        samples++;
        brightness += (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;

        final hsl = _rgbToHsl(r, g, b);
        if (hsl.saturation < 0.1) continue;

        final bucket = math.min(17, (hsl.hue / 20.0).floor());
        final group = groups[bucket] ??= _HueGroup();
        final t = ((hsl.saturation - 0.1) / 0.4).clamp(0.0, 1.0);
        final quality =
            1.0 - 0.65 * math.pow((2.0 * hsl.lightness - 1.0).abs(), 2.2);
        final weight = math.max(0.001, t * t * (3.0 - 2.0 * t) * quality);

        group.count++;
        group.weight += weight;
        group.red += r * weight;
        group.green += g * weight;
        group.blue += b * weight;
        group.saturation += hsl.saturation;

        var difference = 0;
        var neighbors = 0;
        void compare(int other) {
          if (rgba[other + 3] < 128) return;
          difference +=
              (rgba[i] - rgba[other]).abs() +
              (rgba[i + 1] - rgba[other + 1]).abs() +
              (rgba[i + 2] - rgba[other + 2]).abs();
          neighbors++;
        }

        if (x + stride < width) compare(i + stride * 4);
        if (y + stride < height) compare(i + stride * width * 4);
        if (neighbors > 0 && difference <= 32 * neighbors) group.flat++;
      }
    }

    final light = samples == 0 ? 0.5 : brightness / samples;
    final minSamples = math.max(2.0, samples * 0.004);
    final ranked = <({
      _HueGroup group,
      double share,
      bool fill,
      double score,
    })>[];

    for (final g in groups) {
      if (g == null || g.count < minSamples) continue;
      final share = g.count / samples;
      final fill = g.isFill(share);
      final score = math.pow(share, 0.85).toDouble() * g.weight / g.count;
      ranked.add((group: g, share: share, fill: fill, score: score));
    }

    if (ranked.isEmpty) {
      return BackgroundPalette(accent: null, brightness: light);
    }

    ranked.sort((a, b) => b.score.compareTo(a.score));
    var best = ranked.first;
    final fillShare = ranked
        .where((c) => c.fill)
        .fold<double>(0.0, (sum, c) => sum + c.share);
    if (best.fill && fillShare <= 0.85) {
      for (final candidate in ranked) {
        if (candidate.fill ||
            candidate.share < 0.03 ||
            candidate.score < best.score * 0.30) {
          continue;
        }
        best = candidate;
        break;
      }
    }

    return BackgroundPalette(accent: best.group.toAccent(), brightness: light);
  }
}

class _HueGroup {
  int count = 0;
  int flat = 0;
  double red = 0;
  double green = 0;
  double blue = 0;
  double weight = 0;
  double saturation = 0;

  bool isFill(double coverage) =>
      coverage >= 0.65 ||
      (coverage >= 0.35 && saturation < 0.22 * count) ||
      (coverage >= 0.45 && flat >= 0.35 * count) ||
      (coverage >= 0.30 && flat >= 0.55 * count);

  ui.Color toAccent() {
    final r = (red / weight).round().clamp(0, 255);
    final g = (green / weight).round().clamp(0, 255);
    final b = (blue / weight).round().clamp(0, 255);
    final hsl = _rgbToHsl(r, g, b);
    final hue = hsl.hue / 30.0;
    final sat = (hsl.saturation * 1.1 + 0.1).clamp(0.42, 0.82);
    final light = hsl.lightness.clamp(0.38, 0.66);

    int channel(double offset) {
      final k = (hue + offset) % 12.0;
      final wave = math.min(k - 3.0, 9.0 - k).clamp(-1.0, 1.0);
      return (255.0 * (light - sat * math.min(light, 1.0 - light) * wave))
          .round()
          .clamp(0, 255);
    }

    return ui.Color.fromARGB(255, channel(0), channel(8), channel(4));
  }
}

({double hue, double saturation, double lightness}) _rgbToHsl(
  int r,
  int g,
  int b,
) {
  final rf = r / 255.0;
  final gf = g / 255.0;
  final bf = b / 255.0;
  final maxC = math.max(rf, math.max(gf, bf));
  final minC = math.min(rf, math.min(gf, bf));
  final delta = maxC - minC;
  final lightness = (maxC + minC) / 2.0;

  double saturation = 0.0;
  if (delta > 0.0) {
    saturation = lightness <= 0.5
        ? delta / (maxC + minC)
        : delta / (2.0 - maxC - minC);
  }

  double hue = 0.0;
  if (delta > 0.0) {
    if (maxC == rf) {
      hue = 60.0 * (((gf - bf) / delta) % 6.0);
    } else if (maxC == gf) {
      hue = 60.0 * ((bf - rf) / delta + 2.0);
    } else {
      hue = 60.0 * ((rf - gf) / delta + 4.0);
    }
    if (hue < 0.0) hue += 360.0;
  }

  return (hue: hue, saturation: saturation, lightness: lightness);
}

class WindowBackground {
  const WindowBackground({
    required this.bytes,
    required this.palette,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final BackgroundPalette palette;
  final int width;
  final int height;
}

typedef BackgroundImageDecoder =
    Future<({int width, int height, BackgroundPalette palette})> Function(
      Uint8List bytes,
    );

/// Stores and validates the local copy of the main window background image
/// (`<appSupport>/window-background.img`), matching Windows `WindowBackgroundStore`.
class WindowBackgroundStore {
  WindowBackgroundStore({
    Future<Directory> Function()? baseDirectoryProvider,
    HttpClient Function()? httpClientFactory,
    BackgroundImageDecoder? decoder,
  }) : _baseDirectoryProvider =
           baseDirectoryProvider ?? getApplicationSupportDirectory,
       _httpClientFactory = httpClientFactory ?? HttpClient.new,
       _decoder = decoder ?? defaultDecodeAndAnalyze;

  static const int maxBytes = 64 * 1024 * 1024;
  static const int maxEdgePixels = 32768;
  static const int maxTotalPixels = 100000000;
  static const String _fileName = 'window-background.img';
  static const Duration _downloadTimeout = Duration(seconds: 30);

  final Future<Directory> Function() _baseDirectoryProvider;
  final HttpClient Function() _httpClientFactory;
  final BackgroundImageDecoder _decoder;

  static bool isImageAddress(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || !uri.isAbsolute) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    return uri.host.isNotEmpty && uri.userInfo.isEmpty;
  }

  Future<File> _targetFile() async {
    final base = await _baseDirectoryProvider();
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    return File('${base.path}${Platform.pathSeparator}$_fileName');
  }

  Future<bool> exists() async {
    try {
      final base = await _baseDirectoryProvider();
      return await File(
        '${base.path}${Platform.pathSeparator}$_fileName',
      ).exists();
    } catch (_) {
      return false;
    }
  }

  Future<WindowBackground?> load() async {
    final base = await _baseDirectoryProvider();
    final file = File('${base.path}${Platform.pathSeparator}$_fileName');
    if (!await file.exists()) return null;
    final stat = await file.stat();
    if (stat.size <= 0 || stat.size > maxBytes) {
      throw const FormatException('Background image exceeds allowed size');
    }
    final bytes = await file.readAsBytes();
    final info = await _decoder(bytes);
    return WindowBackground(
      bytes: bytes,
      palette: info.palette,
      width: info.width,
      height: info.height,
    );
  }

  Future<WindowBackground> importFromFile(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw const FileSystemException('Background image file not found');
    }
    final stat = await source.stat();
    if (stat.size <= 0 || stat.size > maxBytes) {
      throw const FormatException('Background image exceeds allowed size');
    }
    final bytes = await source.readAsBytes();
    return _validateAndSave(bytes);
  }

  Future<WindowBackground> importFromUrl(
    String url, {
    HttpClient Function()? createClient,
  }) async {
    if (!isImageAddress(url)) {
      throw const FormatException('Invalid image URL');
    }
    final uri = Uri.parse(url.trim());
    final client = (createClient ?? _httpClientFactory)();
    client.connectionTimeout = _downloadTimeout;
    try {
      final request = await client.getUrl(uri).timeout(_downloadTimeout);
      request.followRedirects = true;
      request.maxRedirects = 4;
      final response = await request.close().timeout(_downloadTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      if (response.contentLength > maxBytes) {
        throw const FormatException('Background image exceeds allowed size');
      }
      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in response.timeout(_downloadTimeout)) {
        total += chunk.length;
        if (total > maxBytes) {
          throw const FormatException('Background image exceeds allowed size');
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) {
        throw const FormatException('Empty image response');
      }
      return await _validateAndSave(bytes);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> remove() async {
    final base = await _baseDirectoryProvider();
    final file = File('${base.path}${Platform.pathSeparator}$_fileName');
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<WindowBackground> _validateAndSave(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Background image exceeds allowed size');
    }
    final info = await _decoder(bytes);
    final target = await _targetFile();
    final staging = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await staging.writeAsBytes(bytes, flush: true);
      if (await target.exists()) {
        await target.delete();
      }
      await staging.rename(target.path);
    } finally {
      if (await staging.exists()) {
        try {
          await staging.delete();
        } catch (_) {}
      }
    }
    return WindowBackground(
      bytes: bytes,
      palette: info.palette,
      width: info.width,
      height: info.height,
    );
  }

  static Future<({int width, int height, BackgroundPalette palette})>
  defaultDecodeAndAnalyze(Uint8List bytes) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.FrameInfo? frame;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 ||
          height <= 0 ||
          math.max(width, height) > maxEdgePixels ||
          width * height > maxTotalPixels) {
        throw const FormatException('Image dimensions out of bounds');
      }

      // Downsample for fast palette analysis; analyzeRgba already samples ~160px.
      final maxDim = math.max(width, height);
      final sampleScale = maxDim > 320 ? 320.0 / maxDim : 1.0;
      final targetW = math.max(1, (width * sampleScale).round());
      final targetH = math.max(1, (height * sampleScale).round());

      codec = await descriptor.instantiateCodec(
        targetWidth: targetW,
        targetHeight: targetH,
      );
      frame = await codec.getNextFrame();
      final image = frame.image;
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) {
        throw const FormatException('Unable to extract RGBA pixels');
      }
      final palette = BackgroundPalette.analyzeRgba(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
        image.width,
        image.height,
      );
      return (width: width, height: height, palette: palette);
    } finally {
      frame?.image.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}
