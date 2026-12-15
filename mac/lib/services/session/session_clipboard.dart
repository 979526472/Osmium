import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:osmium_clipboard/clipboard_control.dart' show ClipboardReceiver;
import 'package:osmium_clipboard/clipboard_source.dart';

import '../engine/platform_bridge.dart';
import 'aux_channel.dart';
import 'received_file_folders.dart';

typedef _ClipboardFileOffer = ({
  int local,
  int remote,
  ClipboardFileManifest manifest,
  ClipboardStamp stamp,
});

typedef ClipboardStatus = ({String phase, bool incoming, bool file});

class SessionClipboard {
  SessionClipboard({
    required this._platform,
    required this._channel,
    required this._canShare,
    required this._canWatch,
    void Function()? onChanged,
  }) : _onChanged = onChanged {
    _channel.readClipboardRevision = () => ClipboardReceiver.ordered(_platform.readClipboardRevision);
    _channel.writeClipboard = _writeIncoming;
    _channel.clipboardContentChanged = (outgoing, phase) =>
        _setStatus(phase, incoming: !outgoing, file: false);
    _channel.onClipboardSourceDisconnected = (source) {
      unawaited(ClipboardReceiver.ordered(() async {
        if (!ClipboardSourceLease.isConnected(source)) {
          ClipboardCopyHistory.clear(source);
          await _platform.clearSessionClipboard(source);
        }
      }));
    };
    _channel.outgoingClipboardFileStatus = (phase) {
      _setStatus(phase, incoming: false, file: true);
    };
    _channel.outgoingClipboardFileProgress =
        (phase, progress) => _setFileProgress(phase, progress, incoming: false);
    _channel.onClipboardSharingChanged = (enabled) {
      _resetSelection(enabled);
      _fileStatus = null;
      _latestFile = null;
      contentStatus = null;
      _onChanged?.call();
    };
    if (_channel.canSendClipboard) _resetSelection(true);
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _poll());
    unawaited(_enableNativeClipboardFiles());
  }

  final PlatformBridge _platform;
  final AuxTransferChannel _channel;
  final bool Function() _canShare;
  final bool Function() _canWatch;
  final void Function()? _onChanged;

  ClipboardStatus? _fileStatus;
  ClipboardStatus? contentStatus;
  final _activeFiles = <ClipboardFileProgress, ClipboardStatus>{};
  ClipboardFileProgress? _latestFile;
  final _progressClock = Stopwatch()..start();

  ClipboardFileProgress? get fileProgress =>
      _activeFiles.keys.firstOrNull ?? _latestFile;
  ClipboardStatus? get fileStatus => _activeFiles.values.firstOrNull ?? _fileStatus;

  void _setStatus(String phase, {required bool incoming, required bool file}) {
    if (_timer == null) return;
    final status = (phase: phase, incoming: incoming, file: file);
    if (file) {
      _fileStatus = status;
      if (phase == 'offered') _latestFile = null;
    } else {
      contentStatus = status;
    }
    _onChanged?.call();
  }

  void _setFileProgress(String phase, ClipboardFileProgress progress, {required bool incoming}) {
    if (_timer == null) return;
    final status = (phase: phase, incoming: incoming, file: true);
    if (phase == 'transferring') {
      final first = !_activeFiles.containsKey(progress);
      _activeFiles[progress] = status;
      if (!first && _progressClock.elapsedMilliseconds < 150) return;
    } else {
      _activeFiles.remove(progress);
      _latestFile = progress;
      _fileStatus = status;
    }
    _progressClock.reset();
    _onChanged?.call();
  }

  static int _localOfferSerial = 0;
  ({int remote, int? expected})? _lastFileOffer;
  _ClipboardFileOffer? _incomingOffer;
  _ClipboardFileOffer? _publishingOffer;
  ClipboardFileProgress? _displayedDownload;
  final _finderDownloads = <String, Completer<void>>{};
  StreamSubscription<Map<Object?, Object?>>? _clipboardFileEvents;
  bool _hasFinderPaste = false;

  bool get hostClipboardDenied => _channel.hostClipboardDenied;
  bool get hostConfirmed => _channel.clipboardPeerReady && _channel.hostClipboardAllowed;
  bool get hasFileOffer => _incomingOffer != null && _canReceiveClipboardFiles;
  Object? get pendingFileOfferToken => Platform.isLinux && hasFileOffer ? _incomingOffer : null;
  String? get pendingFileOfferName => hasFileOffer ? _incomingOffer!.manifest.roots.first : null;

  bool get _canReceiveClipboardFiles => _active && _channel.canReceiveClipboardFiles;

  void _setIncomingFileStatus(String phase) {
    _setStatus(phase, incoming: true, file: true);
  }

  void _fileOfferChanged() {
    if (_timer == null) return;
    if (_displayedDownload == null) {
      _setIncomingFileStatus(hasFileOffer ? 'offered' : 'expired');
    } else {
      _onChanged?.call();
    }
  }

  Future<void> _enableNativeClipboardFiles() async {
    _hasFinderPaste = await _platform.clipboardFilePasteAvailable();
    if (_timer == null) return;
    if (Platform.isMacOS && !_hasFinderPaste) return;
    if (_hasFinderPaste) {
      _clipboardFileEvents = _platform.clipboardFileEvents.listen(
        (event) => unawaited(_pasteRequested(event)),
      );
    }
    _channel.enableNativeClipboardFiles(_publishFileOffer);
  }

  Future<void> _withdrawNativeOffer(_ClipboardFileOffer offer) async {
    if (_hasFinderPaste) await _platform.withdrawClipboardFileOffer(offer.local);
  }

  Future<bool> _publishFileOffer(
    int remote, Uint8List? bytes, int? expected, ClipboardStamp? stamp, bool Function() receiving,
  ) => ClipboardReceiver.ordered(() async {
    if (_timer == null || !receiving()) return false;
    final previous = _incomingOffer;
    final last = _lastFileOffer;
    if (last != null && (remote - last.remote).toSigned(32) < 0) return bytes == null;
    final manifest = bytes == null ? null : ClipboardFileManifest.parse(bytes);
    if (bytes != null && manifest == null) return false;
    // Retries must not acquire a new pasteboard revision after a local copy.
    final attempt = last != null && last.remote == remote ? last : (remote: remote, expected: expected);
    _lastFileOffer = attempt;
    _ClipboardFileOffer? next;
    if (manifest != null) {
      if (!_canReceiveClipboardFiles || stamp == null) return false;
      if (previous != null && previous.stamp.copyId == stamp.copyId &&
          previous.stamp.matchesSource(stamp.source)) {
        if (!previous.manifest.matches(manifest)) return false;
        final retry = (local: previous.local, remote: remote, manifest: manifest, stamp: previous.stamp);
        _incomingOffer = retry;
        return true;
      }
      if (ClipboardCopyHistory.supersedes(stamp)) return false;
      final local = ++_localOfferSerial;
      final offer = (local: local, remote: remote, manifest: manifest, stamp: stamp);
      if (!_hasFinderPaste) {
        next = offer;
      } else {
        if (expected == null || expected != attempt.expected) return false;
        // Only publishing needs focus. Finder reads the offer after taking focus.
        if (!_canWatch()) return false;
        _publishingOffer = offer;
        int? result;
        try {
          result = await _platform.publishClipboardFileOffer(
            local, manifest.nativeEntries, expected, stamp: stamp.encode(),
          );
        } finally {
          _publishingOffer = null;
        }
        if (!_canReceiveClipboardFiles || !receiving()) {
          if (result == 1) {
            if (previous != null && identical(_incomingOffer, previous)) {
              _incomingOffer = null;
              _fileOfferChanged();
            }
            await _withdrawNativeOffer(offer);
          }
          return false;
        }
        if (result == 1) next = offer;
      }
    }
    _incomingOffer = next;
    if (next != null) ClipboardCopyHistory.remember(next.stamp);
    if (previous != null) await _withdrawNativeOffer(previous);
    _fileOfferChanged();
    return bytes == null || next != null;
  });

  _ClipboardFileOffer? _finderOffer(Object? revision) {
    final current = _incomingOffer;
    if (current?.local == revision) return current;
    final publishing = _publishingOffer;
    return publishing?.local == revision ? publishing : null;
  }

  Future<void> _pasteRequested(Map<Object?, Object?> event) async {
    final request = event['requestID'];
    if (request is! String) return;
    if (event['type'] == 'clipboardFileCancel') {
      _finderDownloads.remove(request)?.complete();
      return;
    }
    if (event['type'] != 'clipboardFilePaste') return;
    final offer = _finderOffer(event['offerRevision']);
    if (offer == null) return; // Another session owns this native offer.
    final root = event['stagingRoot'];
    if (root is String) {
      if (!_canReceiveClipboardFiles) {
        await _platform.completeClipboardFilePaste(request, false);
        return;
      }
      if (!await _platform.claimClipboardFilePaste(request)) return;
      var ready = false;
      try {
        ready = await _downloadFiles(
          offer, Directory(root), () => _platform.completeClipboardFilePaste(request, true),
        );
      } finally {
        if (!ready) await _platform.completeClipboardFilePaste(request, false);
      }
      return;
    }
    final index = event['index'];
    if (index is! int) return;
    if (!_canReceiveClipboardFiles || index < 0 || index >= offer.manifest.entries.length) {
      await _platform.completeClipboardFilePaste(request, false);
      return;
    }
    if (_finderDownloads.containsKey(request)) return;
    final (size, isDirectory) = offer.manifest.entries.values.elementAt(index);
    if (isDirectory) {
      await _platform.completeClipboardFilePaste(request, false);
      return;
    }

    final cancel = _finderDownloads[request] = Completer<void>();
    final progress = ClipboardFileProgress(offer.manifest);
    _displayedDownload = progress;
    _setFileProgress('transferring', progress, incoming: true);
    var finished = false;
    var succeeded = false;
    try {
      final read = await _channel.requestClipboardFile(offer.remote, index, size, (bytes) async {
        if (!await _platform.appendClipboardFilePaste(request, bytes)) return false;
        progress.record(index, progress.bytesFor(index), bytes.length);
        _setFileProgress('transferring', progress, incoming: true);
        return !cancel.isCompleted;
      }, cancel.future);
      finished = true;
      succeeded = await _platform.completeClipboardFilePaste(request, read && !cancel.isCompleted);
    } finally {
      _finderDownloads.remove(request);
      if (!cancel.isCompleted) cancel.complete();
      if (!finished) await _platform.completeClipboardFilePaste(request, false);
      if (identical(_displayedDownload, progress)) {
        _displayedDownload = null;
      }
      _setFileProgress(succeeded ? 'synced' : 'failed', progress, incoming: true);
    }
  }

  Future<bool> pasteFilesToDirectory(String absoluteDirectory, {Object? expectedOfferToken}) async {
    final offer = _incomingOffer;
    if (!Platform.isLinux) return false;
    if (offer == null || !_canReceiveClipboardFiles ||
        (expectedOfferToken != null && expectedOfferToken != offer) ||
        !absoluteDirectory.startsWith('/')) return false;
    Directory? staging;
    try {
      final target = await Directory(absoluteDirectory).resolveSymbolicLinks();
      final directory = staging = await Directory(target).createTemp('.osmium-receive-');
      if (offer != _incomingOffer) return false;
      final saved = await _downloadFiles(
        offer,
        directory,
        () => _platform.publishStagedClipboardFiles(
          target, directory.path.split('/').last, offer.manifest.roots,
        ),
      );
      if (saved) {
        ReceivedFileFolders.reveal('${target == '/' ? '' : target}/${offer.manifest.roots.first}');
      }
      return saved;
    } on FileSystemException {
      _setIncomingFileStatus('failed');
      return false;
    } finally {
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException {
        // The staging directory may already have been removed.
      }
    }
  }

  Future<bool> _downloadFiles(
    _ClipboardFileOffer offer,
    Directory staging,
    Future<bool> Function() publish,
  ) async {
    if (!_canReceiveClipboardFiles) return false;
    late final ClipboardFileDownload download;
    download = ClipboardFileDownload(offer.manifest, staging, publish,
      onProgress: () => _setFileProgress('transferring', download.progress, incoming: true),
    );
    _displayedDownload = download.progress;
    _setFileProgress('transferring', download.progress, incoming: true);
    var succeeded = false;
    try {
      succeeded = await _channel.requestClipboardFiles(offer.remote, download);
      return succeeded;
    } finally {
      if (identical(_displayedDownload, download.progress)) {
        _displayedDownload = null;
      }
      _setFileProgress(succeeded ? 'synced' : 'failed', download.progress, incoming: true);
    }
  }

  // A different clipboard manager may replace our stamp with a fresh revision.
  // Only compare plain text. A change of formatting must still be delivered.
  Digest? _lastText;
  final _textAge = Stopwatch()..start();

  static Digest? _textDigest(Object? formats) {
    if (formats is! Map) return null;
    for (final key in formats.keys) {
      if (key != 'text/plain;charset=utf-8' && key != 'text/plain' && key != 'win32:CF_UNICODETEXT') return null;
    }
    final bytes = formats['text/plain;charset=utf-8'] ?? formats['text/plain'];
    return bytes is Uint8List && bytes.isNotEmpty ? sha256.convert(bytes) : null;
  }

  Future<bool?> _writeIncoming(
    Map<String, Uint8List> formats,
    ClipboardStamp origin,
    int expected,
    bool Function() current,
  ) async {
    if (!_active || !_canWatch() || !current()) return false;
    final result = await _platform.writeSessionClipboard(
      {'formats': formats}, expectedRevision: expected, stamp: origin.encode(),
    );
    if (result == true) {
      _lastText = _textDigest(formats);
      _textAge.reset();
    }
    return result;
  }

  Timer? _timer;
  Future<int?>? _initialRevision;
  int? _revision;
  int? _observedRevision;
  bool _polling = false;
  int _generation = 0;
  ({int revision, int attempts})? _readRetry;
  static const _maxAttempts = 3;

  bool get _active => _timer != null && _canShare();

  // Capture the baseline at the policy edge, even for toggles between polls.
  void _resetSelection(bool enabled) {
    _lastText = null;
    _generation++;
    _initialRevision = enabled ? _platform.readClipboardRevision() : null;
    _revision = null;
    _observedRevision = null;
    _readRetry = null;
  }

  void _withdrawSelection() {
    _channel.withdrawClipboardContent();
    _channel.withdrawClipboardFiles();
  }

  Future<Map<Object?, Object?>?> _readSnapshot({required bool watch, bool manual = false}) =>
      _platform.readSessionClipboard(
        previousRevision: manual ? null : _revision,
        manual: manual,
        includeTextAndImage: watch,
        includeFiles: watch && !manual && _channel.canSendClipboardFiles,
        maxBytes: _channel.clipboardInlineLimit,
      );

  Future<void> _poll() async {
    final offer = _incomingOffer;
    if (!_canReceiveClipboardFiles && offer != null) {
      _incomingOffer = null;
      unawaited(_withdrawNativeOffer(offer));
      _fileOfferChanged();
    }
    if (!_active || !_channel.canSendClipboard) {
      _withdrawSelection();
      _resetSelection(false);
      return;
    }
    if (!_channel.canSendClipboardFiles) {
      _channel.withdrawClipboardFiles();
    }
    if (_polling || !_channel.clipboardPeerReady) return;
    _polling = true;
    final readGeneration = _generation;
    try {
      if (_initialRevision case final initial?) {
        final revision = await initial;
        if (!_active || readGeneration != _generation) return;
        _revision ??= revision;
        _initialRevision = null;
      }
      final watch = _canWatch();
      final snapshot = await _readSnapshot(watch: watch);
      if (!_active || readGeneration != _generation || snapshot == null) return;
      if (snapshot['unavailable'] == true) {
        if (_revision != null) _generation++;
        _revision = null;
        _channel.pauseClipboardContent();
        _channel.withdrawClipboardFiles();
        return;
      }
      final revision = snapshot['revision'] as int?;
      if (revision == null) return;
      _revision ??= revision;
      if (!watch || !_canWatch()) {
        if (_observedRevision == revision) return;
        _observedRevision = revision;
        _generation++;
        _withdrawSelection();
        return;
      }
      _observedRevision = revision;
      if (revision == _revision) return;
      if (snapshot['retry'] == true) {
        final previous = _readRetry;
        final attempts = previous != null && previous.revision == revision
            ? previous.attempts + 1 : 1;
        _readRetry = (revision: revision, attempts: attempts);
        if (attempts == 1) {
          _generation++;
          _withdrawSelection();
        }
        if (attempts >= _maxAttempts) {
          _revision = revision;
          developer.log('Clipboard sync stopped: could not read the selected format',
              name: 'osmium.clipboard');
        }
        return;
      }
      _readRetry = null;
      _revision = revision;
      final generation = ++_generation;
      _withdrawSelection();
      unawaited(_sendSnapshot(snapshot, generation, automatic: true));
    } on Exception {
      // A copied file can disappear before the transfer starts.
    } finally {
      _polling = false;
    }
  }

  Future<bool> push() async {
    if (!_active || !_channel.clipboardPeerReady || !_channel.canSendClipboard) return false;
    final generation = ++_generation;
    for (var attempt = 1; attempt <= _maxAttempts && _active; attempt++) {
      Map<Object?, Object?>? snapshot;
      try {
        snapshot = await _readSnapshot(watch: true, manual: true);
      } on Exception {
        // Native clipboard access can briefly fail during a local copy.
      }
      if (!_active || generation != _generation) return false;
      if (snapshot?['unavailable'] == true) {
        _channel.pauseClipboardContent();
        return false;
      }
      if (snapshot != null && snapshot['retry'] != true) {
        _revision = snapshot['revision'] as int?;
        _observedRevision = _revision;
        _channel.withdrawClipboardContent();
        return _sendSnapshot(snapshot, generation);
      }
      if (attempt < _maxAttempts) {
        await Future<void>.delayed(Duration(milliseconds: 60 * attempt));
      }
    }
    return false;
  }

  Future<bool> _sendSnapshot(
    Map<Object?, Object?> snapshot, int generation, {bool automatic = false}
  ) async {
    final revision = snapshot['revision'] as int?;
    if (revision == null) return false;
    final stamp = _channel.clipboardStampFor(revision);
    if (stamp == null) return false;
    final oversized = snapshot['tooLarge'] == true;
    final paths = automatic && !oversized
        ? (snapshot['paths'] as List?)?.whereType<String>().toList() : null;
    final files = paths != null && paths.isNotEmpty && _channel.canSendClipboardFiles;
    bool isCurrent() => _active && generation == _generation &&
        (files ? _channel.canSendClipboardFiles : _channel.canSendClipboard);
    Future<bool> ownsClipboard() async =>
        isCurrent() && await _platform.readClipboardRevision() == revision && isCurrent();

    if (!files) {
      if (!oversized && snapshot['formats'] is! Map) return false;
      final text = _textDigest(snapshot['formats']);
      if (automatic && text != null && text == _lastText && _textAge.elapsedMilliseconds < 3000) {
        _textAge.reset();
        return true;
      }
      _lastText = null;
      final sent = await _channel.sendClipboardSnapshot(snapshot, stamp, isCurrent, ownsClipboard: ownsClipboard);
      if (sent && isCurrent()) {
        _lastText = text;
        _textAge.reset();
      }
      return sent;
    }
    _lastText = null;
    final sent = await _retrySend(
      isCurrent, () => _channel.offerClipboardFiles(paths, isCurrent, ownsClipboard, stamp),
    );
    if (!sent && isCurrent()) {
      _setStatus('failed', incoming: false, file: true);
    }
    return sent;
  }

  Future<bool> _retrySend(bool Function() current, Future<bool> Function() send) async {
    for (var attempt = 1; attempt <= _maxAttempts && current(); attempt++) {
      try {
        if (await send()) return true;
      } on FormatException {
        return false;
      } on FileSystemException {
        // Clipboard files can change while the selection is being opened.
      }
      if (attempt < _maxAttempts && current()) {
        await Future<void>.delayed(Duration(milliseconds: 150 * attempt));
      }
    }
    return false;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _channel.onClipboardSharingChanged = null;
    _channel.clipboardContentChanged = null;
    _channel.withdrawClipboardContent();
    unawaited(_clipboardFileEvents?.cancel());
    for (final cancel in _finderDownloads.values) {
      cancel.complete();
    }
    _finderDownloads.clear();
    final offer = _incomingOffer;
    _incomingOffer = null;
    if (offer != null) unawaited(_withdrawNativeOffer(offer));
    _channel.cancelAllClipboardDownloads();
    _channel.outgoingClipboardFileStatus = null;
    _channel.outgoingClipboardFileProgress = null;
  }
}
