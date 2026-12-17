enum SessionVirtualDisplayResult {
  none(0),
  created(1),
  removed(2),
  invalidMode(3),
  driverUnavailable(4),
  failed(5),
  restricted(6);

  const SessionVirtualDisplayResult(this.wireValue);
  final int wireValue;

  static SessionVirtualDisplayResult fromWire(int? value) => switch (value) {
    1 => SessionVirtualDisplayResult.created,
    2 => SessionVirtualDisplayResult.removed,
    3 => SessionVirtualDisplayResult.invalidMode,
    4 => SessionVirtualDisplayResult.driverUnavailable,
    5 => SessionVirtualDisplayResult.failed,
    6 => SessionVirtualDisplayResult.restricted,
    _ => SessionVirtualDisplayResult.none,
  };
}

class HostSessionVirtualDisplayDto {
  const HostSessionVirtualDisplayDto({
    this.ready = false,
    this.standardSupported = true,
    this.superSupported = false,
    this.exclusive = false,
    this.requestId = 0,
    this.result = SessionVirtualDisplayResult.none,
    this.index = -1,
    this.width = 0,
    this.height = 0,
    this.refreshRate = 0,
    this.streamFailed = false,
  });

  final bool ready;
  final bool standardSupported;
  final bool superSupported;
  final bool exclusive;
  final int requestId;
  final SessionVirtualDisplayResult result;
  final int index;
  final int width;
  final int height;
  final int refreshRate;
  final bool streamFailed;

  bool get exists => width > 0 && height > 0;

  bool get canOfferSuperScreen => superSupported && (!exists || exclusive);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HostSessionVirtualDisplayDto &&
          ready == other.ready &&
          standardSupported == other.standardSupported &&
          superSupported == other.superSupported &&
          exclusive == other.exclusive &&
          requestId == other.requestId &&
          result == other.result &&
          index == other.index &&
          width == other.width &&
          height == other.height &&
          refreshRate == other.refreshRate &&
          streamFailed == other.streamFailed;

  @override
  int get hashCode => Object.hash(
    ready,
    standardSupported,
    superSupported,
    exclusive,
    requestId,
    result,
    index,
    width,
    height,
    refreshRate,
    streamFailed,
  );

  static const maxPixelsPerSecond = 3840 * 2160 * 144;

  static bool isValidSuperMode(int width, int height, int refreshRate) =>
      isValidMode(width, height, refreshRate) &&
      width * height * refreshRate <= maxPixelsPerSecond;

  static bool isValidMode(int width, int height, int refreshRate) {
    final shorter = width < height ? width : height;
    final longer = width > height ? width : height;
    return shorter >= 320 &&
        shorter <= 2160 &&
        longer <= 3840 &&
        width.isEven &&
        height.isEven &&
        refreshRate >= 30 &&
        refreshRate <= 240;
  }

  static HostSessionVirtualDisplayDto? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    return HostSessionVirtualDisplayDto(
      ready: raw['ready'] == true,
      standardSupported: raw['standardSupported'] != false,
      superSupported: raw['superSupported'] == true,
      exclusive: raw['exclusive'] == true,
      requestId: (raw['requestId'] as num?)?.toInt() ?? 0,
      result: SessionVirtualDisplayResult.fromWire(
        (raw['result'] as num?)?.toInt(),
      ),
      index: (raw['index'] as num?)?.toInt() ?? -1,
      width: (raw['width'] as num?)?.toInt() ?? 0,
      height: (raw['height'] as num?)?.toInt() ?? 0,
      refreshRate: (raw['refreshRate'] as num?)?.toInt() ?? 0,
      streamFailed: raw['streamFailed'] == true,
    );
  }
}
