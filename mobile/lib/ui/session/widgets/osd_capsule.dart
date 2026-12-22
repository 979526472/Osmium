import 'dart:async';

import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';

class OsdCapsule extends StatefulWidget {
  const OsdCapsule({super.key, required this.level, required this.stats});

  final OsdLevel level;
  final SessionStatsSnapshot stats;

  @override
  State<OsdCapsule> createState() => _OsdCapsuleState();
}

class _OsdCapsuleState extends State<OsdCapsule> {
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _stopwatch.start();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _stopwatch.stop();
    super.dispose();
  }

  String _elapsedString() {
    final s = _stopwatch.elapsed.inSeconds;
    final hh = (s ~/ 3600).toString().padLeft(2, '0');
    final mm = ((s % 3600) ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  String _resolutionLabel(SessionStatsSnapshot stats) {
    final h = stats.videoHeight;
    if (h <= 0) return '--';
    if (h >= 4320) return '8K';
    if (h >= 2160) return '4K';
    if (h >= 1440) return '2K';
    return '${h}P';
  }

  String _routeDisplay(SessionStatsSnapshot stats) {
    return switch (stats.transportRoute) {
      1 => 'UDP LAN',
      2 => 'UDP IPv6',
      3 => 'UDP P2P',
      4 => stats.relayLocation.isNotEmpty
          ? 'Relay ${stats.relayLocation}'
          : 'Relay',
      _ => '--',
    };
  }

  @override
  Widget build(BuildContext context) {
    final level = widget.level;
    if (level == OsdLevel.off) return const SizedBox.shrink();

    final stats = widget.stats;
    final mbps = (stats.bitrateKbps / 1000.0).toStringAsFixed(1);
    final loss = stats.packetLossPercent.toStringAsFixed(1);
    final frm = stats.decodeTimeMs.round();
    final res = _resolutionLabel(stats);

    const style = TextStyle(
      fontFamily: OsmiumTheme.fontFamily,
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 1.38,
      color: Color(0xFFF1F5F9),
      fontFeatures: OsmiumTheme.tabularFeatures,
      shadows: [
        Shadow(color: Color(0xD0000000), blurRadius: 4, offset: Offset(0, 1)),
      ],
    );

    final protocols = [
      if (stats.relayProtocol case final String version)
        context.l10n.osdRelayProtocol(version),
      if (stats.signalProtocol case final String version)
        context.l10n.osdSignalProtocol(version),
    ];
    final List<String> lines = switch (level) {
      OsdLevel.compact => [
        if (protocols.isNotEmpty) protocols.first,
        '${stats.fps} fps',
        '$mbps Mbps',
        '${stats.rttMs} ms',
      ],
      OsdLevel.standard => [
        _elapsedString(),
        _routeDisplay(stats),
        ...protocols,
        '${stats.fps} fps',
        '$mbps Mbps',
        '${stats.rttMs} ms',
        '$loss% loss',
        res,
      ],
      OsdLevel.detailed => [
        _elapsedString(),
        _routeDisplay(stats),
        ...protocols,
        '${stats.fps} fps',
        '$mbps Mbps',
        '${stats.rttMs} ms',
        '$frm ms frm.',
        '$loss% loss',
        '$res${stats.codecLabel != '--' ? ' ${stats.codecLabel}' : ''}'
            '${stats.isHdr ? ' HDR' : ''}'
            '${stats.isYuv444 ? ' 4:4:4' : ''}',
      ],
      OsdLevel.off => const [],
    };

    return Container(
      constraints: const BoxConstraints(maxWidth: 234),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xF0131A24),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final line in lines)
            Text(
              line,
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }
}
