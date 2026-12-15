import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_mac/services/engine/platform_bridge.dart';
import 'package:osmium_mac/services/session/aux_channel.dart';
import 'package:osmium_mac/services/session/session_clipboard.dart';
import 'package:osmium_mac/ui/session/clipboard_session_status.dart';

void main() {
  testWidgets('ClipboardSessionStatus shows disabled/paused/enabled labels directly', (
    tester,
  ) async {
    final aux = AuxTransferChannel(sendRaw: (_) => true);
    final clipboard = SessionClipboard(
      platform: PlatformBridge(),
      channel: aux,
      canShare: () => true,
      canWatch: () => false,
    );

    Widget buildWidget({required bool syncEnabled, required bool paused}) {
      return MacosApp(
        home: MacosWindow(
          child: Center(
            child: ClipboardSessionStatus(
              clipboard: clipboard,
              paused: paused,
              syncEnabled: syncEnabled,
              chooseFileDestination: () async => null,
            ),
          ),
        ),
      );
    }

    try {
      await tester.pumpWidget(buildWidget(syncEnabled: true, paused: false));
      expect(find.text('本机已开启，对端未确认'), findsOneWidget);

      await tester.pumpWidget(buildWidget(syncEnabled: true, paused: true));
      expect(find.text('剪贴板同步已暂停'), findsOneWidget);

      await tester.pumpWidget(buildWidget(syncEnabled: false, paused: false));
      expect(find.text('剪贴板已关闭'), findsOneWidget);
    } finally {
      clipboard.dispose();
      aux.dispose();
    }
  });
}
