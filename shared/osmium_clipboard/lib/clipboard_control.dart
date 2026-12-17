import 'dart:typed_data';

import 'clipboard_codec.dart';

/// The control header used for file clipboard offers and range requests.
Uint8List clipboardPacket(
  int kind,
  int revision,
  int request, [
  Uint8List? payload,
]) {
  const headerSize = 9;
  final packet = Uint8List(headerSize + (payload?.length ?? 0));
  ByteData.sublistView(packet)
    ..setUint8(0, kind)
    ..setUint32(1, revision, Endian.little)
    ..setUint32(5, request, Endian.little);
  if (payload != null) packet.setAll(headerSize, payload);
  return packet;
}

class ClipboardStamp {
  ClipboardStamp(this.copiedAt, Uint8List source, this.copyId)
    : source = Uint8List.fromList(source).asUnmodifiableView();

  static const sourceBytes = 16;
  static const headerBytes = 32;

  final int copiedAt;
  final Uint8List source;
  final int copyId;

  static bool validSource(Uint8List bytes) =>
      bytes.length == sourceBytes && bytes.any((byte) => byte != 0);

  bool matchesSource(Uint8List? other) => sameSource(source, other);

  static bool sameSource(Uint8List first, Uint8List? other) {
    if (other == null || !validSource(other) || first.length != sourceBytes)
      return false;
    for (var index = 0; index < sourceBytes; index++) {
      if (first[index] != other[index]) return false;
    }
    return true;
  }

  Uint8List encode() {
    final bytes = Uint8List(headerBytes);
    ByteData.sublistView(bytes)
      ..setUint64(0, copiedAt, Endian.little)
      ..setUint64(24, copyId, Endian.little);
    bytes.setRange(8, 24, source);
    return bytes;
  }

  static ClipboardStamp? decode(Uint8List bytes, {int offset = 0}) {
    if (offset < 0 || bytes.length - offset < headerBytes) return null;
    final source = Uint8List.sublistView(bytes, offset + 8, offset + 24);
    final data = ByteData.sublistView(bytes, offset, offset + headerBytes);
    final copiedAt = data.getUint64(0, Endian.little);
    if (!validSource(source) || copiedAt < 0) return null;
    return ClipboardStamp(copiedAt, source, data.getUint64(24, Endian.little));
  }
}

// In an acknowledgement, distinguish explicit denial from missing file support.
const hostClipboardDeniedFlag = 0x10;
const hostClipboardAllowedFlag = 0x20;
const desktopWallpaperCapability = 0x80;

typedef ClipboardPeer = ({
  Uint8List source,
  int features,
  int capabilities,
  int limitMiB,
});

Uint8List clipboardFeaturePacket(
  int offset, int capabilities, int limitMiB, int features, Uint8List? source,
) {
  final packet = Uint8List(offset + 3 + (source?.length ?? 0));
  packet[offset] = capabilities;
  packet[offset + 1] = limitMiB;
  if (source != null) {
    packet[offset + 2] = features;
    packet.setAll(offset + 3, source);
  }
  return packet;
}

ClipboardPeer? readClipboardPeer(Uint8List packet, int offset, Uint8List? boundSource) {
  final first = offset + 3;
  final end = first + ClipboardStamp.sourceBytes;
  if (packet.length < end || (packet[offset + 2] & 0x08) == 0) return null;
  final source = Uint8List.sublistView(packet, first, end);
  if (!ClipboardStamp.validSource(source) ||
      (boundSource != null && !ClipboardStamp.sameSource(boundSource, source))) {
    return null;
  }
  final limit = packet[offset + 1];
  return (
    source: boundSource ?? Uint8List.fromList(source).asUnmodifiableView(),
    features: packet[offset + 2],
    capabilities: packet[offset],
    limitMiB: limit >= 1 && limit <= 64 ? limit : 5,
  );
}

enum ClipboardReceipt { synced, cancelled, failed }

/// Tracks the most recent copy from each connected source across direct sessions.
abstract final class ClipboardCopyHistory {
  static final _copies = <String, (int time, int id)>{};

  static bool supersedes(ClipboardStamp stamp) {
    final copy = _copies[String.fromCharCodes(stamp.source)];
    return copy != null && (copy.$2 == stamp.copyId ||
        copy.$1 > stamp.copiedAt ||
        (copy.$1 == stamp.copiedAt && copy.$2 > stamp.copyId));
  }

  static void remember(ClipboardStamp stamp) {
    _copies[String.fromCharCodes(stamp.source)] = (stamp.copiedAt, stamp.copyId);
  }

