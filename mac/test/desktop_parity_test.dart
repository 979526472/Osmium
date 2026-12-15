import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:osmium_mac/core/strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:osmium_mac/app.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';
import 'package:osmium_mac/core/models/port_rule.dart';
import 'package:osmium_mac/services/network/lan_discovery.dart';
import 'package:osmium_mac/services/session/aux_channel.dart';
import 'package:osmium_mac/services/session/host_port_mapping.dart';
import 'package:osmium_mac/services/session/port_mapping_client.dart';
import 'package:osmium_mac/ui/network/lan_page.dart';
import 'package:osmium_mac/ui/shell/shell_scope.dart';
import 'package:osmium_mac/ui/shell/window_language.dart';
import 'package:osmium_mac/ui/widgets/osmium_card.dart';

void main() {
  test('language settings persist and placeholders preserve user text', () {
    expect(OsmiumSettings.fromJson({}).languagePreference, AppLanguage.system);
    final saved = OsmiumSettings(languagePreference: AppLanguage.parse('en'))
        .toJson();
    expect(
      OsmiumSettings.fromJson(saved).languagePreference,
      AppLanguage.parse('en'),
    );
    expect(AppLanguage.parse('unknown'), AppLanguage.system);
    expect(
      AppLanguage.system.resolve(const [Locale('zh', 'TW')]),
      const Locale('zh'),
    );
    expect(
      AppLanguage.system.resolve(const [Locale('xx')]),
      const Locale('en'),
    );
    for (final locale in AppLocalizations.supportedLocales) {
      final tag = locale.toLanguageTag();
      final preference = AppLanguage.parse(tag);
      expect(preference.name, tag);
      expect(preference.resolve(const []), locale);
      expect(languageName(locale), isNotEmpty);
    }
    addTearDown(() => setAppLocale(const Locale('zh')));
    setAppLocale(const Locale('en'));
    expect(appStrings.settings, 'Settings');
    expect(appStrings.deleteItemPrompt('设置{0}'), 'Delete “设置{0}”?');
    setAppLocale(const Locale('zh'));
    expect(appStrings.deleteItemPrompt('Settings{0}'), '删除「Settings{0}」？');
  });

  test('desktop catalogs have matching messages and placeholders', () {
    Map<String, dynamic> read(String tag) =>
        jsonDecode(File('lib/l10n/app_$tag.arb').readAsStringSync())
            as Map<String, dynamic>;
    final template = read('en');
    final keys = template.keys.where((key) => !key.startsWith('@'));
    final pattern = RegExp(r'\{(\w+)\}');
    for (final locale in AppLocalizations.supportedLocales) {
      final catalog = read(locale.toString());
      expect(
        catalog.keys.where((k) => !k.startsWith('@')),
        unorderedEquals(keys),
      );
      for (final key in keys) {
        expect(
          pattern.allMatches(catalog[key]).map((m) => m[1]),
          unorderedEquals(pattern.allMatches(template[key]).map((m) => m[1])),
          reason: '$locale / $key',
        );
      }
    }
  });

  test('LAN results require an Osmium reply for this search', () {
    final nonce = List.generate(16, (i) => i);
    final bytes = Uint8List(124)
      ..setAll(0, ascii.encode('OSMLAN01'))
      ..[8] = 2
      ..setAll(9, nonce)
      ..[59] = 3
      ..setAll(60, ascii.encode('Mac'));
    ByteData.sublistView(bytes).setUint16(57, 47642);
    LanPeer? parse() => LanDiscovery.parse(bytes, nonce, '192.168.1.25');
    expect(parse()?.name, 'Mac');
    expect(parse()?.port, 47642);
    bytes[8] = 1;
    expect(parse(), isNull);
    bytes[8] = 2;
    bytes[10]++;
    expect(parse(), isNull);
    bytes[10]--;
    bytes[59] = 65;
    expect(parse(), isNull);
    expect(LanDiscovery.parse(Uint8List(3), nonce, '127.0.0.1'), isNull);
  });

  test(
    'rules and sidebar preference round trip and old settings stay usable',
    () {
      const rule = PortRule('123456789', 'Demo', 9876, '127.0.0.1', 8765);
      expect(OsmiumSettings.fromJson({}).showLocalDeviceInSidebar, isTrue);
      final json = OsmiumSettings(
        showLocalDeviceInSidebar: false,
        portRules: const [rule],
      ).toJson();
      final loaded = OsmiumSettings.fromJson(json);
      expect(loaded.showLocalDeviceInSidebar, isFalse);
      expect(loaded.portRules.single.toJson(), rule.toJson());
      expect(PortRule.parse({...rule.toJson(), 'local': 0}), isNull);
      expect(PortRule.parse({...rule.toJson(), 'target': 65536}), isNull);
      expect(PortRule.parse({...rule.toJson(), 'address': 'bad host'}), isNull);
    },
  );

  test(
    'host approval gates loopback traffic and stopping releases the port',
    () async {
      final loopback = InternetAddress.loopbackIPv4;
      final echo = await ServerSocket.bind(loopback, 0);
      addTearDown(echo.close);
      echo.listen((socket) => socket.listen(socket.add, onDone: socket.close));
      final reservation = await ServerSocket.bind(loopback, 0);
      final rule = PortRule(
        '123456789',
        'Echo',
        reservation.port,
        '127.0.0.1',
        echo.port,
      );
      await reservation.close();
      late final AuxTransferChannel host;
      final controller = AuxTransferChannel(
        clipboardSource: Future.value(Uint8List(16)..[0] = 1),
        sendRaw: (bytes) {
          scheduleMicrotask(() => host.handleIncomingPacket(bytes));
          return true;
        },
      );
      host = AuxTransferChannel(
        isHost: true,
        clipboardSource: Future.value(Uint8List(16)..[0] = 2),
        sendRaw: (bytes) {
          scheduleMicrotask(() => controller.handleIncomingPacket(bytes));
          return true;
        },
      );
      var approval = Completer<bool>();
      final server = HostPortMapping(host, (address, port) {
        expect(address, rule.address);
        expect(port, rule.target);
        return approval.future;
      });
      final client = PortMappingClient(controller, () {});
      addTearDown(() {
        client.dispose();
        server.dispose();
        controller.dispose();
        host.dispose();
      });
      final pending = client.start(rule);
      expect(client.states[rule.key], '等待确认');
      await expectLater(
        Socket.connect(loopback, rule.local),
        throwsA(isA<SocketException>()),
      );
      approval.complete(false);
      await pending;
      expect(client.states[rule.key], contains('拒绝'));
      approval = Completer<bool>()..complete(true);
      await client.start(rule);
      expect(client.states[rule.key], '已启用');
      final socket = await Socket.connect(loopback, rule.local);
      addTearDown(socket.destroy);
      socket.add([1, 2, 3, 4]);
      await socket.flush();
      expect(await socket.first.timeout(const Duration(seconds: 5)), [
        1,
        2,
        3,
        4,
      ]);
      client.stop(rule.key);
      expect(client.states, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final reused = await ServerSocket.bind(loopback, rule.local);
      await reused.close();
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );

  testWidgets('LAN search shows empty, failure, retry and assist navigation', (
    tester,
  ) async {
    final previousLanguage = windowLanguage.value;
    final previousLocale = Locale(appStrings.localeName);
    addTearDown(() {
      windowLanguage.value = previousLanguage;
      setAppLocale(previousLocale);
    });
    windowLanguage.value = AppLanguage.parse('en');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('appkit_ui_element_colors'),
      (call) async => {'hueComponent': 0.6085324903200698},
    );
    var attempts = 0;
    ShellDestination? selected;
    await tester.pumpWidget(
      ProviderScope(
        child: OsmiumMacApp(
          sessionTheme: ThemePreference.light,
          sessionPage: ShellScope(
            sessionOpen: false,
            openSession: (_) async {},
            navigate: (dest) => selected = dest,
            child: LanPage(
              discover: () async {
                if (++attempts == 1) return [];
                if (attempts == 2) throw const SocketException('Denied');
                return [
                  (
                    name: 'Studio PC',
                    address: '192.168.1.25',
                    port: 47642,
                    fingerprint: 'A' * 64,
                  ),
                ];
              },
            ),
          ),
        ),
      ),
    );
    updateWindowLanguage('zh');
    await tester.pumpAndSettle();
    expect(find.text('搜索设备'), findsOneWidget);
    expect(appStrings.searchDevices, '搜索设备');
    updateWindowLanguage('en');
    await tester.pumpAndSettle();
    expect(find.text('Search devices'), findsOneWidget);
    for (final expected in [
      'No LAN devices found',
      'Search failed',
      'Studio PC',
    ]) {
      await tester.tap(
        find.widgetWithText(OsmiumButton, appStrings.searchDevices),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(expected), findsOneWidget);
    }
    await tester.tap(find.text(appStrings.connectDevice));
    expect(selected, ShellDestination.connect);
  });
}
