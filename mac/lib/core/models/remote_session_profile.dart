import 'dart:convert';

import 'osmium_settings.dart';

/// Choices made while controlling one host, restored on the next session with it.
class RemoteSessionProfile {
  RemoteSessionProfile({
    Map<String, dynamic>? settings,
    this.displayIndex,
    this.displayKey,
    this.privacyScreen,
    this.audioMuted,
    this.audioVolume,
    this.virtualSpeaker,
    this.micEnabled,
    this.orientationMode,
  }) : settings = settings ?? {};

  /// Only the [OsmiumSettings] JSON keys changed during sessions with this host.
  final Map<String, dynamic> settings;
  int? displayIndex;
  String? displayKey;
  bool? privacyScreen;
  bool? audioMuted;
  int? audioVolume;
  bool? virtualSpeaker;
  bool? micEnabled;
  int? orientationMode;

  OsmiumSettings apply(OsmiumSettings base) => settings.isEmpty
      ? base
      : OsmiumSettings.fromJson({...base.toJson(), ...settings});

  /// Settings JSON entries in [next] that differ from [prev].
  static Map<String, dynamic> diff(OsmiumSettings prev, OsmiumSettings next) {
    final a = prev.toJson();
    return {
      for (final e in next.toJson().entries)
        if (jsonEncode(a[e.key]) != jsonEncode(e.value)) e.key: e.value,
    };
  }

  Map<String, dynamic> toJson() => {
    'settings': settings,
    'displayIndex': ?displayIndex,
    'displayKey': ?displayKey,
    'privacyScreen': ?privacyScreen,
    'audioMuted': ?audioMuted,
    'audioVolume': ?audioVolume,
    'virtualSpeaker': ?virtualSpeaker,
    'micEnabled': ?micEnabled,
    'orientationMode': ?orientationMode,
  };

  factory RemoteSessionProfile.fromJson(Map<String, dynamic> json) =>
      RemoteSessionProfile(
        settings: json['settings'] is Map
            ? Map<String, dynamic>.from(json['settings'] as Map)
            : null,
        displayIndex: (json['displayIndex'] as num?)?.toInt(),
        displayKey: json['displayKey'] as String?,
        privacyScreen: json['privacyScreen'] as bool?,
        audioMuted: json['audioMuted'] as bool?,
        audioVolume: (json['audioVolume'] as num?)?.toInt().clamp(0, 100),
        virtualSpeaker: json['virtualSpeaker'] as bool?,
        micEnabled: json['micEnabled'] as bool?,
        orientationMode: (json['orientationMode'] as num?)?.toInt(),
      );
}
