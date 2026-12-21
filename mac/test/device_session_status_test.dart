import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_mac/core/models/account_models.dart';
import 'package:osmium_mac/l10n/generated/app_localizations.dart';
import 'package:osmium_mac/ui/devices/device_hero.dart';
import 'package:osmium_mac/ui/shell/mac_shell.dart';
import 'package:osmium_mac/ui/shell/shell_scope.dart';
import 'package:osmium_mac/ui/theme/osmium_mac_theme.dart';
import 'package:osmium_mac/ui/widgets/osmium_card.dart';

void main() {
  ShellScope scope(Map<String, bool> sessions) => ShellScope(
    navigate: (_) {},
    openSession: (_) async {},
    sessionOpen: sessions.isNotEmpty,
    viewOnlyByTarget: sessions,
    child: const SizedBox(),
  );

  test('same name, distinct targets, disconnect and reconnect', () {
    const peer = AccountDeviceDto(deviceId: '123 456 789', deviceName: 'Mac');
    const other = AccountDeviceDto(deviceId: '123456780', deviceName: 'Mac');
    const restricted = AccountDeviceDto(
      deviceId: '123456789',
      deviceName: 'Mac',
      isOnline: true,
      allowInput: false,
    );
    final active = scope({'123456789': false});
    expect(active.viewingOnly(peer), false);
    expect(active.viewingOnly(other), isNull);
    expect(active.viewingOnly(restricted), true);
    expect(scope({}).viewingOnly(peer), isNull);
    expect(scope({'123456789': true}).viewingOnly(peer), true);
  });

  for (final tag in ['en', 'zh']) {
    testWidgets('matching sidebar and page labels in $tag', (tester) async {
      final locale = Locale(tag);
      final labels = lookupAppLocalizations(locale);
      for (final (local, viewing, label) in [
        (false, false, labels.controlling),
        (false, true, labels.viewOnlyLabel),
        (false, null, labels.inUse),
        (true, null, labels.sharingThisPc),
      ]) {
        await tester.pumpWidget(
          MacosApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: MacosWindow(
              child: Column(
                children: [
                  SizedBox(
                    width: 205,
                    child: SidebarTile(
                      icon: CupertinoIcons.desktopcomputer,
                      label: 'Computer',
                      onTap: () {},
                      deviceOnline: true,
                      selected: true,
                      controlled: true,
                      local: local,
                      viewingOnly: viewing,
                    ),
                  ),
                  DeviceHeader(
                    name: 'Computer',
                    online: true,
                    controlled: true,
                    local: local,
                    viewingOnly: viewing,
                    menu: [
                      MacosPulldownMenuItem(
                        title: const Text('Test'),
                        onTap: () {},
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(label), findsNWidgets(2));
        final pill = tester.widget<StatusPill>(find.byType(StatusPill));
        final ctx = tester.element(find.byType(StatusPill));
        expect(
          pill.color,
          viewing == null
              ? OsmiumMacTheme.controlledStatusColor(ctx)
              : OsmiumMacTheme.controllingStatusColor(ctx),
        );
      }
    });
  }
}
