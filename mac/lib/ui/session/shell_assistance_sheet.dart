import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/models/device_identity.dart';
import '../../core/strings.dart';
import '../../services/session/port_mapping_client.dart';
import '../theme/osmium_typography.dart';

String remoteShellErrorMessage(AppLocalizations l10n, RemoteShellError error) {
  return switch (error) {
    RemoteShellError.none => '',
    RemoteShellError.denied => l10n.shellErrorDenied,
    RemoteShellError.busy => l10n.shellErrorBusy,
    RemoteShellError.unavailable => l10n.shellErrorUnavailable,
    RemoteShellError.approvalTimeout => l10n.shellErrorApprovalTimeout,
    RemoteShellError.sessionEnded => l10n.shellErrorSessionEnded,
  };
}

/// Interactive remote shell terminal sheet using bundled xterm.js over
/// WKWebView, mirroring Windows `ShellAssistanceWindow`.
class ShellAssistanceSheet extends StatefulWidget {
  const ShellAssistanceSheet({
    super.key,
    required this.mapping,
    required this.deviceId,
  });

  final PortMappingClient mapping;
  final String deviceId;

  @override
  State<ShellAssistanceSheet> createState() => _ShellAssistanceSheetState();
}

class _ShellAssistanceSheetState extends State<ShellAssistanceSheet> {
  static const int _maxInputQueue = 64;
  static const Color _bgColor = Color(0xFF18181B);
  static const Color _chromeColor = Color(0xFF202024);
  static const Color _borderColor = Color(0xFF2F2F35);
  static const Color _fgColor = Color(0xFFF4F4F5);
  static const Color _mutedColor = Color(0xFFA1A1AA);

  late final String _formattedDeviceId = DeviceIdentity.formatDeviceId(
    widget.deviceId,
  );
  final Completer<void> _terminalReady = Completer<void>();
  final Queue<({Uint8List? data, int cols, int rows})> _inputQueue = Queue();

  WebViewController? _webController;
  RemoteShellSession? _shell;
  Completer<void>? _rendered;
  int _sequence = 0;
  int _columns = 80;
  int _rows = 24;
  bool _pumpingInput = false;
  bool _disposed = false;
  bool _ended = false;
  String _statusText = '';
  bool _started = false;

