import 'dart:async';
import 'dart:typed_data';

import 'aux_channel.dart';

typedef StandaloneFilePacket = ({int status, int packetType, Uint8List payload});

/// The desktop handshake owns the native transport. This session uses only its
/// authenticated, encrypted AUX packets and never starts a media engine.
class StandaloneFileChannel {
  StandaloneFileChannel({
    required bool isHost,
    required int Function() route,
    required bool Function(int type, Uint8List bytes) send,
    required StandaloneFilePacket Function(int maxBytes) receive,
    required bool Function() allowed,
    required void Function() onPeerReady,
  }) : _send = send,
       _receive = receive,
       _route = route,
       _allowed = allowed,
       _onPeerReady = onPeerReady {
    aux = AuxTransferChannel(
      isHost: isHost,
      reliableUnderlyingTransport: false,
      sendRaw: (bytes) => !_ended.isCompleted && _allowed() && _sendDirect(bytes),
    );
    aux.enableStandaloneWorkspace();
  }

  static const auxData = 0x40;
  static bool isP2pRoute(int route) => route >= 1 && route <= 3;
  static const _keepaliveMs = 2000;
  // Zero bytes are a heartbeat. A single zero byte ends the direct channel.
  static final _closePacket = Uint8List(1);
  static const _idleMs = 10000;

  final bool Function(int, Uint8List) _send;
  final StandaloneFilePacket Function(int) _receive;
  final bool Function() _allowed;
  final int Function() _route;
  final void Function() _onPeerReady;
  final _clock = Stopwatch();
  final _ended = Completer<void>();
  late final AuxTransferChannel aux;
  Timer? _timer;
  int _lastSent = -_keepaliveMs;
  int _lastReceived = 0;
  bool _ready = false;
  bool _interrupted = false;
  bool get interrupted => _interrupted;

  Future<void> get ended => _ended.future;

  void start() {
    if (_clock.isRunning || _ended.isCompleted) return;
    _clock.start();
    _poll();
  }

  bool _sendDirect(Uint8List bytes) => isP2pRoute(_route()) && _send(auxData, bytes);

  void _poll() {
    if (!_allowed()) return close();
    if (!isP2pRoute(_route())) return _interrupt();
    final now = _clock.elapsedMilliseconds;
    // Yield after a full batch, but only wait 20 ms when the queue is empty.
    var delay = Duration.zero;
    for (var i = 0; i < 48; i++) {
      final packet = _receive(AuxTransferChannel.maxPortPacketBytes);
      if (packet.status == -2) continue;
      if (packet.status < 0) return _interrupt();
      if (packet.status == 0) {
        delay = const Duration(milliseconds: 20);
        break;
      }
      if (packet.packetType != auxData) continue;
      if (packet.payload.length == 1) {
        _interrupted = packet.payload[0] == 1;
        return _finish();
      }
      _lastReceived = now;
      if (!_ready) {
        _ready = true;
        _onPeerReady();
      }
      if (_ended.isCompleted) return;
      if (packet.payload.isNotEmpty) aux.handleStandaloneWorkspacePacket(packet.payload);
    }
    if (now - _lastReceived >= _idleMs) return _interrupt();
    if (now - _lastSent >= _keepaliveMs) {
      _lastSent = now;
      _sendDirect(Uint8List(0));
    }
    _timer = Timer(delay, _poll);
  }

  void _interrupt() {
    _interrupted = true;
    _sendDirect(Uint8List.fromList([1]));
    _finish();
  }

  void close() {
    if (_ended.isCompleted) return;
    if (_clock.isRunning) _sendDirect(_closePacket);
    _finish();
  }

  void _finish() {
    if (_ended.isCompleted) return;
    _ended.complete();
    _timer?.cancel();
    _clock.stop();
    aux.dispose();
  }
}
