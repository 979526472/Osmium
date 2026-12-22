import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../../core/models/host_status.dart';
import '../../core/models/osmium_settings.dart';
import '../../core/models/remote_session_profile.dart';
import '../../core/strings.dart';
import '../theme/osmium_mac_theme.dart';

const double osdEdgeMargin = 12.0;
const int networkOsdHistoryMs = 30000;

class NetworkOsdSample {
  const NetworkOsdSample({
    required this.timeMs,
    required this.rttMs,
    required this.route,
  });

  final int timeMs;
  final int rttMs;
  final int route;
}

double normalizeOsdOffset(double offset, double range) =>
    range > 0 && offset.isFinite ? (offset / range).clamp(0.0, 1.0) : 1.0;

double resolveOsdOffset(double? position, double range) {
  final normalized = (position != null && position.isFinite)
      ? position.clamp(0.0, 1.0)
      : 1.0;
  return normalized * math.max(0.0, range);
}

Size preferredNetworkOsdSize(NetworkOsdSize size) => switch (size) {
  NetworkOsdSize.small => const Size(166, 90),
  NetworkOsdSize.large => const Size(278, 148),
  NetworkOsdSize.medium => const Size(220, 116),
};

/// Mirrors Windows `RemoteSessionWindow.GetNetworkOsdBounds`.
Rect resolveNetworkOsdBounds({
  required Size area,
  required Size preferred,
  required Rect performance,
  required OsdPosition? position,
}) {
  var width = math.min(preferred.width, area.width);
  var height = math.min(preferred.height, area.height);
  if (position != null || performance.height <= 0) {
    return Rect.fromLTWH(
      resolveOsdOffset(position?.x, area.width - width),
      resolveOsdOffset(position?.y, area.height - height),
      width,
      height,
    );
  }

  const gap = 8.0;
  final left = math.max(0.0, performance.left - gap);
  final right = math.max(0.0, area.width - performance.right - gap);
  final above = math.max(0.0, performance.top - gap);
  final below = math.max(0.0, area.height - performance.bottom - gap);
  final horizontal = math.max(left, right);
  final vertical = math.max(above, below);
  if (horizontal >= width || (width > 0 && height > 0 && horizontal / width >= vertical / height)) {
    width = math.min(width, horizontal);
    final x = left >= width ? left - width : performance.right + gap;
    final maxY = math.max(0.0, area.height - height);
    return Rect.fromLTWH(
      x.clamp(0.0, math.max(0.0, area.width - width)),
      (performance.bottom - height).clamp(0.0, maxY),
      width,
      height,
    );
  }
  height = math.min(height, vertical);
  final perfBottom = performance.bottom.isFinite ? performance.bottom : 0.0;
  final y = above >= height ? above - height : perfBottom + gap;
  final maxX = math.max(0.0, area.width - width);
  return Rect.fromLTWH(
    (performance.right - width).clamp(0.0, maxX),
    y.clamp(0.0, math.max(0.0, area.height - height)),
    width,
    height,
  );
}

class SessionOsdOverlay extends StatefulWidget {
  const SessionOsdOverlay({
    super.key,
    required this.stats,
    this.readouts,
    required this.settings,
    required this.hasReceivedFirstFrame,
    required this.pointerCaptureActive,
    required this.layout,
    required this.onLayoutChanged,
    this.nowMs,
  });

  /// Raw samples for the trend line.
  final SessionStatsSnapshot stats;

  /// Averaged values for the text; falls back to [stats].
  final SessionStatsSnapshot? readouts;
  final OsmiumSettings settings;
  final bool hasReceivedFirstFrame;
  final bool pointerCaptureActive;
  final RemoteOsdLayout layout;
  final ValueChanged<RemoteOsdLayout> onLayoutChanged;
  final int Function()? nowMs;

  @override
  State<SessionOsdOverlay> createState() => _SessionOsdOverlayState();
}

class _SessionOsdOverlayState extends State<SessionOsdOverlay> {
  final GlobalKey _perfKey = GlobalKey();
  final Queue<NetworkOsdSample> _samples = Queue<NetworkOsdSample>();

  Size _perfSize = const Size(220, 28);
  RemoteOsdLayout? _draftLayout;
  Offset _dragStartLocal = Offset.zero;
  Offset _dragStartPanelOrigin = Offset.zero;
  bool _dragMoved = false;

