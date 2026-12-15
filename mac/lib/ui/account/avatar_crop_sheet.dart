import '../../core/strings.dart';
import '../widgets/osmium_card.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:macos_ui/macos_ui.dart';

import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_dialogs.dart';

/// Opens a desktop sheet to crop an avatar image before compression & upload.
/// Returns cropped 256x256 PNG bytes, or `null` when cancelled.
Future<Uint8List?> showAvatarCropSheet(
  BuildContext context, {
  required Uint8List imageBytes,
}) {
  return showMacosSheet<Uint8List>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _AvatarCropSheet(imageBytes: imageBytes),
  );
}

class _AvatarCropSheet extends StatefulWidget {
  const _AvatarCropSheet({required this.imageBytes});

  final Uint8List imageBytes;

  @override
  State<_AvatarCropSheet> createState() => _AvatarCropSheetState();
}

class _AvatarCropSheetState extends State<_AvatarCropSheet> {
  static const double _viewportSize = 320.0;
  static const double _cropSide = 240.0;
  static const double _minZoom = 1.0;
  static const double _maxZoom = 5.0;
  static const int _maxDecodeDimension = 2048;
  static const int _exportSize = 256;

  ui.Image? _image;
  bool _loading = true;
  bool _decodeFailed = false;
  bool _exporting = false;
  bool _interacting = false;

  int _quarterTurns = 0;
  double _zoom = 1.0;
  Offset _offset = Offset.zero;

