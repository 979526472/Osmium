import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/host_status.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';
import 'package:osmium_mac/core/models/remote_session_profile.dart';
import 'package:osmium_mac/l10n/generated/app_localizations.dart';
import 'package:osmium_mac/ui/session/session_osd_overlay.dart';

Widget _wrap(Widget child) => CupertinoApp(
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: SizedBox(width: 960, height: 600, child: child),
);

void main() {
  group('OSD settings & profile persistence', () {
    test('OsmiumSettings serializes network OSD and lock fields', () {
      const settings = OsmiumSettings(
        osdLevel: OsdLevel.detailed,
        showNetworkOsd: true,
        networkOsdSize: NetworkOsdSize.large,
        osdPositionLocked: true,
      );
      final restored = OsmiumSettings.fromJson(settings.toJson());
      expect(restored.osdLevel, OsdLevel.detailed);
      expect(restored.showNetworkOsd, isTrue);
      expect(restored.networkOsdSize, NetworkOsdSize.large);
      expect(restored.osdPositionLocked, isTrue);
    });

    test('RemoteOsdLayout clamps coordinates and round-trips through profile', () {
      final profile = RemoteSessionProfile(
        osdLayout: const RemoteOsdLayout(
          performance: OsdPosition(-0.2, 1.4),
          network: OsdPosition(0.25, 0.75),
        ),
      );
      final restored = RemoteSessionProfile.fromJson(profile.toJson());
      expect(restored.osdLayout?.performance, const OsdPosition(0.0, 1.0));
      expect(restored.osdLayout?.network, const OsdPosition(0.25, 0.75));
      expect(restored.osdLayout?.isEmpty, isFalse);

      final cleared = restored.osdLayout!.copyWith(
        clearPerformance: true,
        clearNetwork: true,
      );
      expect(cleared.isEmpty, isTrue);
    });
  });

  group('OSD bounds & layout calculation', () {
    test('places network OSD next to bottom-right performance OSD without overlap', () {
      const area = Size(900, 560);
      const perf = Rect.fromLTWH(680, 532, 220, 28);
      final net = resolveNetworkOsdBounds(
        area: area,
        preferred: preferredNetworkOsdSize(NetworkOsdSize.medium),
        performance: perf,
        position: null,
      );
      expect(net.width, 220);
      expect(net.height, 116);
      expect(net.right, lessThanOrEqualTo(perf.left));
      expect(net.overlaps(perf), isFalse);
    });

    test('uses saved normalized position when present', () {
      const area = Size(800, 600);
      final net = resolveNetworkOsdBounds(
        area: area,
        preferred: preferredNetworkOsdSize(NetworkOsdSize.small),
        performance: const Rect.fromLTWH(580, 572, 220, 28),
        position: const OsdPosition(0.0, 0.0),
      );
      expect(net.left, 0.0);
      expect(net.top, 0.0);
      expect(net.size, const Size(166, 90));
    });
  });

  group('SessionOsdOverlay widget', () {
    const sampleStats = SessionStatsSnapshot(
      fps: 60,
      rttMs: 14,
      bitrateKbps: 12500,
      packetLossPercent: 0.2,
      decodeTimeMs: 3.1,
      codecId: 2,
      transportRoute: 1,
    );

    testWidgets('drags performance and network OSD when unlocked', (tester) async {
      RemoteOsdLayout? latest;
      await tester.pumpWidget(
        _wrap(
          SessionOsdOverlay(
            stats: sampleStats,
            settings: const OsmiumSettings(
              osdLevel: OsdLevel.compact,
              showNetworkOsd: true,
              networkOsdSize: NetworkOsdSize.medium,
              osdPositionLocked: false,
            ),
            hasReceivedFirstFrame: true,
            pointerCaptureActive: false,
            layout: const RemoteOsdLayout(),
            onLayoutChanged: (v) => latest = v,
            nowMs: () => 10000,
          ),
        ),
      );
      await tester.pump();

      final perfPanel = find.byKey(const ValueKey('performance_osd_panel'));
      final netPanel = find.byKey(const ValueKey('network_osd_panel'));
      expect(perfPanel, findsOneWidget);
      expect(netPanel, findsOneWidget);

      await tester.drag(perfPanel, const Offset(-120, -80));
      await tester.pump();
      expect(latest?.performance, isNotNull);
      expect(latest!.performance!.x, lessThan(1.0));
      expect(latest!.performance!.y, lessThan(1.0));

      await tester.drag(netPanel, const Offset(-100, -90));
      await tester.pump();
      expect(latest?.network, isNotNull);
    });

    testWidgets('ignores pointer events when locked or pointer-captured', (tester) async {
      RemoteOsdLayout? latest;
      await tester.pumpWidget(
        _wrap(
          SessionOsdOverlay(
            stats: sampleStats,
            settings: const OsmiumSettings(
              osdLevel: OsdLevel.compact,
              showNetworkOsd: true,
              osdPositionLocked: true,
            ),
            hasReceivedFirstFrame: true,
            pointerCaptureActive: false,
            layout: const RemoteOsdLayout(),
            onLayoutChanged: (v) => latest = v,
            nowMs: () => 10000,
          ),
        ),
      );
      await tester.pump();

      expect(
        tester.widget<IgnorePointer>(
          find.byKey(const ValueKey('performance_osd_panel')),
        ).ignoring,
        isTrue,
      );
      expect(
        tester.widget<IgnorePointer>(
          find.byKey(const ValueKey('network_osd_panel')),
        ).ignoring,
        isTrue,
      );
      expect(latest, isNull);
    });

    testWidgets('applies configured network OSD size preset', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SessionOsdOverlay(
            stats: sampleStats,
            settings: const OsmiumSettings(
              osdLevel: OsdLevel.off,
              showNetworkOsd: true,
              networkOsdSize: NetworkOsdSize.large,
            ),
            hasReceivedFirstFrame: true,
            pointerCaptureActive: false,
            layout: const RemoteOsdLayout(),
            onLayoutChanged: (_) {},
            nowMs: () => 10000,
          ),
        ),
      );
      await tester.pump();

      final size = tester.getSize(find.byKey(const ValueKey('network_osd_panel')));
      expect(size, const Size(278, 148));
    });
  });
}
