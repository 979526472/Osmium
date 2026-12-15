import 'package:osmium_mac/core/strings.dart';
import 'package:osmium_mac/ui/shell/window_language.dart';

// Renders the main pages with demo data: flutter test tool/screenshots_test.dart
import 'dart:async';

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/app.dart';
import 'package:osmium_mac/ui/shell/mac_shell.dart';
import 'package:osmium_mac/ui/files/standalone_file_page.dart';
import 'package:osmium_mac/core/models/account_models.dart';
import 'package:osmium_mac/core/models/device_identity.dart';
import 'package:osmium_mac/core/models/host_status.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';
import 'package:osmium_mac/services/account/account_service.dart';
import 'package:osmium_mac/services/engine/osmium_engine.dart';
import 'package:osmium_mac/services/engine/platform_bridge.dart';
import 'package:osmium_mac/services/session/host_session_controller.dart';
import 'package:osmium_mac/services/session/remote_session_controller.dart';
import 'package:osmium_mac/services/signaling/signaling_client.dart';
import 'package:osmium_mac/services/storage/secure_storage_service.dart';
import 'package:osmium_mac/services/storage/settings_repository.dart';
import 'package:osmium_mac/state/app_controller.dart';
import 'package:osmium_mac/ui/session/remote_session_page.dart';
import 'package:osmium_mac/ui/widgets/osmium_card.dart';

final _bridge = _DemoBridge();
final _now = DateTime(2026, 11, 30, 10).millisecondsSinceEpoch;

class _DemoBridge extends PlatformBridge {
  @override
  Future<List<GamepadInfo>> listGamepads() async => const [
    GamepadInfo(
      index: 0,
      name: 'DualSense Wireless Controller',
      vendor: 'Sony',
    ),
  ];

  @override
  Future<Map<Object?, Object?>?> desktopOptions() async => {
    'menuBar': true,
    'login': false,
  };

  @override
  Stream<NativeInputEvent> get events => const Stream.empty();

  @override
  Future<String?> desktopWallpaperPath() async =>
      r'C:\Windows\Web\4K\Wallpaper\Windows\img0_1920x1200.jpg';
}

class _DemoHost extends HostSessionController {
  _DemoHost(AppController app)
    : super(app.signaling, app.engine, app.platformBridge, () => app.settings);

  @override
  bool get enabled => true;

  @override
  String get code => 'K7M4Q2';
}

typedef _LaunchResult = ({
  bool ok,
  String message,
  String deviceName,
  bool cancelled,
});

/// Answers the add-wizard's browse/validate requests like a Studio PC host.
class _DemoSignaling extends SignalingClient {
  final _browse = StreamController<QuickLaunchBrowseResult>.broadcast(
    sync: true,
  );
  final _validate = StreamController<QuickLaunchValidateResult>.broadcast(
    sync: true,
  );
  static const _steam = r'C:\Program Files (x86)\Steam';
  int browseRequests = 0;

  @override
  Stream<QuickLaunchBrowseResult> get quickLaunchBrowseResponseStream =>
      _browse.stream;

  @override
  Stream<QuickLaunchValidateResult> get quickLaunchValidateResponseStream =>
      _validate.stream;

  @override
  bool sendQuickLaunchBrowseRequest({
    required String requestId,
    required String targetDeviceId,
    required String path,
  }) {
    browseRequests++;
    _browse.add(
      QuickLaunchBrowseResult(
        requestId: requestId,
        hostDeviceId: targetDeviceId,
        ok: true,
        currentPath: _steam,
        parentPath: r'C:\Program Files (x86)',
        directories: const [
          QuickLaunchBrowseEntry(name: 'bin', path: '$_steam\\bin'),
          QuickLaunchBrowseEntry(name: 'config', path: '$_steam\\config'),
          QuickLaunchBrowseEntry(name: 'steamapps', path: '$_steam\\steamapps'),
        ],
        executables: const [
          QuickLaunchBrowseEntry(name: 'steam.exe', path: '$_steam\\steam.exe'),
          QuickLaunchBrowseEntry(
            name: 'uninstall.exe',
            path: '$_steam\\uninstall.exe',
          ),
        ],
      ),
    );
    return true;
  }

  @override
  bool sendQuickLaunchValidateRequest({
    required String requestId,
    required String targetDeviceId,
    required String path,
  }) {
    scheduleMicrotask(
      () => _validate.add(
        QuickLaunchValidateResult(
          requestId: requestId,
          hostDeviceId: targetDeviceId,
          ok: true,
          directoryPath: _steam,
          resolvedExePath: path,
          suggestedName: 'Steam',
        ),
      ),
    );
    return true;
  }

