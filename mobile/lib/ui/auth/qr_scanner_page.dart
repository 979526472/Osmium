import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:osmium_network/lan_network.dart';

import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/services/engine/harmony_platform.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/login_page.dart';
import 'package:osmium_mobile/ui/auth/qr_login_confirm_page.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

class QrScannerPage extends ConsumerStatefulWidget {
  const QrScannerPage({super.key, this.lanOnly = false});

  final bool lanOnly;

  static Future<LanPairingCode?> scan(BuildContext context, {bool lanOnly = false}) =>
      Navigator.of(context).push<LanPairingCode>(
        MaterialPageRoute(builder: (_) => QrScannerPage(lanOnly: lanOnly)),
      );

  @override
  ConsumerState<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends ConsumerState<QrScannerPage> {
  static const _formats = [BarcodeFormat.qrCode];
  late final MobileScannerController _controller = MobileScannerController(
    formats: _formats,
    detectionSpeed: DetectionSpeed.normal,
    autoStart: true,
  );

  bool _handling = false;
  bool _scanning = false;
  bool _pickingImage = false;

  bool get _canHandleCode =>
      mounted && !_handling && ModalRoute.isCurrentOf(context) == true;

  @override
  void initState() {
    super.initState();
    if (isHarmonyOS) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scanHarmony());
    }
  }

  Future<void> _scanHarmony() async {
    if (!mounted || _scanning || _handling) return;
    _scanning = true;
    try {
      final raw = await HarmonyPlatform.scan();
      if (!mounted) return;
      if (raw == null) {
        Navigator.of(context).pop();
        return;
      }
      await _handleCodes([raw]);
    } on PlatformException {
      if (mounted) _showInvalidNotice(context.l10n.canTStartTheCamera);
    } finally {
      _scanning = false;
    }
  }

  String? _invalidNotice;
  Timer? _noticeTimer;
  double _pinchScale = 1.0;
  double _pinchZoom = 0.0;
  double? _pendingZoom;
  bool _applyingZoom = false;

  bool get _canAdjustCamera =>
      mounted && !_handling && !_pickingImage && _controller.value.isRunning;

  @override
  void dispose() {
    _noticeTimer?.cancel();
    if (!isHarmonyOS) _controller.dispose();
    super.dispose();
  }

  void _startPinch(ScaleStartDetails _) {
    _pinchScale = 1.0;
    if (!_applyingZoom) _pinchZoom = _controller.value.zoomScale;
  }

  void _updatePinch(ScaleUpdateDetails details) {
    if (!_canAdjustCamera ||
        details.pointerCount < 2 ||
        !details.scale.isFinite ||
        details.scale <= 0.0) {
      return;
    }
    final delta = math.log(details.scale / _pinchScale) / (2 * math.ln2);
    _pinchScale = details.scale;
    final zoom = (_pinchZoom + delta).clamp(0.0, 1.0);
    if (zoom == _pinchZoom) return;

    _pinchZoom = zoom;
    _pendingZoom = zoom;
    if (!_applyingZoom) unawaited(_applyZoom());
  }

  Future<void> _applyZoom() async {
    _applyingZoom = true;
    try {
      while (_canAdjustCamera && _pendingZoom != null) {
        final zoom = _pendingZoom!;
        _pendingZoom = null;
        await _controller.setZoomScale(zoom);
      }
    } on PlatformException {
      _pinchZoom = _controller.value.zoomScale;
    } finally {
      _pendingZoom = null;
      _applyingZoom = false;
    }
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_pickingImage || capture.barcodes.isEmpty) return;
    await _handleCodes(capture.barcodes.map((barcode) => barcode.rawValue));
  }

  Future<void> _stopCamera() async {
    if (isHarmonyOS || !_controller.value.isRunning) return;
    try {
      await _controller.stop();
    } on PlatformException {
      return;
    }
  }

  Future<BarcodeCapture?> _readImage() async {
    final strings = context.l10n;
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowCompression: false,
      );
      if (!_canHandleCode || picked == null || picked.files.isEmpty) {
        return null;
      }
      final path = picked.files.first.path;
      if (path == null || path.isEmpty) {
        _showInvalidNotice(strings.couldnTReadTheSelectedImage);
        return null;
      }
      final capture = await _controller.analyzeImage(path, formats: _formats);
      if (!_canHandleCode) return null;
      if (capture == null || capture.barcodes.isEmpty) {
        _showInvalidNotice(strings.noQrCodeInImage);
        return null;
      }
      return capture;
    } catch (_) {
      if (_canHandleCode) {
        _showInvalidNotice(strings.imageProcessingFailedTryADifferentImage);
      }
      return null;
    }
  }

  Future<void> _pickImage() async {
    if (_pickingImage || !_canHandleCode) return;
    OsmiumHaptics.selection();
    _noticeTimer?.cancel();
    setState(() {
      _pickingImage = true;
      _invalidNotice = null;
    });
    final restartCamera = _controller.value.isRunning;
    try {
      if (restartCamera) await _stopCamera();
      if (!_canHandleCode) return;
      final capture = await _readImage();
      if (capture != null) {
        await _handleCodes(capture.barcodes.map((barcode) => barcode.rawValue));
      }
    } finally {
      if (mounted) {
        setState(() => _pickingImage = false);
        if (restartCamera && _canHandleCode) await _controller.start();
      }
    }
  }

  String get _hint => widget.lanOnly
      ? context.l10n.lanScanHint
      : context.l10n.scanTheQrCodeShownInTheOsmiumDesktopApp;

  void _acceptCode() {
    _handling = true;
    OsmiumHaptics.confirm();
    unawaited(_stopCamera());
  }

  Future<void> _handleCodes(Iterable<String?> values) async {
    if (!_canHandleCode) return;
    for (final value in values) {
      if (value == null || value.length > 2048) continue;
      final raw = value.trim();
      final code = LanPairingCode.tryParse(raw);
      if (code != null) {
        _acceptCode();
        Navigator.of(context).pop(code);
        return;
      }
      if (widget.lanOnly) continue;
      final baseUrl = ref.read(accountServiceProvider).apiBaseUrl;
      QrParsedRequest? parsed;
      try {
        parsed = QrParsedRequest.tryParseInApp(raw, expectedBaseUrl: baseUrl);
      } on FormatException {
        continue;
      } on ArgumentError {
        continue;
      }
      if (parsed != null) {
        await _openLoginCode(parsed, baseUrl);
        return;
      }
    }
    _showInvalidNotice(context.l10n.invalidQrCode);
  }

  Future<void> _openLoginCode(QrParsedRequest parsed, String baseUrl) async {
    _acceptCode();
    final account = ref.read(accountServiceProvider);
    if (!account.isLoggedIn) {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const LoginPage()),
      );
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (!account.isLoggedIn || account.apiBaseUrl != baseUrl) {
        Navigator.of(context).pop();
        return;
      }
    }
    await Navigator.of(context).pushReplacement<bool, LanPairingCode>(
      MaterialPageRoute(
        builder: (_) => QrLoginConfirmPage(request: parsed),
      ),
    );
  }

  void _showInvalidNotice(String message) {
    if (!mounted) return;
    if (isHarmonyOS) {
      showMiuixToast(context, message);
      return;
    }
    if (_invalidNotice != message) {
      OsmiumHaptics.selection();
      setState(() => _invalidNotice = message);
    }
    _noticeTimer?.cancel();
    _noticeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _invalidNotice = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (isHarmonyOS) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: TextButton.icon(
            onPressed: _scanHarmony,
            icon: const Icon(Icons.qr_code_scanner_rounded),
            label: Text(_hint),
          ),
        ),
      );
    }
    final media = MediaQuery.of(context);
    final colors = MiuixTheme.of(context).colors;
    final supportsImages =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final canAdjustCamera = supportsImages && !_pickingImage && !_handling;
    final bottom =
        media.padding.bottom +
        (media.orientation == Orientation.landscape ? 12.0 : 32.0);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onScaleStart: canAdjustCamera ? _startPinch : null,
            onScaleUpdate: canAdjustCamera ? _updatePinch : null,
            child: MobileScanner(
              controller: _controller,
              tapToFocus: canAdjustCamera,
              onDetect: _onDetect,
              errorBuilder: (context, error) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.videocam_off_rounded,
                          size: 40,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          error.errorCode ==
                                  MobileScannerErrorCode.permissionDenied
                              ? context.l10n.cameraAccessIsRequiredToScanQrCodes
                              : context.l10n.canTStartTheCamera,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          IgnorePointer(
            child: CustomPaint(
              painter: _ScannerOverlayPainter(accentColor: colors.primary),
            ),
          ),
          Positioned(
            top: media.padding.top + 8,
            left: media.padding.left + 12,
            right: media.padding.right + 12,
            child: Row(
              children: [
                _OverlayIconButton(
                  icon: Icons.arrow_back_rounded,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const Spacer(),
                ValueListenableBuilder<MobileScannerState>(
                  valueListenable: _controller,
                  builder: (context, state, _) {
                    final torchOn = state.torchState == TorchState.on;
                    final available =
                        state.isRunning &&
                        !_pickingImage &&
                        state.torchState != TorchState.unavailable;
                    if (!available) return const SizedBox.shrink();
                    return _OverlayIconButton(
                      icon: torchOn
                          ? Icons.flash_on_rounded
                          : Icons.flash_off_rounded,
                      active: torchOn,
                      onTap: () {
                        OsmiumHaptics.selection();
                        _controller.toggleTorch();
                      },
                    );
                  },
                ),
              ],
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: supportsImages ? bottom + 60 : media.padding.bottom + 56,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _invalidNotice != null ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _invalidNotice ?? '',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (supportsImages)
            Positioned(
              bottom: bottom,
              left: media.padding.left + 16,
              right: media.padding.right + 16,
              child: Center(
                child: FilledButton.icon(
                  onPressed: _pickingImage || _handling ? null : _pickImage,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xE6242428),
                    disabledBackgroundColor: const Color(0xE6242428),
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white70,
                    side: const BorderSide(color: Colors.white24),
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                  ),
                  icon: _pickingImage
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.photo_library_outlined, size: 21),
                  label: Text(context.l10n.scanFromAlbum),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _OverlayIconButton extends StatelessWidget {
  const _OverlayIconButton({
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: active
              ? Colors.white.withValues(alpha: 0.92)
              : Colors.black.withValues(alpha: 0.45),
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          size: 22,
          color: active ? Colors.black : Colors.white,
        ),
      ),
    );
  }
}

class _ScannerOverlayPainter extends CustomPainter {
  const _ScannerOverlayPainter({required this.accentColor});

  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final boxSize = (size.shortestSide * 0.66).clamp(220.0, 290.0);
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.46),
      width: boxSize,
      height: boxSize,
    );
    const radius = Radius.circular(18);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    final maskPath = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(rrect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(
      maskPath,
      Paint()..color = Colors.black.withValues(alpha: 0.56),
    );

    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawRRect(rrect, borderPaint);

    final cornerPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    const len = 26.0;
    const r = 22.0;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(rect.left, rect.top + len)
        ..lineTo(rect.left, rect.top + r)
        ..arcToPoint(Offset(rect.left + r, rect.top), radius: radius)
        ..lineTo(rect.left + len, rect.top),
      cornerPaint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(rect.right - len, rect.top)
        ..lineTo(rect.right - r, rect.top)
        ..arcToPoint(Offset(rect.right, rect.top + r), radius: radius)
        ..lineTo(rect.right, rect.top + len),
      cornerPaint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(rect.left, rect.bottom - len)
        ..lineTo(rect.left, rect.bottom - r)
        ..arcToPoint(
          Offset(rect.left + r, rect.bottom),
          radius: radius,
          clockwise: false,
        )
        ..lineTo(rect.left + len, rect.bottom),
      cornerPaint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(rect.right - len, rect.bottom)
        ..lineTo(rect.right - r, rect.bottom)
        ..arcToPoint(
          Offset(rect.right, rect.bottom - r),
          radius: radius,
          clockwise: false,
        )
        ..lineTo(rect.right, rect.bottom - len),
      cornerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ScannerOverlayPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor;
}
