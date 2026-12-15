import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/host_status.dart';

void main() {
  group('HostSystemDisplayDto', () {
    test('parses envelope JSON with systemDisplay object', () {
      final dto = HostSystemDisplayDto.fromEnvelopeJson({
        'systemDisplay': {
          'index': 1,
          'token': 42,
          'scale': 150,
          'refreshRate': 144,
          'orientation': 3,
          'hdrSupported': true,
          'hdrEnabled': false,
          'scales': [100, 125, 150, 150, 0, -50],
          'refreshRates': [60, 120, 144, 144, 0],
          'orientations': [0, 1, 2, 3, 4, -1, 1],
        },
      });

      expect(dto, isNotNull);
      expect(dto!.isValid, isTrue);
      expect(dto.hasAnySetting, isTrue);
      expect(dto.index, 1);
      expect(dto.token, 42);
      expect(dto.scale, 150);
      expect(dto.refreshRate, 144);
      expect(dto.orientation, 3);
      expect(dto.hdrSupported, isTrue);
      expect(dto.hdrEnabled, isFalse);
      expect(dto.scales, [100, 125, 150]);
      expect(dto.refreshRates, [60, 120, 144]);
      expect(dto.orientations, [0, 1, 2, 3]);
    });

    test('returns null when token is zero or index is negative', () {
      expect(
        HostSystemDisplayDto.fromEnvelopeJson({
          'systemDisplay': {'index': 0, 'token': 0, 'scales': [100]},
        }),
        isNull,
      );
      expect(
        HostSystemDisplayDto.fromEnvelopeJson({
          'systemDisplay': {'index': -1, 'token': 99, 'scales': [100]},
        }),
        isNull,
      );
    });

    test('hasAnySetting requires >1 orientation when no other settings exist', () {
      final singleOrientation = HostSystemDisplayDto.fromJson({
        'index': 0,
        'token': 7,
        'orientation': 0,
        'orientations': [0],
      });
      expect(singleOrientation, isNotNull);
      expect(singleOrientation!.hasAnySetting, isFalse);

      final multiOrientation = HostSystemDisplayDto.fromJson({
        'index': 0,
        'token': 7,
        'orientation': 0,
        'orientations': [0, 2],
      });
      expect(multiOrientation!.hasAnySetting, isTrue);

      final hdrOnly = HostSystemDisplayDto.fromJson({
        'index': 0,
        'token': 7,
        'hdrSupported': true,
      });
      expect(hdrOnly!.hasAnySetting, isTrue);
    });

    test('maps DMDO orientations to clockwise quarter turns matching Windows', () {
      expect(HostSystemDisplayDto.clockwiseQuarterTurns(0), 0); // Default
      expect(HostSystemDisplayDto.clockwiseQuarterTurns(3), 1); // 90° CW
      expect(HostSystemDisplayDto.clockwiseQuarterTurns(2), 2); // 180°
      expect(HostSystemDisplayDto.clockwiseQuarterTurns(1), 3); // 90° CCW
    });

    test('equality compares lists structurally', () {
      final a = HostSystemDisplayDto.fromJson({
        'index': 0,
        'token': 11,
        'scale': 125,
        'scales': [100, 125],
        'refreshRates': [60, 120],
        'orientations': [0, 1],
      });
      final b = HostSystemDisplayDto.fromJson({
        'index': 0,
        'token': 11,
        'scale': 125,
        'scales': [100, 125],
        'refreshRates': [60, 120],
        'orientations': [0, 1],
      });
      final c = HostSystemDisplayDto.fromJson({
        'index': 0,
        'token': 11,
        'scale': 150,
        'scales': [100, 125],
        'refreshRates': [60, 120],
        'orientations': [0, 1],
      });
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('wire values match native ControlDisplaySettingsPayload', () {
      expect(HostDisplaySetting.scale.wireValue, 1);
      expect(HostDisplaySetting.refreshRate.wireValue, 2);
      expect(HostDisplaySetting.hdr.wireValue, 3);
      expect(HostDisplaySetting.orientation.wireValue, 4);
    });
  });
}
