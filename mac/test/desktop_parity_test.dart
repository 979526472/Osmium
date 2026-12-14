import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:osmium_mac/core/strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
    final saved = OsmiumSettings(languagePreference: AppLanguage.en).toJson();
    expect(OsmiumSettings.fromJson(saved).languagePreference, AppLanguage.en);
    for (final entry in englishStrings.entries) {
      final pattern = RegExp(r'\{\d+\}');
      expect(
        pattern.allMatches(entry.key).map((m) => m[0]),
        unorderedEquals(pattern.allMatches(entry.value).map((m) => m[0])),
        reason: entry.key,
      );
    }
    useEnglish = true;
    expect(tr('设置'), 'Settings');
    expect(tr('删除「{0}」？', ['设置{0}']), 'Delete “设置{0}”?');
    useEnglish = false;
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
    final previousEnglish = useEnglish;
    addTearDown(() {
      windowLanguage.value = previousLanguage;
      useEnglish = previousEnglish;
    });
    windowLanguage.value = AppLanguage.en;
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
    for (final expected in [
      'No LAN devices found',
      'Search failed',
      'Studio PC',
    ]) {
      await tester.tap(find.widgetWithText(OsmiumButton, tr('搜索设备')));
      await tester.pumpAndSettle();
      expect(find.textContaining(expected), findsOneWidget);
    }
    await tester.tap(find.text(tr('开始协助')));
    expect(selected, ShellDestination.connect);
  });
}
