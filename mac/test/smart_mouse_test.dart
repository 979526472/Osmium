import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/host_status.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';

void main() {
  test('HostSessionStatusDto parses smartMouse payload', () {
    final status = HostSessionStatusDto.fromJson({
      'mouseMode': 2,
      'activeDisplayIndex': 0,
      'smartMouse': {
        'sequence': 42,
        'displayIndex': 0,
        'mode': 2,
        'visibility': 2,
        'x': 0.5,
        'y': 0.25,
      },
    });
    expect(status.mouseMode, 2);
    expect(status.smartMouse, isNotNull);
    expect(status.smartMouse!.sequence, 42);
    expect(status.smartMouse!.mode, SmartMouseMode.relative);
    expect(status.smartMouse!.visibility, SmartMouseVisibility.hidden);
    expect(status.smartMouse!.x, 0.5);
    expect(status.smartMouse!.y, 0.25);
  });

  test('OsmiumSettings persists smartMouse preference', () {
    const s = OsmiumSettings(smartMouse: true);
    final restored = OsmiumSettings.fromJson(s.toJson());
    expect(restored.smartMouse, isTrue);
  });
}
