import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/host_status.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';

void main() {
  test('SessionStatsSnapshot decodes HDR, YUV 4:4:4, and 4:2:0 fallback flags', () {
    const base = SessionStatsSnapshot();
    expect(base.isHdr, isFalse);
    expect(base.isYuv444, isFalse);
    expect(base.yuv420FallbackActive, isFalse);

    const active = SessionStatsSnapshot(colorFlags: 0x01 | 0x02);
    expect(active.isHdr, isTrue);
    expect(active.isYuv444, isTrue);
    expect(active.yuv420FallbackActive, isFalse);

    const fallback = SessionStatsSnapshot(colorFlags: 0x100);
    expect(fallback.isYuv444, isFalse);
    expect(fallback.yuv420FallbackActive, isTrue);
  });

  test('OsmiumSettings persists enableYuv444 and scales recommended bitrate', () {
    const standard = OsmiumSettings(enableYuv444: false);
    final highChroma = standard.copyWith(enableYuv444: true);
    final restored = OsmiumSettings.fromJson(highChroma.toJson());
    expect(restored.enableYuv444, isTrue);
    expect(
      OsmiumSettings.recommendedBitrateKbps(1920, 1080, 60, yuv444: true),
      greaterThan(
        OsmiumSettings.recommendedBitrateKbps(1920, 1080, 60, yuv444: false),
      ),
    );
  });
}
