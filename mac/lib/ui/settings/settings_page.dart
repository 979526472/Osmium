import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_glass/macos_glass.dart';
import 'package:macos_ui/macos_ui.dart';

import '../theme/osmium_typography.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/osmium_settings.dart';
import '../../services/engine/platform_bridge.dart';
import '../../services/network/mac_update_service.dart';
import '../../services/session/host_capture_config.dart';
import '../../services/signaling/signaling_client.dart';
import '../../state/app_controller.dart';
import '../shell/shell_scope.dart';
import '../files/file_directory_picker.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/glass_focus.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';

/// Mirrors the Windows SettingsPage: same tabs, section headers, grouped
/// cards and row order. Rows without an icon indent their title to the icon
/// column, like Windows `SettingsRowCard ShowIcon="False"`.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.initialTab = 0});

  /// Index into the tab strip; 1 is 采集与安全 (ShellDestination.hostSettings).
  final int initialTab;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  static const _tabs = [
    '常规',
    '采集与安全',
    '远程开关机',
    '画面',
    '音频与输入',
    '网络',
    '设备管理',
    '关于',
  ];
  static const _bitrateMinKbps = 1000;
  static const _captureEditing = '被控时允许修改采集设置';
  static const _hostLockScreenLabel = '串流结束后自动锁屏';

  late int _tab = widget.initialTab.clamp(0, _tabs.length - 1);
  late final _platform = ref.read(platformBridgeProvider);
  late final _version = _platform.getAppVersion();
  late final _supportsAv1 = ref.read(osmiumEngineProvider).supportsAv1;
  late Future<Map<Object?, Object?>?> _desktopOptions = _platform
      .desktopOptions();
  late Future<Map<Object?, Object?>?> _wakeAddresses = _platform
      .ethernetWakeAddresses();
  late var _hostDisplays = _platform.hostDisplays();
  late var _hostPermissions = _platform.hostPermissionStatus();
  final _alias = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  bool _changingDesktopOption = false;
  bool _checkingUpdate = false;
  bool _choosingPrivacyWallpaper = false;
  final _deviceActionsInFlight = <String>{};

  /// Slider value while dragging; saved after a short pause.
  int? _bitrateDraft;
  Timer? _bitrateTimer;
  VoidCallback? _pendingBitrateSave;

  @override
  void initState() {
    super.initState();
    _alias.text = ref.read(appControllerProvider).identity.deviceName;
    _lifecycle = AppLifecycleListener(
      onResume: () => setState(() {
        _desktopOptions = _platform.desktopOptions();
        _hostDisplays = _platform.hostDisplays();
        _hostPermissions = _platform.hostPermissionStatus();
      }),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _bitrateTimer?.cancel();
    _pendingBitrateSave?.call();
    _alias.dispose();
    super.dispose();
  }

  Future<void> _setDesktopOption(bool enabled, {required bool login}) async {
    if (_changingDesktopOption) return;
    setState(() => _changingDesktopOption = true);
    final ok = login
        ? await _platform.setLaunchAtLogin(enabled)
        : await _platform.setMenuBarEnabled(enabled);
    if (!mounted) return;
    setState(() {
      _changingDesktopOption = false;
      _desktopOptions = _platform.desktopOptions();
    });
    if (!ok) OsmiumToast.show(context, '无法更改这项 macOS 设置。');
  }

  Future<void> _choosePrivacyWallpaper(AppController app) async {
    if (_choosingPrivacyWallpaper || app.host.controllerName != null) return;
    setState(() => _choosingPrivacyWallpaper = true);
    try {
      final result = await _platform.choosePrivacyWallpaper();
      if (result == true) {
        await app.updateSettings(
          app.settings.copyWith(hostUsePrivacyWallpaper: true),
        );
      } else if (result == false && mounted) {
        OsmiumToast.show(context, '无法导入图片。请选择不超过 64 MB 的 JPG、PNG 或 BMP。');
      }
    } finally {
      if (mounted) setState(() => _choosingPrivacyWallpaper = false);
    }
  }

  /// Returns true when a valid code was saved.
  Future<bool> _editFixedCode(AppController app) async {
    final code = await showOsmiumTextInput(
      context,
      title: '固定安全代码',
      placeholder: '至少4位字符',
      maxLength: 32,
      obscure: true,
    );
    if (code == null) return false;
    if (code.length < 4) {
      if (mounted) OsmiumToast.show(context, '固定安全代码至少需要4位字符');
      return false;
    }
    await app.setFixedAccessCode(code);
    return true;
  }

  void _saveAlias(AppController app) {
    final next = _alias.text.trim();
    if (next.isEmpty) {
      _alias.text = app.identity.deviceName;
    } else if (next != app.identity.deviceName) {
      app.renameSelf(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    return OsmiumPage(
      title: '设置',
      spacing: 14,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _TabStrip(
            labels: _tabs,
            selected: _tab,
            onChanged: (i) => setState(() => _tab = i),
          ),
        ),
        if (_tab == 0 || _tab == 1)
          ListenableBuilder(
            listenable: app.host,
            builder: (_, _) => _Panel(
              children: _tab == 0 ? _general(app) : _captureSecurity(app),
            ),
          )
        else
          _Panel(
            children: switch (_tab) {
              2 => _remotePower(app),
              3 => _video(app),
              4 => _audioInput(app),
              5 => _network(app),
              6 => _devices(app),
              _ => _about(),
            },
          ),
      ],
    );
  }

  // 常规

  List<Widget> _general(AppController app) {
    final s = app.settings;
    final save = app.updateSettings;
    final roots = app.accessibleStandaloneFileRoots;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.circle_lefthalf_fill,
            title: '外观主题',
            trailing: _Popup(
              value: s.themePreference,
              options: const {
                ThemePreference.system: '跟随系统',
                ThemePreference.light: '浅色',
                ThemePreference.dark: '深色',
              },
              onChanged: (v) => save(s.copyWith(themePreference: v)),
            ),
          ),
        ],
      ),
      FutureBuilder(
        future: _desktopOptions,
        builder: (context, snapshot) {
          final busy = _changingDesktopOption;
          return _Group(
            children: [
              _Row(
                icon: CupertinoIcons.moon_zzz,
                title: '串流时防止睡眠',
                trailing: _Switch(
                  label: '串流时防止睡眠',
                  value: s.keepAwake,
                  onChanged: (v) => save(s.copyWith(keepAwake: v)),
                ),
              ),
              if (snapshot.data?['menuBar'] case final bool enabled)
                _Row(
                  title: '关闭时隐藏到菜单栏',
                  trailing: _Switch(
                    label: '关闭时隐藏到菜单栏',
                    value: enabled,
                    onChanged: busy
                        ? null
                        : (v) => _setDesktopOption(v, login: false),
                  ),
                ),
              if (snapshot.data?['login'] case final bool enabled)
                _Row(
                  title: '开机自动启动',
                  trailing: _Switch(
                    label: '开机自动启动',
                    value: enabled,
                    onChanged: busy
                        ? null
                        : (v) => _setDesktopOption(v, login: true),
                  ),
                ),
              if (snapshot.data?['loginRequiresApproval'] == true)
                _Row(
                  title: '需在系统设置中允许登录时打开',
                  trailing: OsmiumButton(
                    secondary: true,
                    onPressed: _platform.openLoginItemsSettings,
                    child: const OsmiumText('打开系统设置'),
                  ),
                ),
            ],
          );
        },
      ),
      const _Header('剪贴板'),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.doc_on_clipboard,
            title: '默认开启共享剪贴板',
            trailing: _Switch(
              label: '默认开启共享剪贴板',
              value: s.sharedClipboardEnabled,
              onChanged: (v) => save(s.copyWith(sharedClipboardEnabled: v)),
            ),
          ),
          if (Platform.isMacOS)
            _Row(
              title: '访达文件粘贴',
              caption: '在「登录项与扩展」中启用 Osmium 文件提供程序以使用访达原生进度。',
              trailing: OsmiumButton(
                secondary: true,
                onPressed: PlatformBridge().openClipboardFileProviderSettings,
                child: const Text('打开系统设置'),
              ),
            ),
          _Row(
            title: '剪贴板大小上限',
            caption: '文本、图片等非文件内容超出上限后无法粘贴。',
            trailing: OsmiumButton(
              secondary: true,
              onPressed: () async {
                const maximum = OsmiumSettings.maxClipboardInlineLimitMiB;
                final text = await showOsmiumTextInput(
                  context,
                  title: '剪贴板大小上限（MiB）',
                  initial: '${app.settings.clipboardInlineLimitMiB}',
                  maxLength: 2,
                  validate: (text) {
                    final value = int.tryParse(text);
                    return value != null && value >= 1 && value <= maximum
                        ? null
                        : '请输入 1–$maximum';
                  },
                );
                if (mounted && text != null) {
                  await save(
                    app.settings.copyWith(
                      clipboardInlineLimitMiB: int.parse(text),
                    ),
                  );
                }
              },
              child: Text('${s.clipboardInlineLimitMiB} MiB'),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.doc_on_doc,
            title: '默认开启剪贴板文件粘贴',
            trailing: _Switch(
              label: '默认开启剪贴板文件粘贴',
              value: s.fileTransferEnabled,
              onChanged: (v) => save(s.copyWith(fileTransferEnabled: v)),
            ),
          ),
          _Row(
            title: '剪贴板文件方向',
            enabled: s.fileTransferEnabled,
            trailing: _Popup<FileTransferDirection>(
              value: s.fileTransferDirection,
              options: const {
                FileTransferDirection.bidirectional: '双向复制粘贴',
                FileTransferDirection.controllerToHost: '仅主控端 → 被控端',
                FileTransferDirection.hostToController: '仅被控端 → 主控端',
              },
              onChanged: s.fileTransferEnabled
                  ? (v) => save(s.copyWith(fileTransferDirection: v))
                  : null,
            ),
          ),
        ],
      ),
      if (app.supportsStandaloneFileHost) ...[
        const _Header('独立文件传输'),
        _Group(
          children: [
            _Row(
              icon: CupertinoIcons.folder,
              title: '允许同账号设备传输文件',
              footer: OsmiumText(
                [
                  '同账号设备可按系统权限浏览、上传和下载文件。手动开启后，即使关闭远程控制也可传输文件。关闭此开关会断开现有独立文件连接并阻止新连接。',
                  if (roots.isEmpty)
                    '当前没有可用目录。'
                  else ...[
                    '起始目录：${roots.first}',
                    '可访问目录：${roots.join('、')} 及其子目录。',
                    if (Platform.isLinux && roots.contains('/'))
                      '访问范围包括根目录和挂载的外置盘，部分系统虚拟目录除外。',
                  ],
                ].join('\n'),
                style: MacosTheme.of(context).typography.footnote.copyWith(
                  color: OsmiumMacTheme.secondaryText(context),
                ),
              ),
              trailing: _Switch(
                label: '允许同账号设备传输文件',
                value: app.host.standaloneFileTransferAvailable,
                onChanged: app.choosingStandaloneFileDirectory
                    ? null
                    : (enabled) async {
                        if (enabled &&
                            !app.standaloneFileDirectoryAvailable &&
                            !await showFileDirectoryPicker(context, app)) {
                          return;
                        }
                        await save(
                          app.settings.copyWith(
                            standaloneFileTransferEnabled: enabled,
                            standaloneFileTransferExplicit: enabled,
                          ),
                        );
                      },
              ),
            ),
            if (Platform.isMacOS)
              for (final root in s.standaloneFileTransferRoots)
                _Row(
                  title: root,
                  caption: app.isStandaloneFileDirectoryAvailable(root)
                      ? null
                      : '目录不可用',
                  trailing: OsmiumButton(
                    secondary: true,
                    onPressed: () => app.removeStandaloneFileDirectory(root),
                    child: const Text('移除'),
                  ),
                ),
          ],
        ),
      ],
    ];
  }

  Widget _fileDirectoryPermission(AppController app) => _Row(
    icon: CupertinoIcons.folder,
    title: '文件访问',
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        _Pill(app.standaloneFileDirectoryAvailable ? '已授权' : '未授权'),
        OsmiumButton(
          secondary: true,
          onPressed: app.choosingStandaloneFileDirectory
              ? null
              : () => showFileDirectoryPicker(context, app),
          child: Text(
            app.standaloneFileDirectoryAvailable ? '添加目录' : '选择目录',
          ),
        ),
      ],
    ),
  );

  // 采集与安全

  List<Widget> _captureSecurity(AppController app) {
    final s = app.settings;
    final save = app.updateSettings;
    final locked = app.host.streaming;
    final captureLocked = locked &&
        (!s.allowCaptureSettingsWhileControlled || s.hostLockWindowDuringRemote);
    // Recheck when a popup opened before the session returns its selection.
    void saveCapture(OsmiumSettings next) {
      if (app.host.streaming &&
          (!app.settings.allowCaptureSettingsWhileControlled ||
              app.settings.hostLockWindowDuringRemote)) {
        return;
      }
      unawaited(save(next));
    }
    final privacyLocked = app.host.controllerName != null;
    final hasFixed = app.fixedAccessCode.isNotEmpty;
    return [
      const _Header('采集与编码', first: true),
      _Group(
        children: [
          FutureBuilder(
            future: _hostDisplays,
            builder: (_, snapshot) {
              final displays = snapshot.data ?? const <HostDisplayOption>[];
              final key = Platform.isMacOS
                  ? s.hostMacDisplayUuid
                  : s.hostX11Monitor;
              final options = <Object, String>{0: '主显示器'};
              final legacy = key.isEmpty
                  ? null
                  : displays.where((d) => d.legacyUuid == key).singleOrNull;
              Object selected = 0;
              for (final (i, display) in displays.indexed) {
                final id = display.key;
                // A duplicated ID can't identify one panel. Keep both selectable by index.
                final value = id != null && id.isNotEmpty &&
                        displays.where((d) => d.key == id).length == 1
                    ? id
                    : i;
                final matches = key.isEmpty
                    ? i == s.hostDisplayIndex
                    : value == key || display == legacy;
                // A preferred display can become primary after another is unplugged.
                if (i == 0 && (key.isEmpty || !matches)) continue;
                options[value] = '${i + 1}. ${display.label}';
                if (matches) selected = value;
              }
              return _Row(
                icon: CupertinoIcons.desktopcomputer,
                title: '首选显示器',
                trailing: _Popup<Object>(
                  value: selected,
                  options: options,
                  onChanged: locked || displays.isEmpty
                      ? null
                      : (v) => save(
                          app.settings.copyWith(
                            hostDisplayIndex: v is int
                                ? v
                                : displays.indexWhere((d) => d.key == v),
                            hostX11Monitor: Platform.isLinux && v is String
                                ? v
                                : '',
                            hostMacDisplayUuid: Platform.isMacOS && v is String
                                ? v
                                : '',
                          ),
                        ),
                ),
              );
            },
          ),
          _Row(
            title: '最大采集分辨率',
            caption: '仅限制串流编码尺寸上限，超出时等比缩小，不会改变显示器物理分辨率',
            trailing: _Popup<(int, int)>(
              value: (s.hostMaxWidth, s.hostMaxHeight),
              options: {
                (0, 0): '自动',
                for (final (w, h, label) in HostCaptureConfig.resolutionOptions)
                  (w, h): '$label · $w×$h',
              },
              onChanged: captureLocked
                  ? null
                  : (v) => saveCapture(
                      app.settings.copyWith(
                        hostMaxWidth: v.$1,
                        hostMaxHeight: v.$2,
                      ),
                    ),
            ),
          ),
          _Row(
            title: '限制帧率和码率',
            trailing: _Switch(
              label: '限制帧率和码率',
              value: s.hostLimitVideoRates,
              onChanged: captureLocked
                  ? null
                  : (v) => saveCapture(app.settings.copyWith(hostLimitVideoRates: v)),
            ),
          ),
          _Row(
            title: '最大采集帧率',
            trailing: _Popup<int>(
              value: s.hostMaxFps,
              options: {
                for (final fps in HostCaptureConfig.fpsOptions) fps: '$fps FPS',
              },
              onChanged: captureLocked || !s.hostLimitVideoRates
                  ? null
                  : (v) => saveCapture(app.settings.copyWith(hostMaxFps: v)),
            ),
          ),
          _Row(
            title: '最大视频码率',
            trailing: _Popup<int>(
              value: s.hostMaxBitrateKbps,
              options: {
                for (final m in {
                  ...[2, 4, 8, 12, 20, 30, 45, 60],
                  s.hostMaxBitrateKbps ~/ 1000,
                }.toList()..sort())
                  m * 1000: '$m Mbps',
              },
              onChanged: captureLocked || !s.hostLimitVideoRates
                  ? null
                  : (v) => saveCapture(app.settings.copyWith(hostMaxBitrateKbps: v)),
            ),
          ),
          if (Platform.isMacOS)
            _Row(
              title: '固定帧率传输',
              caption: '画面静止时也按目标帧率发送。',
              trailing: _Switch(
                label: '固定帧率传输',
                value: s.hostFixedFrameRate,
                onChanged: captureLocked
                    ? null
                    : (v) => saveCapture(app.settings.copyWith(hostFixedFrameRate: v)),
              ),
            ),
          _Row(
            title: '视频编码格式',
            trailing: _Popup<VideoCodecPref>(
              value: s.hostCodec,
              options: const {
                VideoCodecPref.auto: '自动',
                VideoCodecPref.h264: 'H.264',
                VideoCodecPref.hevc: 'HEVC',
              },
              onChanged: captureLocked
                  ? null
                  : (v) => saveCapture(app.settings.copyWith(hostCodec: v)),
            ),
          ),
          if (Platform.isLinux)
            const _Row(title: '编码器模式', trailing: _Pill('软件编码'))
          else
            _Row(
              title: '编码器模式',
              trailing: _Popup<HostEncoderMode>(
                value: s.hostEncoderMode,
                options: const {
                  HostEncoderMode.auto: '自动',
                  HostEncoderMode.hardware: '硬件编码',
                  HostEncoderMode.software: '软件编码',
                },
                onChanged: captureLocked
                    ? null
                    : (v) => saveCapture(app.settings.copyWith(hostEncoderMode: v)),
              ),
            ),
        ],
      ),
      const _Header('访问与安全'),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.tag,
            title: '本机显示名称',
            enabled: !locked,
            trailing: SizedBox(
              width: _kTrailingWidth,
              height: 28,
              child: Focus(
                skipTraversal: true,
                onFocusChange: (focused) {
                  if (!focused) _saveAlias(app);
                },
                child: OsmiumField(
                  controller: _alias,
                  enabled: !locked,
                  inputFormatters: [LengthLimitingTextInputFormatter(32)],
                  onSubmitted: (_) => _saveAlias(app),
                ),
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.lock_shield,
            title: '启用固定安全代码',
            enabled: !locked,
            trailing: _Switch(
              label: '启用固定安全代码',
              value: s.useFixedAccessCode && hasFixed,
              onChanged: locked
                  ? null
                  : (v) async {
                      if (v && app.fixedAccessCode.isEmpty) {
                        if (!await _editFixedCode(app)) return;
                      }
                      await save(app.settings.copyWith(useFixedAccessCode: v));
                    },
            ),
          ),
          _Row(
            title: '临时代码刷新策略',
            trailing: _Popup<AccessCodeRefreshPolicy>(
              value: s.accessCodeRefreshPolicy,
              options: const {
                AccessCodeRefreshPolicy.manualOnly: '仅手动刷新',
                AccessCodeRefreshPolicy.afterEachSession: '每次会话结束后刷新',
                AccessCodeRefreshPolicy.onAppStartup: '每次启动及会话结束后刷新',
              },
              onChanged: locked
                  ? null
                  : (v) =>
                        save(app.settings.copyWith(accessCodeRefreshPolicy: v)),
            ),
          ),
          _Row(
            title: '固定安全代码',
            enabled: !locked,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: locked ? null : () => _editFixedCode(app),
              child: OsmiumText(hasFixed ? '修改' : '设置'),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.eye_slash,
            title: '允许隐私屏',
            caption: s.hostAllowPrivacyScreen ? '本机按 ⌃⌥⇧P 可退出隐私屏并断开连接。' : null,
            trailing: _Switch(
              label: '允许隐私屏',
              value: s.hostAllowInputControl && s.hostAllowPrivacyScreen,
              onChanged: privacyLocked || !s.hostAllowInputControl
                  ? null
                  : (v) =>
                        save(app.settings.copyWith(hostAllowPrivacyScreen: v)),
            ),
          ),
          _Row(
            title: '隐私屏壁纸',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (s.hostUsePrivacyWallpaper)
                  OsmiumButton(
                    secondary: true,
                    onPressed: privacyLocked || _choosingPrivacyWallpaper
                        ? null
                        : () => save(
                            app.settings.copyWith(
                              hostUsePrivacyWallpaper: false,
                            ),
                          ),
                    child: const OsmiumText('恢复黑屏'),
                  ),
                OsmiumButton(
                  secondary: true,
                  onPressed: privacyLocked || _choosingPrivacyWallpaper
                      ? null
                      : () => _choosePrivacyWallpaper(app),
                  child: OsmiumText(s.hostUsePrivacyWallpaper ? '更换图片' : '选择图片'),
                ),
              ],
            ),
          ),
        ],
      ),
      const _Header('被控连接提醒'),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.bell,
            title: '连接时显示系统通知',
            trailing: _Switch(
              label: '连接时显示系统通知',
              value: s.hostNotifyOnConnect,
              onChanged: locked
                  ? null
                  : (v) => save(app.settings.copyWith(hostNotifyOnConnect: v)),
            ),
          ),
          _Row(
            title: '连接时在程序坞提醒',
            trailing: _Switch(
              label: '连接时在程序坞提醒',
              value: s.hostFlashDockOnConnect,
              onChanged: locked
                  ? null
                  : (v) =>
                        save(app.settings.copyWith(hostFlashDockOnConnect: v)),
            ),
          ),
          _Row(
            title: '被控期间锁定应用窗口',
            trailing: _Switch(
              label: '被控期间锁定应用窗口',
              value: s.hostLockWindowDuringRemote,
              onChanged: locked
                  ? null
                  : (v) => save(
                      app.settings.copyWith(hostLockWindowDuringRemote: v),
                    ),
            ),
          ),
          if (Platform.isMacOS)
            FutureBuilder(
              future: _hostPermissions,
              builder: (_, snapshot) => _Row(
                title: _hostLockScreenLabel,
                caption: s.hostLockScreenAfterSession &&
                        snapshot.data?['input'] == false
                    ? '自动锁屏暂不可用，请恢复 Osmium 的辅助功能权限。'
                    : '被控串流结束后锁定本机屏幕，需要 Osmium 的辅助功能权限。',
                trailing: _Switch(
                  label: _hostLockScreenLabel,
                  value: s.hostLockScreenAfterSession,
                  onChanged: locked
                      ? null
                      : (v) async {
                          if (v &&
                              (await _platform.hostPermissionStatus())['input'] !=
                                  true) {
                            if (mounted) {
                              await _platform.openHostPermissionSettings('input');
                            }
                            return;
                          }
                          if (mounted && !app.host.streaming) {
                            await save(
                              app.settings.copyWith(hostLockScreenAfterSession: v),
                            );
                          }
                        },
                ),
              ),
            ),
        ],
      ),
      const _Header('声音与权限'),
      FutureBuilder(
        future: _hostPermissions,
        builder: (_, snapshot) => _Group(
          children: [
            for (final (permission, label, icon) in const [
              ('screen', '屏幕录制', CupertinoIcons.desktopcomputer),
              ('input', '辅助功能', CupertinoIcons.keyboard),
              ('microphone', '麦克风', CupertinoIcons.mic),
            ])
              _Row(
                icon: icon,
                title: label,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    _Pill(switch (snapshot.data?[permission]) {
                      true => '已授权',
                      false => '未授权',
                      _ => '—',
                    }),
                    OsmiumButton(
                      secondary: true,
                      onPressed: snapshot.data?.containsKey(permission) == true
                          ? () async {
                              final ok = await _platform
                                  .openHostPermissionSettings(permission);
                              if (!mounted) return;
                              setState(() {
                                _hostPermissions =
                                    _platform.hostPermissionStatus();
                              });
                              if (!ok) {
                                OsmiumToast.show(context, '无法打开系统设置');
                              }
                            }
                          : null,
                      child: Text(
                        snapshot.data?[permission] == true ? '系统设置' : '去授权',
                      ),
                    ),
                  ],
                ),
              ),
            if (Platform.isMacOS && app.supportsStandaloneFileHost)
              _fileDirectoryPermission(app),
            _Row(
              title: '列表中找不到 Osmium？',
              caption: '点击权限列表下方的 + 添加应用；屏幕录制授权后需要重新启动 Osmium 才会生效。',
            ),
          ],
        ),
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.speaker_2,
            title: '传输系统声音',
            trailing: _Switch(
              label: '传输系统声音',
              value: s.hostCaptureAudio,
              onChanged: (v) => save(s.copyWith(hostCaptureAudio: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.keyboard,
            title: '允许远端键鼠与手柄操作',
            trailing: _Switch(
              label: '允许远端键鼠与手柄操作',
              value: s.hostAllowInputControl,
              onChanged: (v) => save(s.copyWith(hostAllowInputControl: v)),
            ),
          ),
          _Row(
            title: '采集本地鼠标指针',
            trailing: _Switch(
              label: '采集本地鼠标指针',
              value: s.hostCaptureCursor,
              onChanged: (v) => save(s.copyWith(hostCaptureCursor: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.doc_on_clipboard,
            title: '允许同步本机剪贴板',
            trailing: _Switch(
              label: '允许同步本机剪贴板',
              value: s.hostAllowClipboard,
              onChanged: (v) => save(s.copyWith(hostAllowClipboard: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.doc_on_doc,
            title: '允许主控端使用文件传输',
            trailing: _Switch(
              label: '允许主控端使用文件传输',
              value: s.hostAllowFileTransfer,
              onChanged: (v) => save(s.copyWith(hostAllowFileTransfer: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.rocket,
            title: '允许快速启动程序',
            trailing: _Switch(
              label: '允许快速启动程序',
              value: s.hostAllowQuickLaunch,
              onChanged: (v) => save(s.copyWith(hostAllowQuickLaunch: v)),
            ),
          ),
          if (Platform.isLinux)
            _Row(
              icon: CupertinoIcons.lock_shield,
              title: '记住远程控制授权',
              caption: '再次开启远程控制时尝试复用系统授权',
              trailing: _Switch(
                label: '记住远程控制授权',
                value: s.hostRememberAuthorization,
                onChanged: (v) => save(s.copyWith(hostRememberAuthorization: v)),
              ),
            ),
        ],
      ),
      const _Header('高级选项'),
      _Group(
        children: [
          _Row(
            title: _captureEditing,
            caption: '允许调整画质、帧率和编码设置，下次连接生效。访问权限和安全设置仍需在断开后修改。',
            trailing: _Switch(
              label: _captureEditing,
              value: s.allowCaptureSettingsWhileControlled,
              onChanged: locked || app.host.controllerName != null
                  ? null
                  : (v) => save(app.settings.copyWith(allowCaptureSettingsWhileControlled: v)),
            ),
          ),
        ],
      ),
    ];
  }

  // 远程开关机

  List<Widget> _remotePower(AppController app) {
    final s = app.settings;
    return [
      const _Header('本机远程开关机', first: true),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.power,
            title: '允许同账户设备远程开关机/重启',
            trailing: _Switch(
              label: '允许同账户设备远程开关机/重启',
              value: s.hostAllowRemotePower,
              onChanged: (v) async {
                if (v &&
                    !await app.platformBridge.requestPowerAuthorization()) {
                  if (mounted) {
                    OsmiumToast.show(
                      context,
                      '请在系统设置的自动化权限中允许 Osmium 控制 System Events。',
                    );
                  }
                  return;
                }
                await app.updateSettings(
                  app.settings.copyWith(hostAllowRemotePower: v),
                );
              },
            ),
          ),
        ],
      ),
      const _Header('网卡与唤醒环境'),
      FutureBuilder(
        future: _wakeAddresses,
        builder: (context, snapshot) {
          final macs =
              (snapshot.data?['macs'] as List?)?.whereType<String>().toList() ??
              const <String>[];
          return _Group(
            children: [
              _Row(
                icon: CupertinoIcons.antenna_radiowaves_left_right,
                title: '已识别物理网卡',
                trailing: _Pill(macs.isEmpty ? '-' : macs.join('  ')),
              ),
              _Row(
                title: '远程开机使用说明',
                caption: '网络唤醒需要有线网络，并在 macOS 系统设置中开启「唤醒以供网络访问」。',
                trailing: OsmiumButton(
                  secondary: true,
                  onPressed: () => setState(
                    () => _wakeAddresses = _platform.ethernetWakeAddresses(),
                  ),
                  child: const OsmiumText('刷新'),
                ),
              ),
            ],
          );
        },
      ),
    ];
  }

  // 画面

  List<Widget> _video(AppController app) {
    final s = app.settings.forDecoder;
    final save = app.updateSettings;
    final selected = (s.desiredWidth, s.desiredHeight);
    final presets = OsmiumConstants.resolutionPresets;
    final rates = {...OsmiumConstants.fpsPresets, s.desiredFps}.toList()
      ..sort();
    final rec = OsmiumSettings.recommendedBitrateKbps(
      s.desiredWidth,
      s.desiredHeight,
      s.desiredFps,
      yuv444: s.enableYuv444,
    );
    final maxKbps = s.unlockBitrate ? 500000 : 150000;
    final dragging = _bitrateDraft != null;
    final bitrate = (_bitrateDraft ?? s.streamBitrateKbps).clamp(
      _bitrateMinKbps,
      maxKbps,
    );
    final auto = !dragging && s.autoBitrate;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.viewfinder,
            title: '分辨率',
            caption: selected != (app.settings.desiredWidth, app.settings.desiredHeight)
                ? '原分辨率超过 Linux 解码上限，已按 ${s.desiredWidth}×${s.desiredHeight} 请求串流'
                : '串流编码尺寸上限，超出时等比缩小，不会修改远端显示器分辨率',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Popup(
                  value: selected,
                  options: {
                    for (final (w, h) in presets) (w, h): '$w × $h',
                    if (!presets.contains(selected))
                      selected: '自定义 - ${selected.$1}×${selected.$2}',
                  },
                  onChanged: (v) => save(
                    app.settings.copyWith(
                      desiredWidth: v.$1,
                      desiredHeight: v.$2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OsmiumButton(
                  secondary: true,
                  onPressed: () => _customResolution(app),
                  child: const OsmiumText('自定义'),
                ),
              ],
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.speedometer,
            title: '帧率上限',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Popup(
                  value: s.desiredFps,
                  options: {for (final v in rates) v: '$v FPS'},
                  onChanged: (v) => save(app.settings.copyWith(desiredFps: v)),
                ),
                const SizedBox(width: 8),
                OsmiumButton(
                  secondary: true,
                  onPressed: () => _customFps(app),
                  child: const OsmiumText('自定义'),
                ),
              ],
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.waveform,
            title: '视频码率',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!auto && bitrate != rec) ...[
                  OsmiumButton(
                    secondary: true,
                    onPressed: () {
                      _bitrateTimer?.cancel();
                      _pendingBitrateSave = null;
                      setState(() => _bitrateDraft = null);
                      save(
                        app.settings.copyWith(
                          autoBitrate: true,
                          desiredBitrateKbps: rec,
                        ),
                      );
                    },
                    child: OsmiumText('推荐${(rec / 1000).round()} Mbps'),
                  ),
                  const SizedBox(width: 8),
                ],
                _Pill('${(bitrate / 1000).toStringAsFixed(1)} Mbps'),
              ],
            ),
            footer: MacosSlider(
              min: _bitrateMinKbps.toDouble(),
              max: maxKbps.toDouble(),
              value: bitrate.toDouble(),
              semanticLabel: '视频码率',
              onChanged: (v) => _dragBitrate(app, v),
            ),
          ),
          _Row(
            title: '自动匹配推荐码率',
            trailing: _Switch(
              label: '自动匹配推荐码率',
              value: auto,
              onChanged: (v) => save(app.settings.copyWith(autoBitrate: v)),
            ),
          ),
          _Row(
            title: '解锁超高码率上限',
            trailing: _Switch(
              label: '解锁超高码率上限',
              value: s.unlockBitrate,
              onChanged: (v) => save(
                app.settings.copyWith(
                  unlockBitrate: v,
                  desiredBitrateKbps: v
                      ? null
                      : app.settings.desiredBitrateKbps.clamp(
                          _bitrateMinKbps,
                          150000,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.macwindow,
            title: '串流窗口模式',
            trailing: _Popup(
              value: s.sessionWindowMode,
              options: const {
                SessionWindowMode.windowed: '窗口',
                SessionWindowMode.fullScreen: '全屏',
              },
              onChanged: (v) => save(s.copyWith(sessionWindowMode: v)),
            ),
          ),
          if (Platform.isMacOS)
            _Row(
              title: '关闭远控窗口前确认',
              trailing: _Switch(
                label: '关闭远控窗口前确认',
                value: s.confirmCloseSessionWindow,
                onChanged: (v) => save(s.copyWith(confirmCloseSessionWindow: v)),
              ),
            ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.film,
            title: '视频编码格式',
            trailing: _Popup(
              value: s.codecPref,
              options: {
                VideoCodecPref.auto: '自动选择',
                VideoCodecPref.h264: 'H.264',
                VideoCodecPref.hevc: 'HEVC',
                if (_supportsAv1 || s.codecPref == VideoCodecPref.av1)
                  VideoCodecPref.av1: _supportsAv1 ? 'AV1' : 'AV1（不可用）',
              },
              onChanged: (v) => save(s.copyWith(codecPref: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.sun_max,
            title: 'HDR 串流',
            caption: '被控端开启 HDR 时启用 10-bit PQ 串流并自动色调映射',
            trailing: _Switch(
              label: 'HDR 串流',
              value: s.enableHdr,
              onChanged: (v) => save(s.copyWith(enableHdr: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.chart_bar,
            title: '默认显示性能监控悬浮窗',
            trailing: _Popup(
              value: s.osdLevel,
              options: const {
                OsdLevel.off: '关闭',
                OsdLevel.compact: '简洁',
                OsdLevel.standard: '标准',
                OsdLevel.detailed: '详细',
              },
              onChanged: (v) => save(s.copyWith(osdLevel: v)),
            ),
          ),
        ],
      ),
    ];
  }

  void _dragBitrate(AppController app, double value) {
    final kbps = (value / 500).round() * 500;
    setState(() => _bitrateDraft = kbps);
    _bitrateTimer?.cancel();
    _pendingBitrateSave = () {
      _pendingBitrateSave = null;
      app.updateSettings(
        app.settings.copyWith(autoBitrate: false, desiredBitrateKbps: kbps),
      );
    };
    _bitrateTimer = Timer(const Duration(milliseconds: 350), () {
      _pendingBitrateSave?.call();
      if (mounted) setState(() => _bitrateDraft = null);
    });
  }

  Future<void> _customResolution(AppController app) async {
    final s = app.settings.forDecoder;
    final value = await showOsmiumTextInput(
      context,
      title: '自定义分辨率',
      initial: '${s.desiredWidth}×${s.desiredHeight}',
    );
    if (!mounted || value == null) return;
    final m = RegExp(r'^(\d{3,4})\s*[x×]\s*(\d{3,4})$').firstMatch(value);
    final w = int.tryParse(m?[1] ?? '');
    final h = int.tryParse(m?[2] ?? '');
    if (w == null ||
        h == null ||
        w < 320 ||
        w > 7680 ||
        h < 240 ||
        h > 4320 ||
        w.isOdd ||
        h.isOdd) {
      OsmiumToast.show(context, '请输入有效的偶数分辨率，如 1920×1080');
      return;
    }
    if (OsmiumConstants.fitDecoderResolution(w, h) != (w, h)) {
      OsmiumToast.show(context, '超过 Linux 解码上限，请将总像素数降至 16,777,216 以内');
      return;
    }
    await app.updateSettings(
      app.settings.copyWith(desiredWidth: w, desiredHeight: h),
    );
  }

  Future<void> _customFps(AppController app) async {
    final text = await showOsmiumTextInput(
      context,
      title: '自定义帧率',
      initial: '${app.settings.desiredFps}',
      maxLength: 3,
    );
    if (!mounted || text == null) return;
    final parsed = int.tryParse(text);
    if (parsed == null ||
        parsed < OsmiumConstants.minStreamFps ||
        parsed > OsmiumConstants.maxStreamFps) {
      OsmiumToast.show(context, '请输入${OsmiumConstants.minStreamFps}–${OsmiumConstants.maxStreamFps} FPS');
      return;
    }
    await app.updateSettings(app.settings.copyWith(desiredFps: parsed));
  }

  // 音频与输入

  List<Widget> _audioInput(AppController app) {
    final s = app.settings;
    final save = app.updateSettings;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.speaker_slash,
            title: '失焦静音',
            trailing: _Switch(
              label: '失焦静音',
              value: s.muteOnFocusLoss,
              onChanged: (v) => save(app.settings.copyWith(muteOnFocusLoss: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.speaker_2,
            title: '播放被控端声音',
            trailing: _Switch(
              label: '播放被控端声音',
              value: s.enableAudio,
              onChanged: (v) => save(app.settings.copyWith(enableAudio: v)),
            ),
          ),
          _Row(
            title: '连接时静音被控端扬声器',
            trailing: _Switch(
              label: '连接时静音被控端扬声器',
              value: s.muteHostSpeakers,
              onChanged: s.enableAudio
                  ? (v) => save(app.settings.copyWith(muteHostSpeakers: v))
                  : null,
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.command,
            title: '捕获系统快捷键',
            trailing: _Switch(
              label: '捕获系统快捷键',
              value: s.captureSystemKeys,
              onChanged: (v) async {
                if (v &&
                    !await app.platformBridge.isAccessibilityTrusted(
                      prompt: true,
                    )) {
                  if (mounted) {
                    OsmiumToast.show(context, '请在系统设置中允许 Osmium 使用辅助功能。');
                  }
                  return;
                }
                await save(app.settings.copyWith(captureSystemKeys: v));
              },
            ),
          ),
          _Row(
            title: 'Command 键映射',
            trailing: _Popup(
              value: s.commandKeyMapping,
              options: const {
                CommandKeyMapping.ctrl: 'Ctrl',
                CommandKeyMapping.win: 'Windows',
              },
              onChanged: (v) => save(s.copyWith(commandKeyMapping: v)),
            ),
          ),
          _Row(
            title: '绝对鼠标模式',
            trailing: _Switch(
              label: '绝对鼠标模式',
              value: s.absoluteMouse,
              onChanged: (v) => save(s.copyWith(absoluteMouse: v)),
            ),
          ),
          _Row(
            title: '交换鼠标左右键',
            trailing: _Switch(
              label: '交换鼠标左右键',
              value: s.swapMouseButtons,
              onChanged: (v) => save(s.copyWith(swapMouseButtons: v)),
            ),
          ),
          _Row(
            title: '反转鼠标滚轮',
            trailing: _Switch(
              label: '反转鼠标滚轮',
              value: s.reverseScroll,
              onChanged: (v) => save(s.copyWith(reverseScroll: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.gamecontroller,
            title: '长按 Start 键启用手柄鼠标',
            trailing: _Switch(
              label: '长按 Start 键启用手柄鼠标',
              value: s.gamepadMouse,
              onChanged: (v) => save(app.settings.copyWith(gamepadMouse: v)),
            ),
          ),
          _Row(
            title: '支持多手柄接入',
            trailing: _Switch(
              label: '支持多手柄接入',
              value: s.multiController,
              onChanged: (v) => save(s.copyWith(multiController: v)),
            ),
          ),
          _Row(
            title: '交换手柄A/B与X/Y按键',
            trailing: _Switch(
              label: '交换手柄A/B与X/Y按键',
              value: s.swapFaceButtons,
              onChanged: (v) => save(s.copyWith(swapFaceButtons: v)),
            ),
          ),
          _Row(
            title: '窗口失焦时保持手柄输入',
            trailing: _Switch(
              label: '窗口失焦时保持手柄输入',
              value: s.backgroundGamepad,
              onChanged: (v) => save(s.copyWith(backgroundGamepad: v)),
            ),
          ),
        ],
      ),
    ];
  }

  // 网络

  List<Widget> _network(AppController app) {
    final s = app.settings;
    final save = app.updateSettings;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.link,
            title: '信令服务器',
            caption: s.signalingServerOverride.isEmpty
                ? '默认官方服 (${OsmiumConstants.defaultSignalingUrl})'
                : s.signalingServerOverride,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (s.signalingServerOverride.isNotEmpty)
                  OsmiumButton(
                    secondary: true,
                    onPressed: () =>
                        save(s.copyWith(signalingServerOverride: '')),
                    child: const OsmiumText('恢复默认'),
                  ),
                OsmiumButton(
                  secondary: true,
                  onPressed: () async {
                    final text = await showOsmiumTextInput(
                      context,
                      title: '信令服务器',
                      initial: app.settings.signalingServerOverride,
                      placeholder:
                          '留空使用默认 (${OsmiumConstants.defaultSignalingUrl})',
                      maxLength: 256,
                      validate: (value) =>
                          SignalingClient.isValidServerOverride(value)
                              ? null
                              : '请输入有效的服务器地址，或留空使用默认官方服。',
                    );
                    if (!mounted || text == null) return;
                    await save(
                      app.settings.copyWith(
                        signalingServerOverride:
                            SignalingClient.normalizeServerOverride(text),
                      ),
                    );
                  },
                  child: OsmiumText(
                    s.signalingServerOverride.isEmpty ? '自定义' : '修改',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.antenna_radiowaves_left_right,
            title: 'STUN 端口',
            trailing: OsmiumButton(
              secondary: true,
              onPressed: s.relayOnly
                  ? null
                  : () async {
                      final text = await showOsmiumTextInput(
                        context,
                        title: 'STUN 端口',
                        initial: '${app.settings.stunPortOverride}',
                        placeholder: '0：自动',
                        maxLength: 5,
                      );
                      if (!mounted || text == null) return;
                      final port = int.tryParse(text);
                      if (port == null || port < 0 || port > 65535) {
                        OsmiumToast.show(context, '请输入 0–65535');
                        return;
                      }
                      await save(app.settings.copyWith(stunPortOverride: port));
                    },
              child: OsmiumText(
                s.stunPortOverride == 0 ? '自动' : '${s.stunPortOverride}',
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.arrow_up_arrow_down,
            title: '被控端直连视频 UDP 包大小',
            trailing: OsmiumButton(
              secondary: true,
              onPressed: app.host.streaming || s.relayOnly
                  ? null
                  : () async {
                      const min = HostCaptureConfig.minUdpVideoMtu;
                      const max = HostCaptureConfig.maxUdpVideoMtu;
                      final text = await showOsmiumTextInput(
                        context,
                        title: '直连视频 UDP 包大小',
                        initial: '${app.settings.udpVideoMtu}',
                        placeholder: '0 为自动，或输入 $min–$max 字节',
                        maxLength: 4,
                        validate: (text) {
                          final size = int.tryParse(text);
                          return size != null &&
                                  (size == 0 || size >= min && size <= max)
                              ? null
                              : '请输入 0 或 $min–$max。';
                        },
                      );
                      if (!mounted || text == null || app.host.streaming) {
                        return;
                      }
                      await save(
                        app.settings.copyWith(udpVideoMtu: int.parse(text)),
                      );
                    },
              child: OsmiumText(s.udpVideoMtu == 0 ? '自动' : '${s.udpVideoMtu} 字节'),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.globe,
            title: '绕过本地代理',
            trailing: _Switch(
              label: '绕过本地代理',
              value: s.bypassLocalProxy,
              onChanged: (v) => save(s.copyWith(bypassLocalProxy: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.cloud,
            title: '仅使用云端中继',
            trailing: _Switch(
              label: '仅使用云端中继',
              value: s.relayOnly,
              onChanged: (v) => save(s.copyWith(relayOnly: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.shield,
            title: '保守打洞模式',
            caption: '路由器易断流或卡顿时开启，降低 P2P 探测并发',
            trailing: _Switch(
              label: '保守打洞模式',
              value: s.conservativeNatPunch,
              onChanged: (v) => save(s.copyWith(conservativeNatPunch: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.lock_shield,
            title: '加密传输',
            trailing: _Switch(
              label: '加密传输',
              value: s.enableEncryption,
              onChanged: (v) async {
                if (v ||
                    await showOsmiumConfirm(
                      context,
                      title: '关闭端到端加密？',
                      message: '此设置影响未要求强制加密的主服务。其他会话仍会加密。',
                      destructive: true,
                    )) {
                  await save(app.settings.copyWith(enableEncryption: v));
                }
              },
            ),
          ),
        ],
      ),
    ];
  }

  // 设备管理

  List<Widget> _devices(AppController app) {
    final s = app.settings;
    final localId = app.identity.deviceId;
    final devices = app.accountDevices;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.sidebar_left,
            title: '在侧边栏显示同账户设备',
            trailing: _Switch(
              label: '在侧边栏显示同账户设备',
              value: s.showSidebarDevices,
              onChanged: (v) =>
                  app.updateSettings(s.copyWith(showSidebarDevices: v)),
            ),
          ),
        ],
      ),
      if (!app.isLoggedIn)
        _Group(
          children: [
            _Row(
              icon: CupertinoIcons.person_crop_circle,
              title: '尚未登录账户',
              trailing: OsmiumButton(
                onPressed: () =>
                    ShellScope.of(context).navigate(ShellDestination.account),
                child: const OsmiumText('前往登录'),
              ),
            ),
          ],
        )
      else ...[
        _Group(
          children: [
            _Row(
              icon: CupertinoIcons.desktopcomputer,
              title: '同账户已登录设备',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OsmiumText(
                    '${devices.length} / 1000',
                    style: MacosTheme.of(context).typography.footnote.copyWith(
                      color: OsmiumMacTheme.secondaryText(context),
                      fontFeatures: OsmiumMacTheme.tabular,
                    ),
                  ),
                  const SizedBox(width: 10),
                  OsmiumButton(
                    secondary: true,
                    onPressed: app.refreshingDevices
                        ? null
                        : () => app.refreshAccountDevices(),
                    child: const OsmiumText('刷新'),
                  ),
                ],
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, d) in devices.indexed) ...[
                if (i > 0) const SizedBox(height: 6),
                _deviceCard(app, d, localId),
              ],
            ],
          ),
        ),
      ],
    ];
  }

  Widget _deviceCard(AppController app, AccountDeviceDto d, String localId) {
    final s = app.settings;
    final id = DeviceIdentity.normalizeDeviceId(d.deviceId);
    final formatted = DeviceIdentity.formatDeviceId(d.deviceId);
    final isSelf = id == localId;
    final name = d.displayName.isEmpty ? formatted : d.displayName;
    final status = d.isBeingControlled
        ? '被控中'
        : d.isOnline
        ? '在线'
        : '离线';
    final locked =
        app.host.controllerName != null ||
        app.host.streaming ||
        _deviceActionsInFlight.contains(id);
    final power = !isSelf && d.isComputerDevice && d.allowRemotePower;
    final canPower = !locked && app.isProfileComplete;
    return _Group(
      children: [
        _Row(
          icon: CupertinoIcons.desktopcomputer,
          title: isSelf ? '$name - $formatted - 本机' : '$name - $formatted',
          caption: [
            status,
            d.osVersion,
            d.lastIp,
          ].where((e) => e.isNotEmpty).join(' - '),
          footer: isSelf
              ? null
              : Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (power && !d.isOnline)
                        _deviceButton(
                          '远程开机',
                          canPower && d.wolMacs.isNotEmpty
                              ? () => _devicePower(app, d, name, 'wake', '远程开机')
                              : null,
                        ),
                      if (power && d.isOnline) ...[
                        _deviceButton(
                          '远程重启',
                          canPower
                              ? () => _devicePower(
                                  app,
                                  d,
                                  name,
                                  'restart',
                                  '远程重启',
                                )
                              : null,
                        ),
                        _deviceButton(
                          '远程关机',
                          canPower
                              ? () => _devicePower(
                                  app,
                                  d,
                                  name,
                                  'shutdown',
                                  '远程关机',
                                )
                              : null,
                        ),
                      ],
                      _deviceButton(
                        '重命名',
                        locked ? null : () => _renameDevice(app, d, name),
                      ),
                      _deviceButton(
                        '退出设备',
                        locked ? null : () => _signOutDevice(app, d, name),
                      ),
                    ],
                  ),
                ),
          trailing: isSelf || !d.supportsRemoteHost
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OsmiumText(
                      '侧边栏显示',
                      style: MacosTheme.of(context).typography.footnote
                          .copyWith(
                            color: OsmiumMacTheme.secondaryText(context),
                          ),
                    ),
                    const SizedBox(width: 8),
                    _Switch(
                      label: '$name 侧边栏显示',
                      value: !s.hiddenSidebarDeviceIds.contains(id),
                      onChanged: s.showSidebarDevices
                          ? (show) {
                              final hidden = app.settings.hiddenSidebarDeviceIds
                                  .toSet();
                              show ? hidden.remove(id) : hidden.add(id);
                              app.updateSettings(
                                app.settings.copyWith(
                                  hiddenSidebarDeviceIds: hidden.toList(),
                                ),
                              );
                            }
                          : null,
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _deviceButton(String label, VoidCallback? onPressed) =>
      OsmiumButton(secondary: true, onPressed: onPressed, child: OsmiumText(label));

  Future<void> _runDeviceAction(
    AppController app,
    AccountDeviceDto device,
    Future<String?> Function(bool Function() stillAllowed) run,
  ) async {
    bool stillAllowed() =>
        mounted &&
        app.isLoggedIn &&
        app.host.controllerName == null &&
        !app.host.streaming;
    final id = DeviceIdentity.normalizeDeviceId(device.deviceId);
    if (!stillAllowed() || !_deviceActionsInFlight.add(id)) return;
    setState(() {});
    try {
      final message = await run(stillAllowed);
      if (mounted && message != null) OsmiumToast.show(context, message);
    } finally {
      _deviceActionsInFlight.remove(id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _devicePower(
    AppController app,
    AccountDeviceDto device,
    String name,
    String action,
    String label,
  ) => _runDeviceAction(app, device, (stillAllowed) async {
    if (action != 'wake' &&
        !await showOsmiumConfirm(
          context,
          title: '$label「$name」？',
          confirmLabel: label,
          destructive: true,
        )) {
      return null;
    }
    if (!stillAllowed() || !app.isProfileComplete) return null;
    final current = app.findAccountDevice(device.deviceId);
    if (current == null ||
        !current.isComputerDevice ||
        !current.allowRemotePower ||
        (action == 'wake'
            ? current.isOnline || current.wolMacs.isEmpty
            : !current.isOnline)) {
      return '设备状态已变化，请刷新后重试。';
    }
    final result = await app.executeRemotePowerAction(current, action);
    return result.message;
  });

  Future<void> _renameDevice(
    AppController app,
    AccountDeviceDto device,
    String name,
  ) => _runDeviceAction(app, device, (stillAllowed) async {
    final next = await showOsmiumTextInput(
      context,
      title: '重命名设备',
      initial: name,
      maxLength: 32,
    );
    if (next == null || next.isEmpty || !stillAllowed()) return null;
    return await app.renameRemoteDevice(device.deviceId, next)
        ? '设备名称已更新'
        : '重命名失败';
  });

  Future<void> _signOutDevice(
    AppController app,
    AccountDeviceDto device,
    String name,
  ) => _runDeviceAction(app, device, (stillAllowed) async {
    if (!await showOsmiumConfirm(
          context,
          title: '退出「$name」？',
          confirmLabel: '退出设备',
          destructive: true,
        ) ||
        !stillAllowed()) {
      return null;
    }
    if (!await app.removeRemoteDevice(device.deviceId)) return '退出设备失败';
    final hidden = app.settings.hiddenSidebarDeviceIds;
    final id = DeviceIdentity.normalizeDeviceId(device.deviceId);
    if (hidden.contains(id)) {
      await app.updateSettings(
        app.settings.copyWith(
          hiddenSidebarDeviceIds: hidden.where((value) => value != id).toList(),
        ),
      );
    }
    return '设备已退出账户';
  });

  // 关于

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    final app = ref.read(appControllerProvider);
    if (app.host.controllerName != null) return;
    setState(() => _checkingUpdate = true);
    try {
      final installed = await _version;
      if (installed == null) throw StateError('Missing installed version');
      final update = await MacUpdate.check(
        installed,
        app.signaling.proxy,
        baseUrl: app.accountService.apiBaseUrl,
      );
      if (!mounted || app.host.controllerName != null) return;
      if (update == null) {
        OsmiumToast.show(context, '已是最新版本');
      } else if (update.download == null) {
        await showOsmiumAlert(
          context,
          title: '发现新版本 ${update.version}',
          message: '当前没有可用的下载链接。',
        );
      } else if (await showOsmiumConfirm(
            context,
            title: '发现新版本 ${update.version}',
            message: update.notes,
            confirmLabel: '下载',
          ) &&
          mounted) {
        final opened = await _platform.openExternalUrl(
          update.download.toString(),
        );
        if (!opened && mounted) OsmiumToast.show(context, '无法打开下载链接');
      }
    } on Exception {
      if (mounted) OsmiumToast.show(context, '无法检查更新');
    } on StateError {
      if (mounted) OsmiumToast.show(context, '无法读取软件版本');
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  List<Widget> _about() {
    final theme = MacosTheme.of(context);
    void open(String url) => _platform.openExternalUrl(url);
    String displayVersion(String? installed) {
      if (installed == null) return '';
      final version = installed.split('+').first;
      final display = RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)
          ? '$version.0'
          : version;
      return 'Version $display${installed.substring(version.length)}';
    }

    return [
      OsmiumCard(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 34),
        child: Column(
          children: [
            const Image(
              image: AssetImage('assets/images/osmium_logo.png'),
              width: 112,
              height: 112,
            ),
            const SizedBox(height: 12),
            OsmiumText(
              'OsmiumRemote',
              style: theme.typography.largeTitle.copyWith(
                fontSize: 28,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.info_circle,
            title: '软件版本',
            trailing: FutureBuilder(
              future: _version,
              builder: (_, v) => OsmiumText(
                displayVersion(v.data),
                style: theme.typography.body.copyWith(
                  color: OsmiumMacTheme.secondaryText(context),
                  fontFeatures: OsmiumMacTheme.tabular,
                ),
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.arrow_down_circle,
            title: '软件更新',
            trailing: OsmiumButton(
              secondary: true,
              onPressed: _checkingUpdate ? null : _checkForUpdate,
              child: OsmiumText(_checkingUpdate ? '正在检查…' : '检查更新'),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.chevron_left_slash_chevron_right,
            title: 'Osmium',
            trailing: _Link(
              'OsmiumRemote/Osmium',
              onTap: () => open('https://github.com/OsmiumRemote/Osmium'),
            ),
          ),
          _Row(
            icon: CupertinoIcons.chevron_left_slash_chevron_right,
            title: 'Osmium Web',
            trailing: _Link(
              'OsmiumRemote/OsmiumWeb',
              onTap: () => open('https://github.com/OsmiumRemote/OsmiumWeb'),
            ),
          ),
        ],
      ),
    ];
  }
}

// Layout constants from Windows SettingsRowCard: padding 18,13, a 28px icon
// column, 14px gap, 38px minimum content height, 195px combo boxes.
const double _kIconSlot = 28;
const double _kIconGap = 14;
const double _kTrailingWidth = 200;

/// Vertical stack with the Windows panel spacing (8).
class _Panel extends StatelessWidget {
  const _Panel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          children[i],
        ],
      ],
    );
  }
}

/// Section title (Windows OsmiumSectionHeaderStyle).
class _Header extends StatelessWidget {
  const _Header(this.text, {this.first = false});

  final String text;
  final bool first;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 10),
      child: SectionHeader(text),
    );
  }
}

/// Card of rows split by full-width hairlines. A lone row uses the smaller
/// standalone radius, as on Windows.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final divider = OsmiumMacTheme.divider(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: OsmiumMacTheme.cardFill(context),
        borderRadius: BorderRadius.circular(
          children.length > 1 ? OsmiumMacTheme.cardRadius : 8,
        ),
        border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Container(height: 1, color: divider),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    this.icon,
    this.caption,
    this.trailing,
    this.footer,
    this.enabled = true,
  });

  final String title;
  final IconData? icon;
  final String? caption;
  final Widget? trailing;
  final Widget? footer;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = MacosTheme.of(context);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 38),
      child: Row(
        children: [
          SizedBox(
            width: _kIconSlot,
            child: icon == null ? null : MacosIcon(icon, size: 20),
          ),
          const SizedBox(width: _kIconGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                OsmiumText(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.body.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (caption != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: OsmiumText(
                      caption!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.footnote.copyWith(
                        color: OsmiumMacTheme.secondaryText(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Opacity(opacity: enabled ? 1 : 0.45, child: row),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(
                top: 10,
                left: _kIconSlot + _kIconGap,
              ),
              child: footer,
            ),
        ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return GlassFocus(
      onActivate: onChanged == null ? null : () => onChanged!(!value),
      child: Semantics(
        label: label,
        child: GlassSwitch(value: value, onChanged: onChanged),
      ),
    );
  }
}

/// Fixed-width pop-up button so every row's selector lines up.
class _Popup<T> extends StatelessWidget {
  const _Popup({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;

  List<GlassMenuItem<T>> get _items => [
    for (final e in options.entries)
      GlassMenuItem<T>(value: e.key, label: e.value),
  ];

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final picked = await showGlassMenu<T>(
      context,
      anchor: box.localToGlobal(Offset.zero) & box.size,
      items: _items,
      selected: value,
      hasSelection: true,
    );
    if (picked != null) onChanged?.call(picked.value);
  }

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (context) => GlassFocus(
        onActivate: onChanged == null ? null : () => _open(context),
        child: SizedBox(
          width: _kTrailingWidth,
          child: GlassPopupButton<T>(
            value: options.containsKey(value) ? value : null,
            items: _items,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }
}

/// Read-only value capsule (Windows OsmiumSubtlePillBrush).
class _Pill extends StatelessWidget {
  const _Pill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = GlassTheme.of(context);
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.controlFill,
        borderRadius: BorderRadius.circular(6),
      ),
      child: OsmiumText(
        text,
        maxLines: 1,
        style: MacosTheme.of(context).typography.body.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: OsmiumMacTheme.tabular,
        ),
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link(this.text, {required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GlassFocus(
      onActivate: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: OsmiumText(
              text,
              style: MacosTheme.of(context).typography.body
                  .copyWith(color: OsmiumMacTheme.brand(context)),
            ),
          ),
        ),
      ),
    );
  }
}

/// macOS segmented control in place of the Windows top NavigationView.
class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = GlassTheme.of(context);
    return Container(
      height: 30,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.controlFill,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: t.cardBorder, width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++)
            Semantics(
              selected: i == selected,
              button: true,
              child: GlassFocus(
                onActivate: () => onChanged(i),
                child: GlassPressable(
                  onPressed: () => onChanged(i),
                  builder: (context, hovered, pressed) {
                    final on = i == selected;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on
                            ? (t.isDark
                                  ? const Color(0x47FFFFFF)
                                  : const Color(0xFFFFFFFF))
                            : (hovered ? t.hover : null),
                        borderRadius: BorderRadius.circular(13),
                        boxShadow: on
                            ? const [
                                BoxShadow(
                                  color: Color(0x26000000),
                                  blurRadius: 3,
                                  offset: Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: OsmiumText(
                        labels[i],
                        style: t.callout.copyWith(
                          fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}
