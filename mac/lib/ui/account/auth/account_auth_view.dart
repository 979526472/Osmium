import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/strings.dart';
import '../../theme/osmium_typography.dart';
import '../../../core/constants/osmium_constants.dart';
import '../../../core/models/account_models.dart';
import '../../../services/account/account_service.dart';
import '../../../state/app_controller.dart';
import '../../session/captcha_webview_page.dart';
import '../../theme/osmium_mac_theme.dart';
import '../../widgets/osmium_card.dart';
import '../../widgets/osmium_dialogs.dart';
import '../account_widgets.dart';

enum _Mode { password, qr, key, register, reset }

/// Signed-out flow, mirroring the Windows AccountPage: a card listing the
/// sign-in modes plus third-party buttons, then a stepper and a wizard card
/// (rows + back / primary footer), or the QR card.
class AccountAuthView extends ConsumerStatefulWidget {
  const AccountAuthView({super.key});

  @override
  ConsumerState<AccountAuthView> createState() => _AccountAuthState();
}

class _AccountAuthState extends ConsumerState<AccountAuthView> {
  static List<String> get _modeTitles => [
    tr("登录现有账户"),
    tr("扫码登录"),
    tr("使用登录密钥登录"),
    tr("注册新账户"),
    tr("找回与重置密码"),
  ];
  static const _fieldWidth = 260.0;
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  late final AccountService _service = ref.read(accountServiceProvider);
  late Future<AccountApiResult<OAuthProvidersData>> _providers;
  _Mode? _mode;
  int _step = 0;
  bool _registrationVerifyEmail = true;
  String? _twoFa;
  bool _busy = false;
  String? _message;
  String _recoveryToken = '';
  String _recoveryChannel = 'primary';
  Map<String, dynamic>? _qr;
  String _qrState = '';
  DateTime? _qrDeadline;
  OAuthStartData? _oauth;

  @override
  void initState() {
    super.initState();
    _providers = _service.fetchOAuthProviders();
  }

  void _stopQr() {
    final qr = _qr;
    _qr = null;
    if (qr != null && _qrState != 'confirmed') {
      unawaited(
        _service.cancelDesktopQr(
          qr['qr_id'] as String,
          qr['poll_secret'] as String,
        ),
      );
    }
  }

  void _stopOAuth() {
    final oauth = _oauth;
    _oauth = null;
    if (oauth != null) {
      unawaited(
        _service.cancelOAuthLogin(
          state: oauth.state,
          pollSecret: oauth.pollSecret,
        ),
      );
    }
  }

  @override
  void dispose() {
    _stopQr();
    _stopOAuth();
    for (final field in [_email, _name, _code, _password, _confirm]) {
      field.dispose();
    }
    super.dispose();
  }

  void _select(_Mode? mode) {
    _stopQr();
    setState(() {
      _mode = mode;
      _step = 0;
      _twoFa = _message = null;
      _recoveryToken = '';
      _password.clear();
      _confirm.clear();
      _code.clear();
      if (mode == _Mode.register && _name.text.trim().isEmpty) {
        _name.text = randomAccountUsername();
      }
    });
    if (mode == _Mode.qr) unawaited(_run(_beginQr));
  }

