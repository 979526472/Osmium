import '../../core/strings.dart';
import '../widgets/osmium_page.dart';

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../theme/osmium_typography.dart';
import '../../core/models/account_models.dart';
import '../widgets/osmium_card.dart';
import '../../services/account/account_service.dart';
import '../../services/engine/platform_bridge.dart';

/// Displays the server-issued Captcha page and polls until verification completes.
class CaptchaWebViewPage extends StatefulWidget {
  const CaptchaWebViewPage({
    super.key,
    required this.challenge,
    required this.accountService,
  });

  final AccountChallengeInfo challenge;
  final AccountService accountService;

  @override
  State<CaptchaWebViewPage> createState() => _CaptchaWebViewPageState();
}

class _CaptchaWebViewPageState extends State<CaptchaWebViewPage> {
  static const _resultPath = '/api/auth/result';
  static const _pollInterval = Duration(seconds: 5);
  static const _longPollThreshold = Duration(seconds: 11);

  final _pollCancellation = CancelToken();
  WebViewController? _webController;
  late final Uri _captchaUri;
  late final DateTime _deadline;
  Timer? _pollTimer;
  bool _loading = true;
  bool _polling = false;
  bool _pollAgain = false;
  bool _resultNotificationReceived = false;
  bool _completed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _captchaUri = widget.accountService.resolveUri(widget.challenge.captchaUrl);
    final expiresIn = widget.challenge.expiresIn;
    _deadline = DateTime.now().add(
      Duration(seconds: (expiresIn > 0 ? expiresIn : 300) + 30),
    );

    if (WebViewPlatform.instance != null) {
      _webController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: _onNavigationRequest,
            onUrlChange: (change) {
              final uri = Uri.tryParse(change.url ?? '');
              if (uri != null && _isResultUri(uri)) _onResultNavigation();
            },
            onPageStarted: (_) {
              if (mounted) setState(() => _loading = true);
            },
            onPageFinished: (_) {
              if (mounted) setState(() => _loading = false);
            },
            onWebResourceError: (error) {
              if (error.isForMainFrame == true && mounted) {
                setState(() => _loading = false);
              }
            },
          ),
        )
        ..loadRequest(_captchaUri);
    }

    unawaited(_pollOnce());
  }

  Future<void> _openCaptchaInBrowser() async {
    final opened = await PlatformBridge().openExternalUrl(
      _captchaUri.toString(),
    );
    if (!opened && mounted && !_completed) {
      setState(() => _error = appStrings.couldNotOpenBrowser);
    }
  }

  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null) return NavigationDecision.prevent;
    if (uri.scheme == 'about') return NavigationDecision.navigate;
    if (!_isAllowedNavigation(uri)) return NavigationDecision.prevent;
    if (request.isMainFrame && _isResultUri(uri)) {
      _onResultNavigation();
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  bool _isAllowedNavigation(Uri uri) {
    if (uri.scheme != 'https' && uri.scheme != _captchaUri.scheme) {
      return false;
    }
    if (uri.host == _captchaUri.host && uri.port == _captchaUri.port) {
      return true;
    }
    final host = uri.host.toLowerCase();
    return host == 'geetest.com' ||
        host.endsWith('.geetest.com') ||
        host == 'geevisit.com' ||
        host.endsWith('.geevisit.com') ||
        host == 'gsensebot.com' ||
        host.endsWith('.gsensebot.com');
  }

  bool _isResultUri(Uri uri) =>
      uri.scheme == _captchaUri.scheme &&
      uri.host == _captchaUri.host &&
      uri.port == _captchaUri.port &&
      uri.path == _resultPath;

  void _onResultNavigation() {
    if (_resultNotificationReceived || _completed || !mounted) return;
    _resultNotificationReceived = true;
    _pollTimer?.cancel();
    if (_polling) {
      _pollAgain = true;
    } else {
      unawaited(_pollOnce());
    }
  }

  Future<void> _pollOnce() async {
    if (_polling || _completed || !mounted) return;
    if (DateTime.now().isAfter(_deadline)) {
      _fail(appStrings.verificationExpiredPleaseTryAgain);
      return;
    }

    _polling = true;
    final elapsed = Stopwatch()..start();
    var delay = _pollInterval;
    try {
      final res = await widget.accountService.pollChallenge(
        challenge: widget.challenge,
        cancelToken: _pollCancellation,
      );
      if (!mounted || _completed) return;

      if (res.ok || res.requiresTwoFa) {
        _completed = true;
        _pollTimer?.cancel();
        Navigator.of(context).pop(
          res.requiresTwoFa
              ? <String, dynamic>{'two_fa_token': res.twoFaToken}
              : res.data ?? const <String, dynamic>{},
        );
      } else if (res.isPending) {
        if (elapsed.elapsed >= _longPollThreshold) delay = Duration.zero;
      } else if (res.httpStatusCode != 0) {
        _fail(res.message.isNotEmpty ? res.message : appStrings.verificationExpired);
      }
    } finally {
      _polling = false;
      if (mounted && !_completed && _error == null) {
        _pollTimer = Timer(_pollAgain ? Duration.zero : delay, _pollOnce);
        _pollAgain = false;
      }
    }
  }

  void _fail(String message) {
    if (_completed || !mounted) return;
    _pollTimer?.cancel();
    setState(() => _error = message);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollCancellation.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OsmiumPage(
    title: context.l10n.securityVerification,
    actions: [
      OsmiumButton(
        secondary: true,
        onPressed: () => Navigator.of(context).pop(),
        child: OsmiumText(context.l10n.actionCancel),
      ),
    ],
    body: Stack(
      fit: StackFit.expand,
      children: [
        if (_webController case final controller?)
          WebViewWidget(controller: controller)
        else
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                OsmiumText(context.l10n.browserVerificationHint),
                const SizedBox(height: 12),
                OsmiumButton(
                  controlSize: ControlSize.regular,
                  onPressed: _openCaptchaInBrowser,
                  child: OsmiumText(context.l10n.openVerificationPage),
                ),
              ],
            ),
          ),
        if (_webController != null && _loading)
          const Positioned(top: 12, right: 16, child: ProgressCircle()),
        if (_error != null)
          Align(
            alignment: Alignment.topCenter,
            child: OsmiumCard(child: OsmiumText(_error!)),
          ),
      ],
    ),
  );
}