  double _gestureStartZoom = 1.0;
  Offset _gestureStartOffset = Offset.zero;
  Offset _gestureStartFocal = Offset.zero;
  Offset _lastDoubleTapLocal = const Offset(
    _viewportSize / 2,
    _viewportSize / 2,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_decodeSourceImage());
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _decodeSourceImage() async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(widget.imageBytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final int srcW = descriptor.width;
      final int srcH = descriptor.height;
      if (srcW <= 0 || srcH <= 0) {
        if (mounted) {
          setState(() {
            _loading = false;
            _decodeFailed = true;
          });
        }
        return;
      }

      int? targetWidth;
      int? targetHeight;
      if (math.max(srcW, srcH) > _maxDecodeDimension) {
        if (srcW >= srcH) {
          targetWidth = _maxDecodeDimension;
        } else {
          targetHeight = _maxDecodeDimension;
        }
      }

      codec = await descriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _image = frame.image;
        _loading = false;
        _decodeFailed = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _decodeFailed = true;
        });
      }
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  double get _rotatedWidth {
    final img = _image;
    if (img == null) return 1.0;
    return (_quarterTurns % 2 == 0 ? img.width : img.height).toDouble();
  }

  double get _rotatedHeight {
    final img = _image;
    if (img == null) return 1.0;
    return (_quarterTurns % 2 == 0 ? img.height : img.width).toDouble();
  }

  double get _baseScale {
    final rw = _rotatedWidth;
    final rh = _rotatedHeight;
    if (rw <= 0 || rh <= 0) return 1.0;
    return math.max(_cropSide / rw, _cropSide / rh);
  }

  Offset _clampOffset(Offset candidate, double zoom) {
    final totalScale = _baseScale * zoom;
    final dispW = _rotatedWidth * totalScale;
    final dispH = _rotatedHeight * totalScale;
    final maxDx = math.max(0.0, (dispW - _cropSide) / 2.0);
    final maxDy = math.max(0.0, (dispH - _cropSide) / 2.0);
    return Offset(
      candidate.dx.clamp(-maxDx, maxDx),
      candidate.dy.clamp(-maxDy, maxDy),
    );
  }

  void _zoomAroundViewportPoint(double nextZoom, Offset localPoint) {
    if (_image == null || _exporting) return;
    final clampedZoom = nextZoom.clamp(_minZoom, _maxZoom);
    if ((clampedZoom - _zoom).abs() < 0.0005) return;
    const center = Offset(_viewportSize / 2.0, _viewportSize / 2.0);
    final ratio = clampedZoom / _zoom;
    final f = localPoint - center;
    final rawOffset = f - (f - _offset) * ratio;
    setState(() {
      _zoom = clampedZoom;
      _offset = _clampOffset(rawOffset, clampedZoom);
    });
  }

  void _handleScaleStart(ScaleStartDetails details) {
    if (_image == null || _exporting) return;
    _gestureStartZoom = _zoom;
    _gestureStartOffset = _offset;
    _gestureStartFocal = details.localFocalPoint;
    if (!_interacting) {
      setState(() => _interacting = true);
    }
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (_image == null || _exporting) return;
    const center = Offset(_viewportSize / 2.0, _viewportSize / 2.0);
    final newZoom = (_gestureStartZoom * details.scale).clamp(
      _minZoom,
      _maxZoom,
    );
    final ratio = newZoom / _gestureStartZoom;
    final f0 = _gestureStartFocal - center;
    final f1 = details.localFocalPoint - center;
    final rawOffset = f1 - (f0 - _gestureStartOffset) * ratio;
    setState(() {
      _zoom = newZoom;
      _offset = _clampOffset(rawOffset, newZoom);
    });
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    if (_interacting) {
      setState(() => _interacting = false);
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _image == null || _exporting) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0) return;
    final factor = dy < 0 ? 1.10 : 1.0 / 1.10;
    _zoomAroundViewportPoint(_zoom * factor, event.localPosition);
  }

  void _handleDoubleTap() {
    if (_image == null || _exporting) return;
    if (_zoom > 1.05) {
      setState(() {
        _zoom = 1.0;
        _offset = Offset.zero;
      });
    } else {
      _zoomAroundViewportPoint(2.2, _lastDoubleTapLocal);
    }
  }

  void _rotateClockwise() {
    if (_image == null || _exporting) return;
    setState(() {
      _quarterTurns = (_quarterTurns + 1) % 4;
      _offset = _clampOffset(Offset(-_offset.dy, _offset.dx), _zoom);
    });
  }

  void _reset() {
    if (_image == null || _exporting) return;
    setState(() {
      _quarterTurns = 0;
      _zoom = 1.0;
      _offset = Offset.zero;
    });
  }

  Future<void> _confirmAndExport() async {
    final img = _image;
    if (img == null || _exporting) return;
    setState(() => _exporting = true);
    ui.Image? cropped;
    try {
      const double outSize = _exportSize * 1.0;
      const double exportFactor = outSize / _cropSide;
      final double totalScale = _baseScale * _zoom * exportFactor;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(
        recorder,
        const Rect.fromLTWH(0, 0, outSize, outSize),
      );
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, outSize, outSize),
        Paint()..color = const Color(0xFFFFFFFF),
      );
      canvas.translate(
        outSize / 2.0 + _offset.dx * exportFactor,
        outSize / 2.0 + _offset.dy * exportFactor,
      );
      canvas.rotate(_quarterTurns * math.pi / 2.0);
      canvas.scale(totalScale);
      canvas.drawImage(
        img,
        Offset(-img.width / 2.0, -img.height / 2.0),
        Paint()
          ..filterQuality = FilterQuality.high
          ..isAntiAlias = true,
      );

      final picture = recorder.endRecording();
      cropped = await picture.toImage(_exportSize, _exportSize);
      picture.dispose();
      final byteData = await cropped.toByteData(format: ui.ImageByteFormat.png);
      if (!mounted) return;
      final bytes = byteData?.buffer.asUint8List();
      if (bytes == null || bytes.isEmpty) {
        setState(() => _exporting = false);
        return;
      }
      Navigator.of(context).pop<Uint8List>(bytes);
    } catch (_) {
      if (mounted) setState(() => _exporting = false);
    } finally {
      cropped?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool canInteract = !_loading && !_decodeFailed && _image != null;
    final secondaryText = OsmiumMacTheme.secondaryText(context);
    final accent = OsmiumMacTheme.brand(context);

    return OsmiumSheet(
      title: context.l10n.cropAvatar,
      width: 400,
      maxHeight: 580,
      actions: [
        OsmiumButton(
          controlSize: ControlSize.large,
          secondary: true,
          onPressed: _exporting ? null : () => Navigator.of(context).pop(),
          child: OsmiumText(context.l10n.actionCancel),
        ),
        OsmiumButton(
          controlSize: ControlSize.large,
          onPressed: canInteract && !_exporting ? _confirmAndExport : null,
          child: OsmiumText(_exporting ? context.l10n.working : context.l10n.confirmUpload),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: _viewportSize,
              height: _viewportSize,
              decoration: BoxDecoration(
                color: const Color(0xFF0F1218),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: _loading
                  ? const Center(child: CupertinoActivityIndicator(radius: 12))
                  : (_decodeFailed || _image == null)
                  ? Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 24),
                        child: OsmiumText(
                          context.l10n.couldNotReadImageChooseADifferentImage,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xCCFFFFFF),
                          ),
                        ),
                      ),
                    )
                  : MouseRegion(
                      cursor: _interacting
                          ? SystemMouseCursors.grabbing
                          : SystemMouseCursors.grab,
                      child: Listener(
                        onPointerSignal: _handlePointerSignal,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onDoubleTapDown: (d) =>
                              _lastDoubleTapLocal = d.localPosition,
                          onDoubleTap: _handleDoubleTap,
                          onScaleStart: _handleScaleStart,
                          onScaleUpdate: _handleScaleUpdate,
                          onScaleEnd: _handleScaleEnd,
                          child: CustomPaint(
                            size: const Size(_viewportSize, _viewportSize),
                            painter: _DesktopAvatarCropPainter(
                              image: _image!,
                              cropSide: _cropSide,
                              baseScale: _baseScale,
                              zoom: _zoom,
                              offset: _offset,
                              quarterTurns: _quarterTurns,
                              showGrid: _interacting,
                              accentColor: accent,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Icon(CupertinoIcons.minus, size: 15, color: secondaryText),
              const SizedBox(width: 8),
              Expanded(
                child: MacosSlider(
                  min: _minZoom,
                  max: _maxZoom,
                  value: _zoom.clamp(_minZoom, _maxZoom),
                  semanticLabel: context.l10n.avatarZoom,
                  onChanged: (v) {
                    if (!canInteract || _exporting) return;
                    _zoomAroundViewportPoint(
                      v,
                      const Offset(_viewportSize / 2.0, _viewportSize / 2.0),
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              Icon(CupertinoIcons.add, size: 15, color: secondaryText),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OsmiumText(
                  context.l10n.dragToRepositionScrollOrSlideToZoom,
                  style: TextStyle(fontSize: 12, color: secondaryText),
                ),
              ),
              OsmiumButton(
                controlSize: ControlSize.regular,
                secondary: true,
                onPressed: canInteract && !_exporting ? _rotateClockwise : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.rotate_right, size: 13),
                    SizedBox(width: 4),
                    OsmiumText(context.l10n.cropAvatarRotate),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OsmiumButton(
                controlSize: ControlSize.regular,
                secondary: true,
                onPressed: canInteract && !_exporting ? _reset : null,
                child: OsmiumText(context.l10n.cropAvatarReset),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DesktopAvatarCropPainter extends CustomPainter {
  const _DesktopAvatarCropPainter({
    required this.image,
    required this.cropSide,
    required this.baseScale,
    required this.zoom,
    required this.offset,
    required this.quarterTurns,
    required this.showGrid,
    required this.accentColor,
  });

  final ui.Image image;
  final double cropSide;
  final double baseScale;
  final double zoom;
  final Offset offset;
  final int quarterTurns;
  final bool showGrid;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2.0, size.height / 2.0);
    final cropRect = Rect.fromCenter(
      center: center,
      width: cropSide,
      height: cropSide,
    );

    canvas.save();
    canvas.translate(center.dx + offset.dx, center.dy + offset.dy);
    canvas.rotate(quarterTurns * math.pi / 2.0);
    canvas.scale(baseScale * zoom);
    canvas.drawImage(
      image,
      Offset(-image.width / 2.0, -image.height / 2.0),
      Paint()
        ..filterQuality = showGrid ? FilterQuality.medium : FilterQuality.high
        ..isAntiAlias = true,
    );
    canvas.restore();

    final outerPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(cropRect);
    canvas.drawPath(outerPath, Paint()..color = const Color(0xAD000000));

    final cornerPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(cropRect)
      ..addOval(cropRect);
    canvas.drawPath(cornerPath, Paint()..color = const Color(0x5A000000));

    if (showGrid) {
      final gridPaint = Paint()
        ..color = const Color(0x4DFFFFFF)
        ..strokeWidth = 0.8;
      final third = cropSide / 3.0;
      for (int i = 1; i <= 2; i++) {
        final x = cropRect.left + third * i;
        final y = cropRect.top + third * i;
        canvas.drawLine(
          Offset(x, cropRect.top),
          Offset(x, cropRect.bottom),
          gridPaint,
        );
        canvas.drawLine(
          Offset(cropRect.left, y),
          Offset(cropRect.right, y),
          gridPaint,
        );
      }
    }

    canvas.drawRect(
      cropRect,
      Paint()
        ..color = const Color(0x5CFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    canvas.drawOval(
      cropRect,
      Paint()
        ..color = const Color(0xE6FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    const double cornerLen = 16.0;
    final bracketPaint = Paint()
      ..color = showGrid ? accentColor : const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.square;

    canvas.drawPath(
      Path()
        ..moveTo(cropRect.left, cropRect.top + cornerLen)
        ..lineTo(cropRect.left, cropRect.top)
        ..lineTo(cropRect.left + cornerLen, cropRect.top),
      bracketPaint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(cropRect.right - cornerLen, cropRect.top)
        ..lineTo(cropRect.right, cropRect.top)
        ..lineTo(cropRect.right, cropRect.top + cornerLen),
      bracketPaint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(cropRect.left, cropRect.bottom - cornerLen)
        ..lineTo(cropRect.left, cropRect.bottom)
        ..lineTo(cropRect.left + cornerLen, cropRect.bottom),
      bracketPaint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(cropRect.right - cornerLen, cropRect.bottom)
        ..lineTo(cropRect.right, cropRect.bottom)
        ..lineTo(cropRect.right, cropRect.bottom - cornerLen),
      bracketPaint,
    );
  }

  @override
  bool shouldRepaint(_DesktopAvatarCropPainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.cropSide != cropSide ||
        oldDelegate.baseScale != baseScale ||
        oldDelegate.zoom != zoom ||
        oldDelegate.offset != offset ||
        oldDelegate.quarterTurns != quarterTurns ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.accentColor != accentColor;
  }
}
