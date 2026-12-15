import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_miuix/miuix.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/services/engine/harmony_platform.dart';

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
  late final WebViewController _webController;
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

    if (isHarmonyOS) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showHarmonyChallenge());
      unawaited(_pollOnce());
      return;
    }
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

    unawaited(_pollOnce());
  }

  Future<void> _showHarmonyChallenge() async {
    if (!mounted || _completed) return;
    try {
      final verified = await HarmonyPlatform.verify(_captchaUri);
      if (!mounted || _completed) return;
      if (verified) {
        _onResultNavigation();
      } else {
        Navigator.of(context).pop();
      }
    } on PlatformException {
      if (mounted) _fail(context.l10n.verificationExpiredPleaseTryAgain);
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
      _fail(context.l10n.verificationExpiredPleaseTryAgain);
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
        _fail(res.message.isNotEmpty ? res.message : context.l10n.verificationExpired);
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
    if (isHarmonyOS) unawaited(HarmonyPlatform.channel.invokeMethod<void>('dismissVerification'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = theme.colors;

    return MiuixScaffold(
      topBar: MiuixSmallTopAppBar(
        title: context.l10n.securityCheck,
        navigationIcon: IconButton(
          icon: Icon(Icons.close_rounded, color: colors.onSurface),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: colors.onSurface),
            onPressed: isHarmonyOS ? _showHarmonyChallenge : () => _webController.reload(),
          ),
        ],
      ),
      content: (contentPadding) {
        return Padding(
          padding: contentPadding,
          child: Stack(
            children: [
              if (!isHarmonyOS) WebViewWidget(controller: _webController),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AnimatedOpacity(
                  opacity: _loading ? 1 : 0,
                  duration: OsmiumMotion.durationOr(
                    context,
                    const Duration(milliseconds: 180),
                  ),
                  curve: MiuixMotion.standardDecelerate,
                  child: const MiuixLinearProgressIndicator(height: 2.5),
                ),
              ),
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: OsmiumMotion.durationOr(
                    context,
                    OsmiumMotion.small,
                  ),
                  switchInCurve: MiuixMotion.standardDecelerate,
                  switchOutCurve: MiuixMotion.standardAccelerate,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.96,
                        end: 1,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: _error == null
                      ? const SizedBox.shrink(key: ValueKey('ok'))
                      : Container(
                          key: const ValueKey('error'),
                          color: colors.background.withValues(alpha: 0.94),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                size: 40,
                                color: colors.onSurfaceVariantSummary,
                              ),
                              const SizedBox(height: 12),
                              MiuixText(
                                _error!,
                                style: theme.textStyles.body1,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 20),
                              MiuixTextButton(
                                context.l10n.actionClose,
                                onPressed: () => Navigator.of(context).pop(),
                                colors: MiuixButtonDefaults.buttonColorsPrimary(
                                  context,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
