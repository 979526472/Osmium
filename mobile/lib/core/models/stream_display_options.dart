import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';

typedef StreamResolution = ({int width, int height});
typedef StreamDisplayOption<T extends Object> = ({
  StreamDisplaySource source,
  T? fixedValue,
});
typedef StreamDisplayOptions<T extends Object> = ({
  List<StreamDisplayOption<T>> choices,
  StreamDisplayOption<T> selected,
});

const _resolutionPresets = <StreamResolution>[
  (width: 1280, height: 720),
  (width: 1920, height: 1080),
  (width: 2560, height: 1440),
  (width: 3440, height: 1440),
  (width: 3840, height: 2160),
  (width: 5120, height: 2880),
  (width: 7680, height: 4320),
];

StreamDisplayOptions<T> _displayOptions<T extends Object>(
  StreamDisplaySource source,
  T current,
  List<T> presets, {
  required bool extendedDisplay,
}) => (
  choices: [
    (source: StreamDisplaySource.host, fixedValue: null),
    if (extendedDisplay)
      (source: StreamDisplaySource.controller, fixedValue: null),
    for (final preset in presets)
      (source: StreamDisplaySource.fixed, fixedValue: preset),
  ],
  selected: (
    source: source,
    fixedValue: source == StreamDisplaySource.fixed ? current : null,
  ),
);

extension StreamDisplaySettings on OsmiumSettings {
  OsmiumSettings forStreamSession({bool extendedDisplay = false}) {
    StreamDisplaySource normalize(StreamDisplaySource source) =>
        !extendedDisplay && source == StreamDisplaySource.controller
        ? StreamDisplaySource.host
        : source;
    final resolution =
        resolutionSource == StreamDisplaySource.fixed &&
            (desiredWidth <= 0 || desiredHeight <= 0)
        ? StreamDisplaySource.host
        : normalize(resolutionSource);
    final frameRate = normalize(frameRateSource);
    if (resolution == resolutionSource && frameRate == frameRateSource) {
      return this;
    }
    return copyWith(resolutionSource: resolution, frameRateSource: frameRate);
  }

  StreamDisplayOptions<StreamResolution> streamResolutionOptions({
    bool extendedDisplay = false,
  }) {
    final current = (width: desiredWidth, height: desiredHeight);
    final valid = current.width > 0 && current.height > 0;
    final presets = {..._resolutionPresets, if (valid) current}.toList()
      ..sort((a, b) => (a.width * a.height).compareTo(b.width * b.height));
    return _displayOptions(
      forStreamSession(extendedDisplay: extendedDisplay).resolutionSource,
      current,
      presets,
      extendedDisplay: extendedDisplay,
    );
  }

  StreamDisplayOptions<int> streamFrameRateOptions({
    bool extendedDisplay = false,
  }) => _displayOptions(
    forStreamSession(extendedDisplay: extendedDisplay).frameRateSource,
    desiredFps,
    ({...OsmiumConstants.fpsPresets, desiredFps}.toList()..sort()),
    extendedDisplay: extendedDisplay,
  );

  OsmiumSettings withStreamResolution(
    StreamDisplayOption<StreamResolution> option,
  ) => copyWith(
    resolutionSource: option.source,
    desiredWidth: option.fixedValue?.width,
    desiredHeight: option.fixedValue?.height,
  );

  OsmiumSettings withStreamFrameRate(StreamDisplayOption<int> option) =>
      copyWith(frameRateSource: option.source, desiredFps: option.fixedValue);
}
