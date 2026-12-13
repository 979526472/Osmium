import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

import 'package:osmium_mobile/core/theme/background_palette.dart';

class BackgroundPicture {
  const BackgroundPicture(this.image, this.palette);

  final ui.Image image;
  final BackgroundPalette palette;
}

class AppBackgroundStore {
  static const _maxBytes = 64 * 1024 * 1024;
  HttpClient? _client;

  static Uri? parseUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }

  Future<File> _target() async {
    final base = await getApplicationSupportDirectory();
    return File('${base.path}/app-background.img');
  }

  Future<BackgroundPicture?> restore() async {
    final target = await _target();
    if (!await target.exists()) return null;
    return _decode(target);
  }

  Future<void> remove() async {
    final target = await _target();
    if (await target.exists()) await target.delete();
  }

  Future<BackgroundPicture> importFile(File source) =>
      _replace(source.openRead());

  Future<BackgroundPicture> importUrl(String address) async {
    final uri = parseUrl(address);
    if (uri == null) throw const FormatException();
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    final deadline = Timer(
      const Duration(seconds: 30),
      () => client.close(force: true),
    );
    try {
      final request = await client.getUrl(uri);
      request.maxRedirects = 4;
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > _maxBytes) {
        throw const FormatException();
      }
      return await _replace(response);
    } finally {
      deadline.cancel();
      client.close(force: true);
      _client = null;
    }
  }

  void dispose() => _client?.close(force: true);

  Future<BackgroundPicture> _replace(Stream<List<int>> input) async {
    final target = await _target();
    await target.parent.create(recursive: true);
    final staging = File('${target.path}.pending');
    BackgroundPicture? next;
    try {
      final output = await staging.open(mode: FileMode.write);
      try {
        var length = 0;
        await for (final chunk in input) {
          length += chunk.length;
          if (length > _maxBytes) throw const FormatException();
          await output.writeFrom(chunk);
        }
        await output.flush();
      } finally {
        await output.close();
      }
      next = await _decode(staging);
      await staging.rename(target.path);
      return next;
    } catch (_) {
      next?.image.dispose();
      if (await staging.exists()) await staging.delete();
      rethrow;
    }
  }

  Future<BackgroundPicture> _decode(File file) async {
    final size = await file.length();
    if (size <= 0 || size > _maxBytes) throw const FormatException();
    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final w = descriptor.width, h = descriptor.height;
      final side = math.max(w, h);
      if (w <= 0 || h <= 0 || side > 32768 || w * h > 100000000) {
        throw const FormatException();
      }
      final scale = math.min(
        1.0,
        math.min(2880 / side, math.sqrt(4500000 / (w * h))),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (w * scale).round()),
        targetHeight: math.max(1, (h * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final palette = await sampleBackground(image);
      return BackgroundPicture(image, palette);
    } catch (_) {
      image?.dispose();
      rethrow;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
