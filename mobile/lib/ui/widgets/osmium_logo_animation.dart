import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';

class OsmiumLogoAnimation extends StatefulWidget {
  const OsmiumLogoAnimation({super.key, required this.size, this.onFinished});

  final double size;
  final VoidCallback? onFinished;

  @override
  State<OsmiumLogoAnimation> createState() => _OsmiumLogoAnimationState();
}

class _OsmiumLogoAnimationState extends State<OsmiumLogoAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress;
  _LaunchAtlas? _atlas;
  bool _started = false;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _progress = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(precacheImage(const AssetImage('assets/images/osmium_logo.png'), context));
    if ((defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS &&
            !isHarmonyOS) ||
        OsmiumMotion.reduced(context)) {
      _finished = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFinished?.call();
      });
    } else {
      unawaited(_play(DefaultAssetBundle.of(context)));
    }
  }

  Future<void> _play(AssetBundle bundle) async {
    final _LaunchAtlas atlas;
    try {
      atlas = await _LaunchAtlas.load(bundle);
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted) _finish();
      return;
    }
    if (!mounted) {
      atlas.image.dispose();
      return;
    }
    setState(() => _atlas = atlas);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    try {
      await _progress.forward().orCancel;
    } on TickerCanceled {
      return;
    }
    if (mounted) _finish();
  }

  void _finish() {
    final atlas = _atlas;
    setState(() {
      _atlas = null;
      _finished = true;
    });
    if (atlas != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => atlas.image.dispose(),
      );
    }
    widget.onFinished?.call();
  }

  @override
  void dispose() {
    _progress.dispose();
    _atlas?.image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.size,
    child: switch (_atlas) {
      final atlas? => RepaintBoundary(
        child: CustomPaint(
          painter: _LaunchAtlasPainter(atlas, _progress),
          willChange: true,
        ),
      ),
      null when _finished => Image.asset(
        'assets/images/osmium_logo.png',
        fit: BoxFit.contain,
        excludeFromSemantics: true,
      ),
      null => null,
    },
  );
}

typedef _LaunchFrame = ({Rect source, Rect normalizedBounds});

class _LaunchAtlas {
  const _LaunchAtlas(this.image, this.frames);

  final ui.Image image;
  final List<_LaunchFrame> frames;

  static Future<_LaunchAtlas> load(AssetBundle bundle) async {
    final layout = jsonDecode(
      await bundle.loadString(
        'assets/images/osmium_launch_frames.json',
        cache: false,
      ),
    ) as Map<String, dynamic>;
    final frameSize = (layout['frameSize'] as num).toDouble();
    final entries = (layout['frames'] as List<dynamic>).cast<List<dynamic>>();
    if (frameSize <= 0 || entries.isEmpty) {
      throw const FormatException('Invalid launch animation layout');
    }

    final frames = <_LaunchFrame>[];
    for (final entry in entries) {
      final [x, y, width, height, offsetX, offsetY] = entry
          .cast<num>()
          .map((value) => value.toDouble())
          .toList(growable: false);
      frames.add((
        source: Rect.fromLTWH(x, y, width, height),
        normalizedBounds: Rect.fromLTWH(
          offsetX / frameSize,
          offsetY / frameSize,
          width / frameSize,
          height / frameSize,
        ),
      ));
    }

    final data = await bundle.load('assets/images/osmium_launch_atlas.webp');
    final image = await decodeImageFromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    return _LaunchAtlas(image, frames);
  }
}

class _LaunchAtlasPainter extends CustomPainter {
  _LaunchAtlasPainter(this.atlas, this.progress) : super(repaint: progress);

  static final _paint = Paint()..filterQuality = FilterQuality.high;

  final _LaunchAtlas atlas;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    final frameCount = atlas.frames.length;
    final frameIndex = math.min(
      (progress.value * frameCount).floor(),
      frameCount - 1,
    );
    final frame = atlas.frames[frameIndex];
    final bounds = frame.normalizedBounds;
    final side = size.shortestSide;
    final origin = size.center(Offset.zero) - Offset(side / 2, side / 2);
    final destination = Rect.fromLTWH(
      origin.dx + bounds.left * side,
      origin.dy + bounds.top * side,
      bounds.width * side,
      bounds.height * side,
    );
    canvas.drawImageRect(atlas.image, frame.source, destination, _paint);
  }

  @override
  bool shouldRepaint(_LaunchAtlasPainter oldDelegate) =>
      oldDelegate.atlas != atlas || oldDelegate.progress != progress;
}