  void _back() {
    if (_twoFa != null || _step == 0) {
      _select(null);
    } else {
      setState(() {
        _step = _mode == _Mode.register && !_registrationVerifyEmail
            ? 0
            : _step - 1;
        _message = null;
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) _message = e.message;
    } catch (_) {
      if (mounted) _message = tr("操作失败，请重试");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _failure(AccountApiResult<dynamic> result) =>
      result.httpStatusCode == 0
      ? tr("无法连接账户服务")
      : result.message.isEmpty
      ? tr("操作失败，请重试")
      : result.message;

  Future<Map<String, dynamic>?> _captcha(AccountChallengeInfo challenge) =>
      Navigator.of(context).push<Map<String, dynamic>>(
        CupertinoPageRoute(
          builder: (_) => CaptchaWebViewPage(
            challenge: challenge,
            accountService: _service,
          ),
        ),
      );

  Future<void> _finish(AccountApiResult<AccountSessionData> result) async {
    if (!mounted || _service.isLoggedIn) return;
    var token = result.twoFaToken;
    if (result.needsCaptcha) {
      final verified = await _captcha(result.challenge!);
      if (!mounted || verified == null || _service.isLoggedIn) return;
      token = verified['two_fa_token']?.toString() ?? '';
    }
    if (token.isEmpty) throw FormatException(_failure(result));
    _twoFa = token;
    _code.clear();
    _password.clear();
  }

  Future<bool> _verified(AccountApiResult<dynamic> result) async {
    if (!mounted) return false;
    if (result.needsCaptcha) {
      return await _captcha(result.challenge!) != null && mounted;
    }
    if (!result.ok) throw FormatException(_failure(result));
    return true;
  }

  String _validEmail() {
    final email = _email.text.trim();
    if (!email.contains('@')) throw FormatException(tr("请输入有效的电子邮箱地址"));
    return email;
  }

  /// Sends the register / reset code; true once it is on its way.
  Future<bool> _sendCode() async {
    var email = _validEmail();
    if (_mode == _Mode.reset && _recoveryToken.isEmpty) {
      final result = await _service.lookupAccountRecovery(email);
      if (!mounted) return false;
      final recovery = result.data;
      if (!result.ok || recovery == null || recovery.channels.isEmpty) {
        throw FormatException(_failure(result));
      }
      final primary = recovery.channels.where((c) => !c.isRecovery).firstOrNull;
      final channel = primary ?? recovery.channels.first;
      if (channel.isRecovery) {
        final address = await showOsmiumTextInput(
          context,
          title: tr("确认保密邮箱"),
          placeholder: channel.masked,
        );
        if (!mounted || address == null) return false;
        if (!address.contains('@')) throw FormatException(tr("请输入保密邮箱"));
        _email.text = email = address;
      }
      _recoveryChannel = channel.channel;
      _recoveryToken = recovery.recoveryToken;
    }
    final result = _mode == _Mode.register
        ? await _service.startRegisterSendCode(email)
        : await _service.startResetPasswordSendCode(
            recoveryToken: _recoveryToken,
            channel: _recoveryChannel,
            confirmEmail: email,
          );
    if (!await _verified(result)) return false;
    _message = tr("验证码已发送至{0}", [email]);
    return true;
  }

  Future<void> _submit() => _run(() async {
    final identity = ref.read(appControllerProvider).identity;
    final mode = _mode;
    final code = _code.text.trim();
    if (_twoFa != null) {
      if (code.isEmpty) throw FormatException(tr("请输入6位数字动态验证码"));
      await _finish(
        await _service.verifyTwoFaLogin(twoFaToken: _twoFa!, code: code),
      );
      return;
    }
    if (mode == _Mode.key) {
      if (_password.text.trim().isEmpty) throw FormatException(tr("请输入登录密钥"));
      await _finish(
        await _service.loginWithKey(
          loginKey: _password.text,
          identity: identity,
        ),
      );
      return;
    }
    final email = _validEmail();
    if (mode == _Mode.password) {
      if (_step == 0) {
        _step = 1;
        return;
      }
      if (_password.text.isEmpty) throw FormatException(tr("请输入密码"));
      await _finish(
        await _service.startLogin(
          email: email,
          password: _password.text,
          identity: identity,
        ),
      );
      return;
    }
    if (mode != _Mode.register && mode != _Mode.reset) return;
    switch (_step) {
      case 0:
        _recoveryToken = '';
        if (mode == _Mode.register) {
          final config = await _service.registrationConfig();
          if (!config.enabled) throw FormatException(tr("此服务器暂未开放注册"));
          _registrationVerifyEmail = config.verifyEmail;
          if (!config.verifyEmail) {
            _step = 2;
            return;
          }
        }
        if (await _sendCode()) _step = 1;
        return;
      case 1:
        if (code.isEmpty) throw FormatException(tr("请输入6位邮箱验证码"));
        _step = 2;
        return;
    }
    if (_password.text.isEmpty || _password.text != _confirm.text) {
      throw FormatException(tr("两次输入的密码不一致"));
    }
    if (mode == _Mode.register) {
      await _finish(
        await _service.completeRegister(
          email: email,
          password: _password.text,
          code: code,
          username: _name.text.trim(),
          identity: identity,
        ),
      );
    } else {
      final result = await _service.confirmResetPassword(
        recoveryToken: _recoveryToken,
        channel: _recoveryChannel,
        confirmEmail: email,
        code: code,
        newPassword: _password.text,
      );
      if (await _verified(result)) {
        _select(_Mode.password);
        _step = 1;
        _message = tr("密码重置成功，请使用新密码登录");
      }
    }
  });

  Future<void> _beginQr() async {
    _stopQr();
    _qrState = '';
    final result = await _service.createDesktopQr(
      ref.read(appControllerProvider).identity,
    );
    final data = result.needsCaptcha && mounted
        ? await _captcha(result.challenge!)
        : result.data;
    if (data == null) {
      if (result.needsCaptcha) return;
      throw FormatException(_failure(result));
    }
    if (const [
      'qr_id',
      'poll_secret',
      'qr_url',
      'poll_url',
    ].any((key) => data[key] is! String || (data[key] as String).isEmpty)) {
      throw FormatException(tr("无法生成二维码"));
    }
    if (!mounted) {
      unawaited(
        _service.cancelDesktopQr(
          data['qr_id'] as String,
          data['poll_secret'] as String,
        ),
      );
      return;
    }
    final expiresAt = (data['expires_at'] as num?)?.toInt() ?? 0;
    final seconds = (data['expires_in'] as num?)?.toInt().clamp(30, 600) ?? 120;
    _qrDeadline = expiresAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(expiresAt)
        : DateTime.now().add(Duration(seconds: seconds));
    _qr = data;
    _qrState = 'pending';
    unawaited(
      _pollQr(
        data,
        Duration(
          milliseconds:
              (data['poll_interval_ms'] as num?)?.toInt().clamp(1000, 5000) ??
              1500,
        ),
      ),
    );
  }

  Future<void> _pollQr(Map<String, dynamic> qr, Duration interval) async {
    try {
      while (mounted && _qr == qr) {
        await Future<void>.delayed(interval);
        if (!mounted || _qr != qr) return;
        if (!DateTime.now().isBefore(_qrDeadline!)) {
          setState(() => _qrState = 'expired');
          return;
        }
        setState(() {});
        final result = await _service.pollDesktopQr(
          qr['poll_url'] as String,
          qr['poll_secret'] as String,
        );
        if (!mounted || _qr != qr) return;
        if (result.isPending || result.httpStatusCode == 0) continue;
        final data = result.data;
        if (!result.ok || data == null) throw FormatException(_failure(result));
        final status = data['state']?.toString() ?? 'pending';
        setState(() => _qrState = status);
        if (status == 'confirmed') {
          final session = data['session'];
          if (session is! Map<String, dynamic>) {
            throw FormatException(tr("登录凭证缺失"));
          }
          await _service.adoptDesktopQrSession(session);
          return;
        }
        if (status == 'expired' || status == 'cancelled') return;
      }
    } catch (_) {
      if (mounted && _qr == qr) setState(() => _message = tr("扫码登录失败，请刷新二维码"));
    }
  }

  Future<void> _oauthLogin(String provider) => _run(() async {
    final bridge = ref.read(platformBridgeProvider);
    final start = await _service.startOAuthLogin(
      provider: provider,
      identity: ref.read(appControllerProvider).identity,
    );
    final oauth = start.data;
    if (!start.ok || oauth == null) throw FormatException(_failure(start));
    if (!mounted) {
      await _service.cancelOAuthLogin(
        state: oauth.state,
        pollSecret: oauth.pollSecret,
      );
      return;
    }
    setState(() => _oauth = oauth);
    try {
      if (!await bridge.openExternalUrl(oauth.authorizeUrl)) {
        throw FormatException(tr("无法打开浏览器"));
      }
      final until = DateTime.now().add(
        Duration(seconds: oauth.expiresIn.clamp(15, 600)),
      );
      while (mounted && _oauth == oauth && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(
          Duration(milliseconds: oauth.pollIntervalMs.clamp(1000, 5000)),
        );
        if (!mounted || _oauth != oauth) return;
        final result = await _service.pollOAuthStatus(
          pollUrl: oauth.pollUrl,
          pollSecret: oauth.pollSecret,
        );
        if (!mounted || _oauth != oauth || _service.isLoggedIn) return;
        final token = result.data?.twoFaToken ?? '';
        if (token.isNotEmpty) {
          _mode = _Mode.password;
          _twoFa = token;
          return;
        }
        if (result.data?.state == 'pending' ||
            result.isPending ||
            result.httpStatusCode == 0) {
          continue;
        }
        throw FormatException(_failure(result));
      }
      if (mounted && _oauth == oauth) throw FormatException(tr("授权已过期"));
    } finally {
      if (_oauth == oauth) {
        if (_service.isLoggedIn || _twoFa != null) {
          _oauth = null;
        } else {
          _stopOAuth();
        }
      }
    }
  });

  Widget _button(
    String label,
    VoidCallback? action, {
    bool primary = false,
    Widget? child,
  }) => OsmiumButton(
    controlSize: accountControlSize,
    secondary: !primary,
    onPressed: _busy ? null : action,
    child: child ?? OsmiumText(label),
  );

  Widget _field(
    TextEditingController text, {
    String? placeholder,
    bool secret = false,
    double width = _fieldWidth,
  }) => SizedBox(
    width: width,
    child: OsmiumField(
      controller: text,
      placeholder: placeholder,
      secret: secret,
      enabled: !_busy,
      onSubmitted: (_) => _submit(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ready = ref.watch(
      appControllerProvider.select((app) => app.initialized),
    );
    final mode = _mode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (mode == null)
          _modeSelect(ready)
        else if (mode == _Mode.qr && _twoFa == null)
          _qrCard()
        else ...[
          if (_twoFa == null && mode != _Mode.key) _stepper(mode),
          _wizard(mode),
        ],
        if (_message case final message?)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: OsmiumText(message, style: accountLabel(context)),
          ),
      ],
    );
  }

  Widget _modeSelect(bool ready) {
    final chevron = MacosIcon(
      CupertinoIcons.chevron_right,
      size: 13,
      color: OsmiumMacTheme.secondaryText(context),
    );
    return FutureBuilder(
      future: _providers,
      builder: (context, snapshot) {
        final result = snapshot.data;
        final upgradeRequired =
            result?.code == OsmiumErrorCode.versionUnsupported;
        final canSignIn = ready && !_busy && !upgradeRequired;
        final p = result?.data;
        final oauth = [
          if (p?.google == true) ('google', 'Google'),
          if (p?.qq == true) ('qq', 'QQ'),
          if (p?.wechat == true) ('wechat', tr("微信")),
        ];
        return SettingsGroup(
          children: [
            if (result?.ok == false)
              AccountRow(
                leading: const MacosIcon(
                  CupertinoIcons.exclamationmark_triangle_fill,
                  size: 18,
                  color: OsmiumMacTheme.danger,
                ),
                title: upgradeRequired ? tr("需要更新客户端") : tr("暂时无法获取第三方登录方式"),
                caption: upgradeRequired
                    ? result?.message
                    : tr("可以继续使用邮箱、扫码或登录密钥。"),
                trailing: _button(
                  tr("重试"),
                  snapshot.connectionState == ConnectionState.done
                      ? () {
                          final probe = _service.fetchOAuthProviders();
                          setState(() {
                            _providers = probe;
                          });
                        }
                      : null,
                ),
              ),
            for (final m in _Mode.values)
              AccountRow(
                icon: switch (m) {
                  _Mode.password => CupertinoIcons.person_crop_circle,
                  _Mode.qr => CupertinoIcons.qrcode,
                  _Mode.key => null,
                  _Mode.register => CupertinoIcons.person_badge_plus,
                  _Mode.reset => CupertinoIcons.lock_rotation,
                },
                leading: m == _Mode.key
                    ? const AccountGlyphIcon(AccountGlyph.key, size: 19)
                    : null,
                title: _modeTitles[m.index],
                trailing: chevron,
                onTap: canSignIn ? () => _select(m) : null,
              ),
            if (oauth.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    OsmiumText(
                      tr("其他登录方式"),
                      style: accountLabel(context)
                          .copyWith(fontWeight: FontWeight.w500),
                    ),
                    Row(
                      spacing: 10,
                      children: [
                        for (final (id, label) in oauth)
                          Expanded(
                            child: _button(
                              label,
                              canSignIn ? () => _oauthLogin(id) : null,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 8,
                                children: [
                                  AccountGlyphIcon(
                                    AccountGlyph.provider(id)!,
                                    size: 16,
                                  ),
                                  OsmiumText(label),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            if (_oauth != null)
              AccountRow(
                leading: const ProgressCircle(radius: 8),
                title: tr("等待浏览器授权"),
                trailing: OsmiumButton(
                  controlSize: accountControlSize,
                  secondary: true,
                  onPressed: () => setState(_stopOAuth),
                  child: OsmiumText(tr("取消")),
                ),
              ),
          ],
        );
      },
    );
  }

  List<String> _stepLabels(_Mode mode) => switch (mode) {
    _Mode.password => [tr("账户邮箱"), tr("验证密码")],
    _Mode.register => [tr("账户邮箱"), tr("邮箱验证"), tr("设置密码")],
    _ => [tr("账户邮箱"), tr("邮箱验证"), tr("设置新密码")],
  };

  Widget _stepper(_Mode mode) {
    final labels = _stepLabels(mode);
    final accent = OsmiumMacTheme.brand(context);
    final idle = OsmiumMacTheme.divider(context);
    final secondary = OsmiumMacTheme.secondaryText(context);
    return OsmiumCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0)
              Container(
                width: 28,
                height: 2,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: _step >= i ? accent : idle,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _step >= i ? accent : idle,
              ),
              child: _step > i
                  ? const MacosIcon(
                      CupertinoIcons.checkmark,
                      size: 12,
                      color: MacosColors.white,
                    )
                  : OsmiumText(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _step == i ? MacosColors.white : secondary,
                      ),
                    ),
            ),
            const SizedBox(width: 8),
            OsmiumText(
              labels[i],
              style: TextStyle(
                fontSize: 13,
                fontWeight: _step == i ? FontWeight.w600 : FontWeight.w400,
                color: _step == i ? null : secondary,
              ),
            ),
          ],
          const Spacer(),
          OsmiumText(
            tr("步骤{0} / {1}", [_step + 1, labels.length]),
            style: accountLabel(context),
          ),
        ],
      ),
    );
  }

  Widget _summary(IconData icon, String value, Widget action) => AccountRow(
    icon: icon,
    title: tr("当前邮箱"),
    trailing: AccountTrailing(spacing: 10, [AccountStatus(value), action]),
  );

  Widget _wizard(_Mode mode) {
    final email = _email.text.trim();
    final setting = mode == _Mode.register || mode == _Mode.reset;
    final List<Widget> rows;
    final String primary;
    var last = true;
    if (_twoFa != null) {
      rows = [
        AccountRow(
          icon: CupertinoIcons.lock_shield,
          title: tr("动态验证码"),
          trailing: _field(_code, placeholder: tr("请输入6位数字验证码")),
        ),
      ];
      primary = tr("验证并登录");
    } else if (mode == _Mode.key) {
      rows = [
        AccountRow(
          leading: const AccountGlyphIcon(AccountGlyph.key, size: 19),
          title: tr("登录密钥"),
          trailing: _field(
            _password,
            placeholder: tr("输入osmk_开头的登录密钥"),
            secret: true,
          ),
        ),
      ];
      primary = tr("立即登录");
    } else if (_step == 0) {
      rows = [
        AccountRow(
          icon: CupertinoIcons.envelope,
          title: tr("电子邮箱"),
          trailing: _field(_email, placeholder: tr("请输入邮箱地址")),
        ),
        if (mode == _Mode.register)
          AccountRow(
            indent: true,
            title: tr("用户名称"),
            trailing: AccountTrailing([
              _field(_name, placeholder: tr("自动生成或手动输入名称"), width: 182),
              _button(
                tr("随机生成"),
                () => setState(() => _name.text = randomAccountUsername()),
              ),
            ]),
          ),
      ];
      primary = setting ? tr("发送验证码并继续") : tr("下一步");
      last = false;
    } else if (setting && _step == 1) {
      rows = [
        _summary(
          CupertinoIcons.envelope,
          email,
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 96),
            child: _button(tr("重新发送"), () => _run(_sendCode)),
          ),
        ),
        AccountRow(
          indent: true,
          title: tr("邮箱验证码"),
          trailing: _field(_code, placeholder: tr("6位数字验证码")),
        ),
      ];
      primary = tr("下一步");
      last = false;
    } else {
      final name = _name.text.trim();
      rows = [
        _summary(
          CupertinoIcons.person_crop_circle,
          mode == _Mode.register && name.isNotEmpty ? '$email · $name' : email,
          _button(tr("修改"), () => setState(() => _step = 0)),
        ),
        AccountRow(
          indent: true,
          title: mode == _Mode.reset ? tr("新密码") : tr("账户密码"),
          trailing: _field(
            _password,
            placeholder: tr("请输入至少8位密码"),
            secret: true,
          ),
        ),
        if (setting)
          AccountRow(
            indent: true,
            title: tr("确认密码"),
            trailing: _field(
              _confirm,
              placeholder: tr("请再次输入密码"),
              secret: true,
            ),
          ),
      ];
      primary = switch (mode) {
        _Mode.register => tr("完成注册并登录"),
        _Mode.reset => tr("确认重置密码"),
        _ => tr("立即登录"),
      };
    }
    return SettingsGroup(
      children: [
        ...rows,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(
            spacing: 8,
            children: [
              _button(
                tr("上一步"),
                _back,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    MacosIcon(CupertinoIcons.chevron_left, size: 12),
                    OsmiumText(tr("上一步")),
                  ],
                ),
              ),
              const Spacer(),
              if (_busy) const ProgressCircle(radius: 9),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 128),
                child: _button(
                  primary,
                  _submit,
                  primary: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      OsmiumText(primary),
                      if (!last)
                        const MacosIcon(
                          CupertinoIcons.chevron_right,
                          size: 12,
                          color: MacosColors.white,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _qrCard() {
    final qr = _qr;
    final state = _qrState;
    final seconds = _qrDeadline == null
        ? 0
        : _qrDeadline!.difference(DateTime.now()).inSeconds.clamp(0, 600);
    final status = switch (state) {
      'pending' => tr("请使用手机端Osmium扫码"),
      'scanned' => tr("已扫码，请在手机端完成安全验证"),
      'awaiting_confirm' => tr("请在手机端确认登录"),
      'expired' => tr("二维码已失效"),
      'cancelled' => tr("已取消本次扫码登录"),
      '' => '',
      _ => tr("正在登录…"),
    };
    final ended = state == 'expired' || state == 'cancelled';
    final scanned = state == 'scanned' || state == 'awaiting_confirm';
    return SettingsGroup(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 22),
          child: Column(
            spacing: 16,
            children: [
              Container(
                width: 228,
                height: 228,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFFFF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: OsmiumMacTheme.divider(context)),
                ),
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.center,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (qr != null)
                      QrImageView(data: qr['qr_url'] as String, size: 208)
                    else
                      const ProgressCircle(radius: 14),
                    if (ended || scanned)
                      Positioned.fill(
                        child: ColoredBox(
                          color: const Color(0xEEFFFFFF),
                          child: Center(
                            child: ended
                                ? OsmiumButton(
                                    controlSize: accountControlSize,
                                    onPressed: _busy
                                        ? null
                                        : () => _run(_beginQr),
                                    child: OsmiumText(tr("刷新二维码")),
                                  )
                                : Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: OsmiumMacTheme.brand(context),
                                    ),
                                    child: const MacosIcon(
                                      CupertinoIcons.checkmark,
                                      size: 22,
                                      color: MacosColors.white,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  OsmiumText(
                    status,
                    style: TextStyle(
                      fontSize: 13,
                      color: OsmiumMacTheme.secondaryText(context),
                    ),
                  ),
                  if (state == 'pending')
                    OsmiumText(
                      '${seconds}s',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: OsmiumMacTheme.brand(context),
                        fontFeatures: OsmiumMacTheme.tabular,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Row(
            children: [
              _button(
                tr("上一步"),
                () => _select(null),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    MacosIcon(CupertinoIcons.chevron_left, size: 12),
                    OsmiumText(tr("上一步")),
                  ],
                ),
              ),
              const Spacer(),
              _button(tr("刷新二维码"), () => _run(_beginQr)),
            ],
          ),
        ),
      ],
    );
  }
}