  @override
  void dispose() {
    _browse.close();
    _validate.close();
    super.dispose();
  }
}

/// A streaming session: two displays (second active), host screen locked.
class _DemoSession extends RemoteSessionController {
  _DemoSession(AppController app)
    : super(
        engine: OsmiumEngine(),
        platformBridge: _bridge,
        signaling: app.signaling,
        initialSettings: app.settings.copyWith(osdLevel: OsdLevel.standard),
      );

  int _active = 1;

  @override
  SessionPhase get phase => SessionPhase.streaming;

  @override
  bool get hasReceivedFirstFrame => true;

  @override
  int? get textureId => null;

  @override
  HostSessionStatusDto get hostStatus => HostSessionStatusDto(
    platform: 'windows',
    activeDisplayIndex: _active,
    screenLocked: true,
    displays: const [
      HostDisplayDto(
        index: 0,
        width: 2560,
        height: 1440,
        refreshRate: 144,
        isPrimary: true,
        name: r'\\.\DISPLAY1',
        deviceName: 'DELL U2723QE',
      ),
      HostDisplayDto(
        index: 1,
        width: 1920,
        height: 1080,
        refreshRate: 60,
        isPrimary: false,
        name: r'\\.\DISPLAY2',
        deviceName: 'LG HDR 4K',
      ),
    ],
  );

  @override
  SessionStatsSnapshot get stats => const SessionStatsSnapshot(
    fps: 120,
    rttMs: 6,
    bitrateKbps: 42000,
    codecId: 2,
    videoWidth: 1920,
    videoHeight: 1080,
  );

  @override
  Future<void> connect(SessionConnectRequest req, {required String ltoken}) =>
      Future.value();

  @override
  Future<void> disconnect({
    bool notifySignaling = true,
    bool resetState = true,
  }) => Future.value();

  @override
  void switchDisplay(int displayIndex) {
    _active = displayIndex;
    notifyListeners();
  }
}

class _DemoApp extends AppController {
  _DemoApp({
    required super.accountService,
    required super.signaling,
    required this.loggedIn,
    this.dark = false,
    required this.language,
  }) : super(settingsRepo: SettingsRepository(), platformBridge: _bridge);

  final bool loggedIn;
  final bool dark;
  AppLanguage language;
  @override
  Future<void> updateSettings(OsmiumSettings next) async {
    language = next.languagePreference;
    notifyListeners();
  }

  /// Quick-launch outcome; null keeps the progress dialog spinning.
  _LaunchResult? launchResult;

  @override
  Future<_LaunchResult> launchQuickApp(
    QuickLaunchAppDto app, {
    required void Function(String stage) onStage,
    required ValueNotifier<bool> cancelled,
  }) => launchResult == null
      ? Completer<_LaunchResult>().future
      : Future.value(launchResult);

  @override
  Future<String?> refreshLtokenForRemoteConnect() async => null;

  @override
  Future<void> recordConnectionHistory({
    required String deviceId,
    required String deviceName,
    String savedAccessCode = '',
    bool sameAccount = false,
  }) async {}

  @override
  Future<void> initialize() async {}

  @override
  bool get initialized => true;

  late final HostSessionController _host = _DemoHost(this);

  @override
  HostSessionController get host => _host;

  @override
  DeviceIdentity get identity =>
      const DeviceIdentity(deviceId: '512408736', deviceName: 'MacBook Pro');

  @override
  OsmiumSettings get settings => OsmiumSettings(
    languagePreference: language,
    themePreference: dark ? ThemePreference.dark : ThemePreference.light,
  );

  @override
  bool get isLoggedIn => loggedIn;

  @override
  String? wallpaperPathFor(String deviceId) => deviceId == '731905264'
      ? r'C:\Windows\Web\4K\Wallpaper\Windows\img19_1920x1200.jpg'
      : null;

  @override
  bool get refreshingDevices => false;

  @override
  AccountSessionData? get account => loggedIn
      ? const AccountSessionData(
          userId: 'demo',
          email: 'demo@example.com',
          username: 'Demo',
          stoken: '',
          stokenExpiresAtUnix: 0,
          ltoken: '',
          ltokenExpiresAtUnix: 0,
        )
      : null;