  static void clear(Uint8List source) =>
      _copies.remove(String.fromCharCodes(source));
}

/// Per-peer raw clipboard synchronization with one effective byte limit.
class ClipboardExchange {
  ClipboardExchange({
    required this.enabled,
    required this.body,
    required this.status,
  }) : received = ClipboardReceiver((phase) => status(false, phase));

  final ClipboardReceiver received;
  final bool Function() enabled;
  final Future<ClipboardReceipt> Function(
    Uint8List bytes,
    bool Function() allowed,
  )
  body;
  final void Function(bool outgoing, String phase) status;
  int _generation = 0;

  static const maxBytes = ClipboardRawManifest.maxBytes;

  /// AUX Start carries framed length. The exact raw limit is reapplied when
  /// decoding the complete item, after its stamp and manifest are validated.
  static int rawPacketLimit(int rawByteLimit) => rawByteLimit <= 0
      ? 0
      : rawByteLimit.clamp(0, maxBytes) +
            ClipboardStamp.headerBytes +
            ClipboardRawManifest.headerBytes +
            ClipboardRawManifest.maxMetadataBytes;

  void clear() => _generation++;

  Future<bool> copyRaw(
    Map<Object?, Object?> snapshot, {
    required ClipboardStamp stamp,
    required int inlineLimit,
    required bool Function() current,
    Future<bool> Function()? ownsClipboard,
  }) async {
    if (!enabled() || !current()) return false;
    final generation = ++_generation;
    bool stillCurrent() => generation == _generation && enabled() && current();

    final item = ClipboardRawManifest.encodeSnapshot(
      snapshot, stamp.encode(), inlineLimit.clamp(0, maxBytes),
    );
    final bytes = item.bytes;
    if (bytes == null) {
      status(true, item.tooLarge ? 'tooLarge' : 'failed');
      return false;
    }
    ClipboardReceipt receipt = ClipboardReceipt.failed;
    try {
      if (ownsClipboard != null && !await ownsClipboard()) return false;
      if (!stillCurrent()) return false;
      status(true, 'transferring');
      receipt = await body(bytes, stillCurrent);
    } on Exception {
      // Native access can end while reading the clipboard.
    }
    if (stillCurrent()) status(true, receipt.name);
    return receipt == ClipboardReceipt.synced;
  }
}

typedef ClipboardWrite = Future<bool?> Function(
  Map<String, Uint8List> formats,
  ClipboardStamp stamp,
  int revision,
  bool Function() current,
);

class ClipboardReceiver {
  static Future<void> _pendingWrite = Future.value();

  static Future<T> ordered<T>(Future<T> Function() action) {
    final result = _pendingWrite.then((_) => action());
    _pendingWrite = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  ClipboardReceiver(this._emit);
  final void Function(String phase) _emit;
  int? latestTransfer;

  bool beginTransfer(int id) {
    final latest = latestTransfer;
    if (latest != null && (id - latest).toSigned(32) <= 0) return false;
    latestTransfer = id;
    _emit('transferring');
    return true;
  }

  void endTransfer(int id, String phase) {
    if (id == latestTransfer) _emit(phase);
  }

  Future<ClipboardReceipt> deliver(
    int transfer,
    Uint8List bytes,
    Future<int?>? revision, {
    required Uint8List? source,
    required int limit,
    required bool Function() active,
    required ClipboardWrite? write,
  }) async {
    if (write == null || source == null) return ClipboardReceipt.failed;
    final stamp = ClipboardStamp.decode(bytes);
    if (stamp == null || !stamp.matchesSource(source)) return ClipboardReceipt.failed;
    final formats = ClipboardRawManifest.decodePacket(
      Uint8List.sublistView(bytes, ClipboardStamp.headerBytes), rawLimit: limit,
    );
    if (formats == null) return ClipboardReceipt.failed;
    bool current() => active() && transfer == latestTransfer;
    try {
      final expected = await revision;
      if (!current()) return ClipboardReceipt.cancelled;
      if (expected == null) return ClipboardReceipt.failed;
      return await ordered(() async {
        if (!current() || ClipboardCopyHistory.supersedes(stamp)) return ClipboardReceipt.cancelled;
        final result = await write(formats, stamp, expected, current);
        if (result != false && current()) ClipboardCopyHistory.remember(stamp);
        return switch (result) {
          true => ClipboardReceipt.synced,
          false => ClipboardReceipt.failed,
          null => ClipboardReceipt.cancelled,
        };
      });
    } on Exception {
      return ClipboardReceipt.failed;
    }
  }
}