  int _currentTimeMs() =>
      widget.nowMs?.call() ?? DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    _recordSampleIfNeeded();
  }

  @override
  void didUpdateWidget(covariant SessionOsdOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.settings.showNetworkOsd || !widget.hasReceivedFirstFrame) {
      _samples.clear();
    } else if (widget.stats != oldWidget.stats ||
        !oldWidget.settings.showNetworkOsd ||
        !oldWidget.hasReceivedFirstFrame) {
      _recordSampleIfNeeded();
    }
    if (widget.settings.osdPositionLocked || widget.pointerCaptureActive) {
      _draftLayout = null;
      _dragMoved = false;
    }
  }

  void _recordSampleIfNeeded() {
    if (!widget.settings.showNetworkOsd || !widget.hasReceivedFirstFrame) {
      return;
    }
    final now = _currentTimeMs();
    if (_samples.isNotEmpty && now <= _samples.last.timeMs) return;
    _samples.addLast(
      NetworkOsdSample(
        timeMs: now,
        rttMs: widget.stats.rttMs,
        route: widget.stats.transportRoute,
      ),
    );
    while (_samples.isNotEmpty && now - _samples.first.timeMs > networkOsdHistoryMs) {
      _samples.removeFirst();
    }
  }

  void _measurePerfBox() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _perfKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      if ((box.size.width - _perfSize.width).abs() > 0.5 ||
          (box.size.height - _perfSize.height).abs() > 0.5) {
        setState(() => _perfSize = box.size);
      }
    });
  }

  RemoteOsdLayout get _effectiveLayout => _draftLayout ?? widget.layout;

  bool get _canDrag =>
      !widget.settings.osdPositionLocked && !widget.pointerCaptureActive;

  void _onDragStart(Offset globalOrLocal, Offset panelOrigin) {
    _dragStartLocal = globalOrLocal;
    _dragStartPanelOrigin = panelOrigin;
    _dragMoved = false;
  }

  void _onDragUpdate({
    required bool isPerformance,
    required Offset currentPos,
    required Size area,
    required Size panelSize,
  }) {
    final delta = currentPos - _dragStartLocal;
    if (!_dragMoved && delta.distance < 3.0) return;
    _dragMoved = true;
    final rangeX = math.max(0.0, area.width - panelSize.width);
    final rangeY = math.max(0.0, area.height - panelSize.height);
    final x = (_dragStartPanelOrigin.dx + delta.dx).clamp(0.0, rangeX);
    final y = (_dragStartPanelOrigin.dy + delta.dy).clamp(0.0, rangeY);
    final nextPos = OsdPosition(
      normalizeOsdOffset(x, rangeX),
      normalizeOsdOffset(y, rangeY),
    );
    final base = _effectiveLayout;
    setState(() {
      _draftLayout = isPerformance
          ? base.copyWith(performance: nextPos)
          : base.copyWith(network: nextPos);
    });
  }

  void _onDragEnd() {
    final draft = _draftLayout;
    final moved = _dragMoved;
    setState(() {
      _draftLayout = null;
      _dragMoved = false;
    });
    if (moved && draft != null) {
      widget.onLayoutChanged(draft);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showPerf =
        widget.hasReceivedFirstFrame && widget.settings.osdLevel != OsdLevel.off;
    final showNet =
        widget.hasReceivedFirstFrame && widget.settings.showNetworkOsd;
    if (!showPerf && !showNet) return const SizedBox.shrink();
    if (showPerf) _measurePerfBox();

    return LayoutBuilder(
      builder: (context, constraints) {
        final areaWidth = math.max(0.0, constraints.maxWidth - osdEdgeMargin * 2);
        final areaHeight = math.max(0.0, constraints.maxHeight - osdEdgeMargin * 2);
        if (areaWidth <= 0 || areaHeight <= 0) return const SizedBox.shrink();
        final area = Size(areaWidth, areaHeight);
        final layout = _effectiveLayout;

        Rect perfRect = Rect.zero;
        if (showPerf) {
          final w = math.min(_perfSize.width, area.width);
          final h = math.min(_perfSize.height, area.height);
          perfRect = Rect.fromLTWH(
            resolveOsdOffset(layout.performance?.x, area.width - w),
            resolveOsdOffset(layout.performance?.y, area.height - h),
            w,
            h,
          );
        }

        Rect? netRect;
        if (showNet) {
          netRect = resolveNetworkOsdBounds(
            area: area,
            preferred: preferredNetworkOsdSize(widget.settings.networkOsdSize),
            performance: perfRect,
            position: layout.network,
          );
        }

        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (showPerf)
              Positioned(
                left: osdEdgeMargin + perfRect.left,
                top: osdEdgeMargin + perfRect.top,
                child: _buildDraggablePanel(
                  key: const ValueKey('performance_osd_panel'),
                  canDrag: _canDrag,
                  onPanStart: (details) =>
                      _onDragStart(details.globalPosition, perfRect.topLeft),
                  onPanUpdate: (details) => _onDragUpdate(
                    isPerformance: true,
                    currentPos: details.globalPosition,
                    area: area,
                    panelSize: perfRect.size,
                  ),
                  onPanEnd: _onDragEnd,
                  child: KeyedSubtree(
                    key: _perfKey,
                    child: _buildPerformanceCard(context),
                  ),
                ),
              ),
            if (showNet && netRect != null)
              Positioned(
                left: osdEdgeMargin + netRect.left,
                top: osdEdgeMargin + netRect.top,
                width: netRect.width,
                height: netRect.height,
                child: _buildDraggablePanel(
                  key: const ValueKey('network_osd_panel'),
                  canDrag: _canDrag,
                  onPanStart: (details) =>
                      _onDragStart(details.globalPosition, netRect!.topLeft),
                  onPanUpdate: (details) => _onDragUpdate(
                    isPerformance: false,
                    currentPos: details.globalPosition,
                    area: area,
                    panelSize: netRect!.size,
                  ),
                  onPanEnd: _onDragEnd,
                  child: _buildNetworkCard(context),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildDraggablePanel({
    required Key key,
    required bool canDrag,
    required GestureDragStartCallback onPanStart,
    required GestureDragUpdateCallback onPanUpdate,
    required VoidCallback onPanEnd,
    required Widget child,
  }) {
    if (!canDrag) {
      return IgnorePointer(key: key, child: child);
    }
    return MouseRegion(
      key: key,
      cursor: SystemMouseCursors.move,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: onPanStart,
        onPanUpdate: onPanUpdate,
        onPanEnd: (_) => onPanEnd(),
        onPanCancel: onPanEnd,
        child: child,
      ),
    );
  }

  Widget _buildPerformanceCard(BuildContext context) {
    final stats = widget.readouts ?? widget.stats;
    final level = widget.settings.osdLevel;
    final parts = <String>[
      if (stats.relayProtocol case final String version)
        context.l10n.osdRelayProtocol(version),
      if (stats.signalProtocol case final String version)
        context.l10n.osdSignalProtocol(version),
      '${stats.fps} FPS  ·  ${stats.rttMs} ms',
      if (level.index >= OsdLevel.standard.index)
        '${stats.codecLabel}${stats.isHdr ? ' HDR' : ''}  ·  ${(stats.bitrateKbps / 1000).toStringAsFixed(1)} Mbps  ·  ${stats.routeLabel}',
      if (level == OsdLevel.detailed)
        context.l10n.streamStats(
          stats.packetLossPercent.toStringAsFixed(1),
          stats.decodeTimeMs.toStringAsFixed(1),
        ),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xB8000000),
        border: Border.all(color: const Color(0x2AFFFFFF)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: DefaultTextStyle(
          style: const TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 12,
            fontFamily: '.AppleSystemUIFont',
            fontFeatures: OsmiumMacTheme.tabular,
          ),
          child: Text(parts.join('  ·  ')),
        ),
      ),
    );
  }

  Widget _buildNetworkCard(BuildContext context) {
    final stats = widget.readouts ?? widget.stats;
    final size = widget.settings.networkOsdSize;
    final fontSize = switch (size) {
      NetworkOsdSize.small => 10.0,
      NetworkOsdSize.large => 13.0,
      NetworkOsdSize.medium => 11.0,
    };
    final rttText = stats.rttMs > 0 ? '${stats.rttMs} ms' : '—';
    final bitrateText = '${(stats.bitrateKbps / 1000.0).toStringAsFixed(2)} Mbps';
    final lossText = context.l10n.osdLossPercent(
      stats.packetLossPercent.toStringAsFixed(1),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xC80C1018),
        border: Border.all(color: const Color(0x2EFFFFFF)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: DefaultTextStyle(
          style: TextStyle(
            color: const Color(0xF0FFFFFF),
            fontSize: fontSize,
            fontFamily: '.AppleSystemUIFont',
            fontFeatures: OsmiumMacTheme.tabular,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      switch ((stats.relayProtocol, stats.signalProtocol)) {
                        (final String v, _) => context.l10n.osdRelayProtocol(v),
                        (_, final String v) => context.l10n.osdSignalProtocol(v),
                        _ => context.l10n.networkOsdTitle,
                      },
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: fontSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    rttText,
                    style: TextStyle(
                      fontSize: fontSize,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF66D1FF),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: CustomPaint(
                    painter: _NetworkTrendPainter(
                      samples: List<NetworkOsdSample>.of(_samples),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      bitrateText,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: fontSize - 1,
                        color: const Color(0xC8FFFFFF),
                      ),
                    ),
                  ),
                  Text(
                    lossText,
                    style: TextStyle(
                      fontSize: fontSize - 1,
                      color: const Color(0xC8FFFFFF),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NetworkTrendPainter extends CustomPainter {
  const _NetworkTrendPainter({required this.samples});

  final List<NetworkOsdSample> samples;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 2 || size.height < 2) return;

    final gridPaint = Paint()
      ..color = const Color(0x1EFFFFFF)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    for (var i = 1; i < 5; i++) {
      final x = size.width * i / 5;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (samples.isEmpty) return;

    final end = samples.last.timeMs;
    var maxRtt = 0;
    for (final s in samples) {
      if (s.rttMs > maxRtt) maxRtt = s.rttMs;
    }
    final maximum = math.max(20.0, maxRtt * 1.15);

    final linePath = Path();
    final areaPath = Path();
    final points = <Offset>[];
    var previousRoute = 0;

    for (final sample in samples) {
      if (sample.rttMs <= 0 || sample.route != previousRoute) {
        _addRun(linePath, areaPath, points, size);
        points.clear();
      }
      previousRoute = sample.route;
      if (sample.rttMs <= 0) continue;

      final x = size.width * (1.0 - (end - sample.timeMs) / networkOsdHistoryMs);
      final y = size.height - 1.0 - (size.height - 2.0) * sample.rttMs / maximum;
      points.add(Offset(x.clamp(0.0, size.width), y.clamp(0.0, size.height)));
    }
    _addRun(linePath, areaPath, points, size);

    final fillPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x5538BDF8), Color(0x0A38BDF8)],
      ).createShader(Offset.zero & size)
      ..style = PaintingStyle.fill;

    final strokePaint = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    canvas.drawPath(areaPath, fillPaint);
    canvas.drawPath(linePath, strokePaint);
  }

  static void _addRun(
    Path line,
    Path area,
    List<Offset> points,
    Size size,
  ) {
    if (points.isEmpty) return;
    final first = points.first;
    if (points.length == 1) {
      line.moveTo(math.max(0.0, first.dx - 1), first.dy);
      line.lineTo(math.min(size.width, first.dx + 1), first.dy);
      return;
    }

    line.moveTo(first.dx, first.dy);
    area.moveTo(first.dx, size.height);
    area.lineTo(first.dx, first.dy);
    for (var i = 1; i < points.length; i++) {
      final start = points[i - 1];
      final end = points[i];
      final step = (end.dx - start.dx) / 3;
      final low = math.min(start.dy, end.dy);
      final high = math.max(start.dy, end.dy);
      final before = points[math.max(0, i - 2)].dy;
      final after = points[math.min(points.length - 1, i + 1)].dy;
      final c1 = Offset(
        start.dx + step,
        (start.dy + (end.dy - before) / 6).clamp(low, high),
      );
      final c2 = Offset(
        end.dx - step,
        (end.dy - (after - start.dy) / 6).clamp(low, high),
      );
      line.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
      area.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
    }
    area.lineTo(points.last.dx, size.height);
    area.close();
  }

  @override
  bool shouldRepaint(covariant _NetworkTrendPainter oldDelegate) => true;
}