  @override
  List<AccountDeviceDto> get accountDevices => loggedIn
      ? const [
          AccountDeviceDto(
            deviceId: '731905264',
            deviceName: 'Studio PC',
            osVersion: 'Windows 11',
            isOnline: true,
            allowQuickLaunch: true,
            allowRemotePower: true,
          ),
          AccountDeviceDto(
            deviceId: '208617495',
            deviceName: 'Office Laptop',
            osVersion: 'Windows 11',
            allowRemotePower: true,
            wolMacs: ['00:11:22:33:44:55'],
          ),
          AccountDeviceDto(
            deviceId: '864213579',
            deviceName: 'Living Room',
            osVersion: 'Windows 11',
            lastIp: '192.168.1.24',
            isOnline: true,
            isBeingControlled: true,
            controllerUserName: 'Alex',
            controllerDeviceId: '377105928',
            controllerUserId: 'other',
          ),
        ]
      : const [];

  @override
  AccountDeviceDto? findAccountDevice(String deviceId) =>
      accountDevices.where((d) => d.deviceId == deviceId).firstOrNull;

  @override
  List<QuickLaunchAppDto> get quickLaunchApps => loggedIn
      ? const [
          QuickLaunchAppDto(
            id: '1',
            deviceId: '731905264',
            deviceName: 'Studio PC',
            name: 'Steam',
            exePath: r'C:\Program Files (x86)\Steam\steam.exe',
            deviceOnline: true,
            allowRemote: true,
            allowQuickLaunch: true,
          ),
          QuickLaunchAppDto(
            id: '2',
            deviceId: '731905264',
            deviceName: 'Studio PC',
            name: 'Visual Studio Code',
            exePath: r'C:\Program Files\Microsoft VS Code\Code.exe',
            deviceOnline: true,
            allowRemote: true,
            allowQuickLaunch: true,
          ),
        ]
      : const [];

  @override
  List<ConnectionHistoryEntry> get history => [
    ConnectionHistoryEntry(
      deviceId: '731905264',
      deviceName: 'Studio PC',
      lastConnectedAtMs: _now,
      sameAccount: true,
    ),
    ConnectionHistoryEntry(
      deviceId: '864213579',
      deviceName: 'Living Room',
      lastConnectedAtMs: _now - 86400000,
    ),
  ];
}

