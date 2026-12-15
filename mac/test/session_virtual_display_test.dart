import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/host_status.dart';

void main() {
  group('HostSessionVirtualDisplayDto', () {
    test('validates modes identically to Windows IsValidVirtualDisplayMode', () {
      expect(HostSessionVirtualDisplayDto.isValidMode(1920, 1080, 60), isTrue);
      expect(HostSessionVirtualDisplayDto.isValidMode(3840, 2160, 240), isTrue);
      expect(HostSessionVirtualDisplayDto.isValidMode(2160, 3840, 120), isTrue);
      expect(HostSessionVirtualDisplayDto.isValidMode(320, 320, 30), isTrue);

      // Odd dimensions rejected
      expect(HostSessionVirtualDisplayDto.isValidMode(1921, 1080, 60), isFalse);
      expect(HostSessionVirtualDisplayDto.isValidMode(1920, 1081, 60), isFalse);
      // Below minimum or above max bounds
      expect(HostSessionVirtualDisplayDto.isValidMode(318, 1080, 60), isFalse);
      expect(HostSessionVirtualDisplayDto.isValidMode(3842, 2160, 60), isFalse);
      expect(HostSessionVirtualDisplayDto.isValidMode(2162, 2162, 60), isFalse);
      // Refresh rate out of [30, 240]
      expect(HostSessionVirtualDisplayDto.isValidMode(1920, 1080, 29), isFalse);
      expect(HostSessionVirtualDisplayDto.isValidMode(1920, 1080, 241), isFalse);
    });

    test('parses sessionVirtualDisplay in HostSessionStatusDto and synthesizes missing display entry', () {
      final status = HostSessionStatusDto.fromJson({
        'activeDisplayIndex': 2,
        'displays': [
          {
            'index': 0,
            'width': 2560,
            'height': 1440,
            'refreshRate': 144,
            'isPrimary': true,
            'name': 'DISPLAY1',
            'deviceName': 'Dell',
          },
        ],
        'sessionVirtualDisplay': {
          'ready': true,
          'requestId': 7,
          'result': 1,
          'index': 2,
          'width': 1920,
          'height': 1080,
          'refreshRate': 120,
          'streamFailed': false,
        },
      });

      final vd = status.sessionVirtualDisplay;
      expect(vd, isNotNull);
      expect(vd!.ready, isTrue);
      expect(vd.exists, isTrue);
      expect(vd.requestId, 7);
      expect(vd.result, SessionVirtualDisplayResult.created);
      expect(vd.index, 2);
      expect(status.isViewingSessionVirtualDisplay, isTrue);
      expect(status.displays.length, 2);
      expect(status.displays.last.index, 2);
      expect(status.displays.last.width, 1920);
      expect(status.displays.last.height, 1080);
      expect(status.displays.last.refreshRate, 120);
    });

    test('does not duplicate display entry when host already lists the virtual screen', () {
      final status = HostSessionStatusDto.fromJson({
        'activeDisplayIndex': 0,
        'displays': [
          {
            'index': 0,
            'width': 1920,
            'height': 1080,
            'refreshRate': 60,
            'isPrimary': true,
            'name': 'DISPLAY1',
            'deviceName': 'Primary',
          },
          {
            'index': 1,
            'width': 2560,
            'height': 1600,
            'refreshRate': 90,
            'isPrimary': false,
            'name': 'DISPLAY2',
            'deviceName': 'Virtual',
          },
        ],
        'sessionVirtualDisplay': {
          'ready': true,
          'requestId': 3,
          'result': 1,
          'index': 1,
          'width': 2560,
          'height': 1600,
          'refreshRate': 90,
          'streamFailed': false,
        },
      });

      expect(status.displays.length, 2);
      expect(status.isViewingSessionVirtualDisplay, isFalse);
    });

    test('maps all wire result codes', () {
      expect(SessionVirtualDisplayResult.fromWire(0), SessionVirtualDisplayResult.none);
      expect(SessionVirtualDisplayResult.fromWire(1), SessionVirtualDisplayResult.created);
      expect(SessionVirtualDisplayResult.fromWire(2), SessionVirtualDisplayResult.removed);
      expect(SessionVirtualDisplayResult.fromWire(3), SessionVirtualDisplayResult.invalidMode);
      expect(SessionVirtualDisplayResult.fromWire(4), SessionVirtualDisplayResult.driverUnavailable);
      expect(SessionVirtualDisplayResult.fromWire(5), SessionVirtualDisplayResult.failed);
      expect(SessionVirtualDisplayResult.fromWire(6), SessionVirtualDisplayResult.restricted);
      expect(SessionVirtualDisplayResult.fromWire(99), SessionVirtualDisplayResult.none);
    });
  });
}