  @override
  void initState() {
    super.initState();
    if (WebViewPlatform.instance != null) {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(_bgColor)
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final uri = Uri.tryParse(request.url);
              if (uri != null &&
                  uri.scheme == 'file' &&
                  uri.path.endsWith('/assets/shell/index.html')) {
                return NavigationDecision.navigate;
              }
              return NavigationDecision.prevent;
            },
          ),
        )
        ..addJavaScriptChannel(
          'OsmiumShell',
          onMessageReceived: _onWebMessage,
        );
      _webController = controller;
      unawaited(controller.loadFlutterAsset('assets/shell/index.html'));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _statusText = context.l10n.shellWaitingForApproval;
      unawaited(_startSession());
    }
  }

  Future<void> _startSession() async {
    try {
      final l10n = context.l10n;
      final title = l10n.shellWindowTitle(_formattedDeviceId);
      final label = l10n.shellTerminalLabel;
      final language = Localizations.localeOf(context).toLanguageTag();

      if (_webController != null) {
        await _terminalReady.future.timeout(const Duration(seconds: 10));
        if (_disposed || !mounted) return;
        _postToTerminal({
          'type': 'localization',
          'title': title,
          'label': label,
          'language': language,
        });
        _postToTerminal({'type': 'focus'});
      }

      final result = await widget.mapping.startTerminal();
      if (_disposed || !mounted) {
        result.session?.close();
        return;
      }
      final shell = result.session;
      if (shell == null) {
        setState(() {
          _statusText = remoteShellErrorMessage(context.l10n, result.error);
        });
        return;
      }

      _shell = shell;
      setState(() {
        _statusText = context.l10n.shellConnected(_formattedDeviceId);
      });
      _enqueueInput((data: null, cols: _columns, rows: _rows));
      unawaited(_readOutputLoop(shell));
    } catch (_) {
      if (_disposed || !mounted) return;
      _stopSession();
      setState(() {
        _statusText = context.l10n.shellConnectionFailed;
      });
    }
  }

  void _onWebMessage(JavaScriptMessage message) {
    if (_disposed || message.message.length > 400000) return;
    try {
      final decoded = jsonDecode(message.message);
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'];
      switch (type) {
        case 'ready':
          if (!_terminalReady.isCompleted) {
            _terminalReady.complete();
          }
          break;
        case 'rendered':
          final seq = (decoded['sequence'] as num?)?.toInt();
          if (seq == _sequence &&
              _rendered != null &&
              !_rendered!.isCompleted) {
            _rendered!.complete();
          }
          break;
        case 'resize':
          final cols = (decoded['cols'] as num?)?.toInt();
          final rows = (decoded['rows'] as num?)?.toInt();
          if (cols != null && rows != null) {
            _columns = cols.clamp(2, 1000);
            _rows = rows.clamp(2, 600);
            _enqueueInput((data: null, cols: _columns, rows: _rows));
          }
          break;
        case 'input':
        case 'binary':
          final text = decoded['text'];
          if (text is String && text.isNotEmpty && text.length <= 4096) {
            final bytes = type == 'binary'
                ? base64Decode(text)
                : Uint8List.fromList(utf8.encode(text));
            _enqueueInput((data: bytes, cols: 0, rows: 0));
          }
          break;
        case 'copy':
          final text = decoded['text'];
          if (text is String && text.isNotEmpty && text.length <= 131072) {
            unawaited(Clipboard.setData(ClipboardData(text: text)));
          }
          break;
        case 'paste':
          if (_shell != null) {
            unawaited(_handlePaste());
          }
          break;
      }
    } catch (_) {}
  }

  Future<void> _handlePaste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (_disposed || _shell == null) return;
      final text = data?.text ?? '';
      _postToTerminal({
        'type': 'paste',
        'text': text.length <= 131072 ? text : '',
      });
    } catch (_) {}
  }

  void _enqueueInput(({Uint8List? data, int cols, int rows}) item) {
    if (_shell == null || _disposed || _ended) return;
    if (_inputQueue.length >= _maxInputQueue) {
      _endTerminal();
      return;
    }
    _inputQueue.addLast(item);
    if (!_pumpingInput) {
      unawaited(_pumpInput());
    }
  }

  Future<void> _pumpInput() async {
    if (_pumpingInput) return;
    _pumpingInput = true;
    try {
      while (_inputQueue.isNotEmpty && !_disposed && !_ended) {
        final shell = _shell;
        if (shell == null) break;
        final item = _inputQueue.removeFirst();
        final ok = item.data != null
            ? await shell.write(item.data!)
            : await shell.resize(item.cols, item.rows);
        if (!ok) {
          _endTerminal();
          return;
        }
      }
    } catch (_) {
      _endTerminal();
    } finally {
      _pumpingInput = false;
    }
  }

  Future<void> _readOutputLoop(RemoteShellSession shell) async {
    try {
      while (!_disposed && identical(_shell, shell)) {
        final chunk = await shell.readOutput();
        if (chunk == null || _disposed || !identical(_shell, shell)) break;
        if (_webController == null) continue;
        final rendered = Completer<void>();
        _rendered = rendered;
        final seq = ++_sequence;
        _postToTerminal({
          'type': 'output',
          'text': base64Encode(chunk),
          'sequence': seq,
        });
        await rendered.future.timeout(const Duration(seconds: 15));
      }
    } catch (_) {
    } finally {
      if (!_disposed && mounted) {
        _endTerminal();
      }
    }
  }

  void _postToTerminal(Map<String, Object?> payload) {
    final controller = _webController;
    if (controller == null || _disposed) return;
    final encoded = jsonEncode(payload);
    unawaited(
      controller
          .runJavaScript(
            'if (window.__osmiumShellReceive) window.__osmiumShellReceive($encoded);',
          )
          .catchError((_) {}),
    );
  }

  void _stopSession() {
    final shell = _shell;
    _shell = null;
    shell?.close();
    _inputQueue.clear();
    if (_rendered != null && !_rendered!.isCompleted) {
      _rendered!.complete();
    }
  }

  void _endTerminal() {
    if (_ended || _disposed) return;
    _ended = true;
    _stopSession();
    _postToTerminal({'type': 'stop'});
    if (mounted) {
      setState(() {
        _statusText = context.l10n.shellDisconnected;
      });
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (!_terminalReady.isCompleted) {
      _terminalReady.complete();
    }
    _stopSession();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = (size.width - 72).clamp(480.0, 900.0);
    final height = (size.height - 72).clamp(360.0, 680.0);
    final title = context.l10n.shellWindowTitle(_formattedDeviceId);

    return Center(
      child: Container(
        width: width,
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _bgColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _borderColor),
          boxShadow: const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 28,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: const BoxDecoration(
                color: _chromeColor,
                border: Border(bottom: BorderSide(color: _borderColor)),
              ),
              child: Row(
                children: [
                  const Icon(
                    CupertinoIcons.chevron_left_slash_chevron_right,
                    size: 14,
                    color: _mutedColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: OsmiumTypography.apply(
                        const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _fgColor,
                        ),
                      ),
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.all(4),
                    minimumSize: const Size(24, 24),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Icon(
                      CupertinoIcons.xmark,
                      size: 14,
                      color: _mutedColor,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _webController != null
                  ? WebViewWidget(controller: _webController!)
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _statusText,
                          textAlign: TextAlign.center,
                          style: OsmiumTypography.apply(
                            const TextStyle(
                              fontSize: 13,
                              color: _mutedColor,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: const BoxDecoration(
                color: _chromeColor,
                border: Border(top: BorderSide(color: _borderColor)),
              ),
              child: Text(
                _statusText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: OsmiumTypography.apply(
                  const TextStyle(
                    fontSize: 11.5,
                    color: _mutedColor,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