Future<void> _loadFonts() async {
  final cjk = await rootBundle.load('assets/fonts/zh-cn-l.ttf');
  for (final family in [
    '.AppleSystemUIFont',
    'Roboto',
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
    'monospace',
    'Ahem',
  ]) {
    final loader = FontLoader(family);
    if (Platform.isMacOS) {
      for (final face in ['Arial', 'Arial Bold']) {
        final file = File('/System/Library/Fonts/Supplemental/$face.ttf');
        if (file.existsSync()) {
          loader.addFont(
            Future.value(ByteData.sublistView(file.readAsBytesSync())),
          );
        }
      }
    }
    loader.addFont(Future.value(cjk));
    await loader.load();
  }
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(entry['family'] as String);
    for (final font in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const out = 'build/screenshots';
  setUpAll(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await _loadFonts();
    Directory(out).createSync(recursive: true);
  });

  final pages = <(String, List<String> Function()?, bool)>[
    ('1_local', null, true),
    ('2_peer', () => ['Studio PC'], true),
    ('2b_peer_offline', () => ['Office Laptop'], true),
    ('2c_peer_controlled', () => ['Living Room'], true),
    ('3_connect', () => [appStrings.connectDevice], true),
    ('4_quick_launch', () => [appStrings.quickLaunch], true),
    ('5_gamepad', () => [appStrings.gamepadMapper], true),
    ('6_account', () => ['Demo'], true),
    ('6b_account_devices', () => ['Demo', appStrings.loggedInDevices], true),
    ('6c_account_signed_out', () => [appStrings.account], false),
    (
      '6d_account_register',
      () => [appStrings.account, appStrings.createAccount],
      false,
    ),
    ('7_settings', () => [appStrings.settings], true),
    (
      '7b_settings_security',
      () => [appStrings.settings, appStrings.captureSecurity],
      true,
    ),
    (
      '7c_settings_power',
      () => [appStrings.settings, appStrings.remotePower],
      true,
    ),
    ('7d_settings_video', () => [appStrings.settings, appStrings.video], true),
    (
      '7e_settings_input',
      () => [appStrings.settings, appStrings.audioInput],
      true,
    ),
    (
      '7f_settings_network',
      () => [appStrings.settings, appStrings.network],
      true,
    ),
    (
      '7g_settings_devices',
      () => [appStrings.settings, appStrings.devices],
      true,
    ),
    ('7h_settings_about', () => [appStrings.settings, appStrings.about], true),
    ('8_connect_dark', () => [appStrings.connectDevice], true),
    ('8_quick_launch_dark', () => [appStrings.quickLaunch], true),
    ('8_gamepad_dark', () => [appStrings.gamepadMapper], true),
    ('8_account_dark', () => ['Demo'], true),
    ('8_settings_dark', () => [appStrings.settings], true),
    (
      '9_quick_launch_confirm',
      () => [
        appStrings.quickLaunch,
        appStrings.addApp,
        'Studio PC',
        'steam.exe',
      ],
      true,
    ),
    ('9_quick_launch_progress', () => [appStrings.quickLaunch, 'Steam'], true),
    ('9_quick_launch_error', () => [appStrings.quickLaunch, 'Steam'], true),
    ('11_messages', () => [appStrings.messageCenter], true),
    ('11_messages_empty', () => [appStrings.messageCenter], true),
    ('11_messages_error', () => [appStrings.messageCenter], true),
    ('16_files', null, true),
    ('16_files_dark', null, true),
    if (Platform.isMacOS) ...[
      ('12_mapping', () => [appStrings.portMapping], true),
      ('13_lan', () => [appStrings.addAndManage], true),
    ],
    ('14_small_gamepad', () => [appStrings.gamepadMapper], true),
    ('14_small_account', () => ['Demo'], true),
    ('14_small_account_out', () => [appStrings.account], false),
    ('14_small_connect', () => [appStrings.connectDevice], false),
    ('14_small_settings', () => [appStrings.settings], true),
    ('14_small_quick_launch', () => [appStrings.quickLaunch], true),
    ('14_small_peer', () => ['Studio PC'], true),
    ('15_wide_dark', null, true),
    ('10_session', null, true),
    ('10_session_menu', null, true),
    ('10_session_quality_menu', null, true),
  ];
  for (final (name, tab, loggedIn) in [
    ...pages,
    for (final (id, route, logged) in pages) ('en_$id', route, logged),
  ]) {
    testWidgets(name, (tester) async {
      tester.view.physicalSize = name.contains('_small_')
          ? const Size(1520, 1040)
          : name.contains('_wide_')
          ? const Size(2688, 1720)
          : const Size(1920, 1240);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('appkit_ui_element_colors'),
        (call) async => {'hueComponent': 0.6085324903200698},
      );
      final english = name.startsWith('en_');
      windowLanguage.value = english
          ? AppLanguage.parse('en')
          : AppLanguage.parse('zh');
      final service = AccountService(SecureStorageService());
      final signaling = _DemoSignaling();
      final app = _DemoApp(
        accountService: service,
        signaling: signaling,
        loggedIn: loggedIn,
        language: windowLanguage.value,
        dark: name.endsWith('dark'),
      );
      if (name.endsWith('9_quick_launch_error')) {
        app.launchResult = (
          ok: false,
          message: english ? 'The computer is offline.' : '目标计算机当前离线，无法启动程序',
          deviceName: 'Studio PC',
          cancelled: false,
        );
      }
      addTearDown(service.dispose);
      addTearDown(signaling.dispose);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: app.dark ? const Color(0xFF252525) : const Color(0xFFF1F1F3),
            child: ProviderScope(
              overrides: [
                messageRequestProvider.overrideWithValue((
                  uri,
                  token,
                  deleteId,
                ) async {
                  if (name.endsWith('11_messages_error')) {
                    throw const FormatException();
                  }
                  final empty = name.endsWith('11_messages_empty');
                  return {
                    'ok': true,
                    'data': {
                      'latestId': empty ? 0 : 1,
                      'items': [
                        if (!empty)
                          {
                            'id': 1,
                            'title': 'Osmium',
                            'preview': english
                                ? 'Welcome to Osmium remote assistance.'
                                : '欢迎使用 Osmium 远程协助。',
                            'publishedAt': _now,
                          },
                      ],
                    },
                  };
                }),
                appControllerProvider.overrideWith((_) => app),
                platformBridgeProvider.overrideWithValue(_bridge),
              ],
              child: const OsmiumMacApp(disableWallpaperTinting: true),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      final steps = tab?.call() ?? const <String>[];
      for (final (i, step) in steps.indexed) {
        final targets = name.endsWith('_confirm') && i == 2
            ? find.widgetWithText(SettingsRow, step)
            : find.text(step);
        if (i == 0 && targets.evaluate().isEmpty) {
          await tester.drag(
            find.byKey(const ValueKey('navigation')),
            const Offset(0, -280),
          );
          await tester.pumpAndSettle();
        }
        expect(
          targets,
          findsWidgets,
          reason: 'tap $step (browse requests: ${signaling.browseRequests})',
        );
        final target = i == 0 ? targets.first : targets.last;
        if (target.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(target);
        }
        await tester.pump();
        await tester.tap(target);
        await tester.pump();
        if (name.endsWith('_confirm')) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }
        await tester.pump(const Duration(milliseconds: 800));
      }
      if (name.contains('16_files')) {
        FilePane pane(bool local) {
          final path = local ? '/Users/demo/Documents' : 'D:/Osmium';
          final controller = TextEditingController(text: path);
          addTearDown(controller.dispose);
          return FilePane(
            title: local ? appStrings.local : 'Studio PC',
            path: path,
            controller: controller,
            onEdit: (_) {},
            entries: [
              (
                name: local ? 'Projects' : 'Downloads',
                directory: true,
                size: 0,
              ),
              (
                name: local ? 'notes.txt' : 'report.pdf',
                directory: false,
                size: 38210,
              ),
            ],
            limited: false,
            volumes: const [],
            selected: null,
            onSelect: (_) {},
            onOpen: (_) {},
            onPath: (_) {},
            onUp: () {},
            transferLabel: local ? appStrings.upload : appStrings.download,
            transfer: null,
          );
        }

        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: ProviderScope(
              child: OsmiumMacApp(
                sessionTheme: app.settings.themePreference,
                sessionPage: FileTransferLayout(
                  local: pane(true),
                  remote: pane(false),
                  status: appStrings.fileChannelConnected,
                ),
              ),
            ),
          ),
        );
      }
      if (name.contains('10_session')) {
        final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
        unawaited(
          nav.push<void>(
            PageRouteBuilder<void>(
              pageBuilder: (_, _, _) => RemoteSessionPage(
                request: const SessionConnectRequest(
                  targetDeviceId: '731905264',
                  targetDeviceName: 'Studio PC',
                  sameAccount: true,
                ),
                controller: _DemoSession(app),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text(appStrings.screenLocked), findsOneWidget);
        expect(find.text('2. LG HDR 4K'), findsOneWidget);
        if (name.endsWith('menu')) {
          await tester.tap(find.text(appStrings.controlCenter));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.text(appStrings.quality), findsOneWidget);
          expect(find.text(appStrings.disconnectLabel), findsOneWidget);
          if (name.endsWith('quality_menu')) {
            await tester.tap(find.text(appStrings.quality));
            await tester.pumpAndSettle();
            expect(find.text(appStrings.resolution), findsOneWidget);
            expect(find.text(appStrings.frameRateLimit), findsOneWidget);
          }
        }
      }
      if (name.endsWith('12_mapping')) {
        expect(
          tester
              .widget<OsmiumButton>(
                find.widgetWithText(OsmiumButton, appStrings.addRule),
              )
              .onPressed,
          isNull,
        );
        expect(
          find.text(appStrings.connectADeviceToAddAMapping),
          findsOneWidget,
        );
      }
      if (name == '7_settings') {
        await tester.tap(find.text('简体中文'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('English').last);
        await tester.pumpAndSettle();
        expect(app.language, AppLanguage.parse('en'));
        expect(find.text('Language'), findsOneWidget);
        expect(find.text('Quick Launch'), findsOneWidget);
        await tester.tap(find.text('English'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('简体中文').last);
        await tester.pumpAndSettle();
        expect(app.language, AppLanguage.parse('zh'));
        expect(find.text('界面语言'), findsOneWidget);
      }
      if (name.endsWith('_confirm')) {
        expect(
          find.widgetWithText(OsmiumButton, appStrings.confirm),
          findsOneWidget,
        );
        expect(find.text('3 / 3'), findsOneWidget);
      }
      if (name.endsWith('_progress')) {
        expect(find.text(appStrings.cancelLabel), findsOneWidget);
      }
      if (name.endsWith('11_messages_empty')) {
        expect(find.text(english ? 'No messages' : '暂无消息'), findsOneWidget);
      }
      if (name.endsWith('11_messages_error')) {
        expect(
          find.text(
            english ? 'Could not load messages. Try again.' : '消息加载失败，请重试。',
          ),
          findsOneWidget,
        );
      }
      if (name.endsWith('9_quick_launch_error')) {
        expect(find.text(appStrings.connectionFailed), findsOneWidget);
      }
      await tester.pump(const Duration(milliseconds: 800));
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }
}
