import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/remote_session_profile.dart';

void main() {
  test('RemoteSessionProfile persists and clamps audioVolume', () {
    final profile = RemoteSessionProfile(audioMuted: false, audioVolume: 65);
    final json = profile.toJson();
    expect(json['audioVolume'], 65);

    final restored = RemoteSessionProfile.fromJson(json);
    expect(restored.audioVolume, 65);
    expect(restored.audioMuted, isFalse);

    final clampedHigh = RemoteSessionProfile.fromJson({'audioVolume': 180});
    expect(clampedHigh.audioVolume, 100);

    final clampedLow = RemoteSessionProfile.fromJson({'audioVolume': -15});
    expect(clampedLow.audioVolume, 0);
  });
}
