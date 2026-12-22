import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';

const _historyMs = 30000;
const _lineColor = Color(0xFF85C1FF);

class NetworkOsd extends StatefulWidget {
  const NetworkOsd({
    super.key,
    required this.stats,
    required this.size,
    this.readouts,
  });

  /// Raw samples for the trend line.
  final ValueListenable<SessionStatsSnapshot> stats;

  /// Averaged values for the text; falls back to [stats].
  final ValueListenable<SessionStatsSnapshot>? readouts;
  final NetworkOsdSize size;

  static Size dimensions(NetworkOsdSize size) => switch (size) {
    NetworkOsdSize.small => const Size(166, 90),
    NetworkOsdSize.medium => const Size(220, 116),
    NetworkOsdSize.large => const Size(278, 148),
  };

  @override
  State<NetworkOsd> createState() => _NetworkOsdState();
}

typedef _NetworkSample = ({int time, int rtt, int route});

class _NetworkOsdState extends State<NetworkOsd> {
  final _clock = Stopwatch()..start();
  final Queue<_NetworkSample> _history = Queue();
  late final Timer _sampleTimer;
  SessionStatsSnapshot _current = const SessionStatsSnapshot();

  @override
  void initState() {
    super.initState();
    _sample();
    _sampleTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_current.sessionActive || widget.stats.value.sessionActive) {
        setState(_sample);
      }
    });
  }

  @override
  void dispose() {
    _sampleTimer.cancel();
    super.dispose();
  }

  void _sample() {
    _current = widget.stats.value;
    if (!_current.sessionActive) {
      _history.clear();
      return;
    }
    final now = _clock.elapsedMilliseconds;
    _history.addLast((
      time: now,
      rtt: _current.transportRoute > 0 ? _current.rttMs : 0,
      route: _current.transportRoute,
    ));
    while (_history.isNotEmpty && now - _history.first.time > _historyMs) {
      _history.removeFirst();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_current.sessionActive) return const SizedBox.shrink();
    final shown = widget.readouts?.value ?? _current;

    final strings = context.l10n;
    final fontSize = switch (widget.size) {
      NetworkOsdSize.small => 10.0,
      NetworkOsdSize.medium => 11.0,
      NetworkOsdSize.large => 13.0,
    };
    final titleStyle = OsmiumTheme.monoStyle(
      fontSize: fontSize,
      color: const Color(0xFFF1F5F9),
      fontWeight: FontWeight.w600,
    );
    final detailStyle = OsmiumTheme.monoStyle(
      fontSize: fontSize - 1,
      color: const Color(0xFFF1F5F9),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.constrain(NetworkOsd.dimensions(widget.size));
        final minHeight =
            20 + MediaQuery.textScalerOf(context).scale(fontSize) * 2.65;
        if (size.width < 65 || size.height < minHeight) {
          return const SizedBox.shrink();
        }
        return SizedBox.fromSize(
          size: size,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xF0131A24),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        switch ((shown.relayProtocol, shown.signalProtocol)) {
                          (final String v, _) => strings.osdRelayProtocol(v),
                          (_, final String v) => strings.osdSignalProtocol(v),
                          _ => strings.networkOsdTitle,
                        },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        shown.rttMs > 0 ? '${shown.rttMs} ms' : '—',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle.copyWith(
                          color: const Color(0xFF9DCAFF),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Expanded(
                  child: CustomPaint(
                    painter: _NetworkOsdPainter(
                      _history.toList(growable: false),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        strings.networkOsdBitrate(
                          (shown.bitrateKbps / 1000).toStringAsFixed(1),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: detailStyle,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        strings.networkOsdLoss(
                          shown.packetLossPercent.toStringAsFixed(1),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: detailStyle,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _NetworkOsdPainter extends CustomPainter {
  _NetworkOsdPainter(this.samples);

  final List<_NetworkSample> samples;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 2 || size.height < 2) return;
    final grid = Paint()
      ..strokeWidth = 1
      ..color = const Color(0x29BCD5F5);
    for (var i = 1; i < 5; ++i) {
      final x = size.width * i / 5;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var i = 1; i < 4; ++i) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (samples.isEmpty) return;

    final end = samples.last.time;
    final peak = samples.fold(
      0,
      (int max, sample) => math.max(max, sample.rtt),
    );
    final maximum = math.max(20.0, peak * 1.15);
    final stroke = Paint()
      ..color = _lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x887AB4FF), Color(0x0A7AB4FF)],
      ).createShader(Offset.zero & size);

    final points = <Offset>[];
    var previousRoute = 0;

    void paintRun() {
      if (points.isEmpty) return;
      final first = points.first;
      if (points.length == 1) {
        canvas.drawCircle(first, 1.1, Paint()..color = _lineColor);
        return;
      }

      final line = Path()..moveTo(first.dx, first.dy);
      for (var i = 1; i < points.length; ++i) {
        final start = points[i - 1];
        final end = points[i];
        final step = (end.dx - start.dx) / 3;
        final low = math.min(start.dy, end.dy);
        final high = math.max(start.dy, end.dy);
        final before = points[math.max(0, i - 2)].dy;
        final after = points[math.min(points.length - 1, i + 1)].dy;
        line.cubicTo(
          start.dx + step,
          (start.dy + (end.dy - before) / 6).clamp(low, high),
          end.dx - step,
          (end.dy - (after - start.dy) / 6).clamp(low, high),
          end.dx,
          end.dy,
        );
      }
      final area = Path.from(line)
        ..lineTo(points.last.dx, size.height)
        ..lineTo(first.dx, size.height)
        ..close();
      canvas.drawPath(area, fill);
      canvas.drawPath(line, stroke);
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final sample in samples) {
      if (sample.rtt <= 0 || sample.route != previousRoute) {
        paintRun();
        points.clear();
      }
      previousRoute = sample.route;
      if (sample.rtt <= 0) continue;

      points.add(
        Offset(
          size.width * (1 - (end - sample.time) / _historyMs),
          size.height - 1 - (size.height - 2) * sample.rtt / maximum,
        ),
      );
    }
    paintRun();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NetworkOsdPainter oldDelegate) =>
      !identical(oldDelegate.samples, samples);
}
