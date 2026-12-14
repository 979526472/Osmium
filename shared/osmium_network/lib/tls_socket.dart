import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Keep the TCP handle until TLS finishes. SecureSocket.secure transfers it
/// before the handshake and cannot then be interrupted via Socket.destroy().
Future<SecureSocket> secureWithTimeout(
  RawSocket tcp,
  String host,
  Duration timeout, {
  StreamSubscription<RawSocketEvent>? subscription,
  SecurityContext? context,
  List<String>? supportedProtocols,
  bool Function(X509Certificate)? onBadCertificate,
}) async {
  try {
    final tls = await RawSecureSocket.secure(
      tcp,
      host: host,
      context: context,
      subscription: subscription,
      supportedProtocols: supportedProtocols,
      onBadCertificate: onBadCertificate,
    ).timeout(timeout);
    return _TlsSocket(tls);
  } catch (_) {
    await tcp.close();
    rethrow;
  }
}

// HttpClient consumes Socket streams. Keep one subscription for both read
// backpressure and the write-ready notifications needed after partial writes.
final class _TlsSocket extends Stream<Uint8List> implements SecureSocket {
  final RawSecureSocket _raw;
  final _input = StreamController<Uint8List>();
  late final _writer = _Writer(_raw);
  late final _output = IOSink(_writer);

  _TlsSocket(this._raw) {
    _raw.readEventsEnabled = false;
    _raw.writeEventsEnabled = false;
    _input
      ..onListen = () {
        _raw.readEventsEnabled = true;
      }
      ..onResume = () {
        _raw.readEventsEnabled = true;
      }
      ..onPause = () {
        _raw.readEventsEnabled = false;
      }
      ..onCancel = destroy;
    _raw.listen(
      (event) {
        if (event == RawSocketEvent.write) {
          _writer.resume();
        } else if (event == RawSocketEvent.read) {
          try {
            final data = _raw.read();
            if (data != null && !_input.isClosed) _input.add(data);
          } on SocketException catch (error, stack) {
            _fail(error, stack);
          }
        } else {
          destroy();
        }
      },
      onError: _fail,
      onDone: destroy,
    );
  }

  void _fail(Object error, StackTrace stack) {
    if (!_input.isClosed) _input.addError(error, stack);
    destroy();
  }

  @override
  void destroy() {
    if (_input.isClosed) return;
    _input.close();
    _writer.closed = true;
    _writer.resume();
    _raw.close();
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _input.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  X509Certificate? get peerCertificate => _raw.peerCertificate;
  @override
  String? get selectedProtocol => _raw.selectedProtocol;
  @override
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {}
  @override
  InternetAddress get address => _raw.address;
  @override
  InternetAddress get remoteAddress => _raw.remoteAddress;
  @override
  int get port => _raw.port;
  @override
  int get remotePort => _raw.remotePort;
  @override
  bool setOption(SocketOption option, bool enabled) => _raw.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _raw.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _raw.setRawOption(option);
  @override
  Encoding get encoding => _output.encoding;
  @override
  set encoding(Encoding value) => _output.encoding = value;
  @override
  void add(List<int> data) => _output.add(data);
  @override
  void write(Object? value) => _output.write(value);
  @override
  void writeln([Object? value = '']) => _output.writeln(value);
  @override
  void writeAll(Iterable objects, [String separator = '']) => _output.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _output.writeCharCode(charCode);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      throw UnsupportedError('Socket.addError');
  @override
  Future<void> addStream(Stream<List<int>> stream) => _output.addStream(stream);
  @override
  Future<void> flush() => _output.flush();
  @override
  Future<void> close() => _output.close();
  @override
  Future<void> get done => _output.done;
}

final class _Writer implements StreamConsumer<List<int>> {
  _Writer(this.raw);
  final RawSecureSocket raw;
  bool closed = false;
  Completer<void>? _writable;

  void resume() {
    _writable?.complete();
    _writable = null;
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final data in stream) {
      var offset = 0;
      while (offset < data.length) {
        if (closed) throw const SocketException.closed();
        offset += raw.write(data, offset);
        if (offset < data.length) {
          final ready = _writable = Completer<void>();
          raw.writeEventsEnabled = true;
          await ready.future;
        }
      }
    }
  }

  @override
  Future<void> close() async {
    if (!closed) raw.shutdown(SocketDirection.send);
  }
}
