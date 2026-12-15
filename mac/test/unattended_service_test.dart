import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/models/account_models.dart';
import 'package:osmium_mac/core/models/device_identity.dart';
import 'package:osmium_mac/core/models/osmium_settings.dart';
import 'package:osmium_mac/services/storage/unattended_host_snapshot.dart';

void main() {
  group('UnattendedLaunchMode', () {
    test('detects normal, background, and loginWindow arguments', () {
      expect(UnattendedLaunchMode.fromArgs(const []), UnattendedLaunchMode.normal);
      expect(
        UnattendedLaunchMode.fromArgs(const ['--foo']),
        UnattendedLaunchMode.normal,
      );
      expect(
        UnattendedLaunchMode.fromArgs(const [MacSystemServiceSpec.backgroundArg]),
        UnattendedLaunchMode.background,
      );
      expect(
        UnattendedLaunchMode.fromArgs(const [MacSystemServiceSpec.loginWindowArg]),
        UnattendedLaunchMode.loginWindow,
      );
      expect(
        UnattendedLaunchMode.fromArgs(const [
          MacSystemServiceSpec.backgroundArg,
          MacSystemServiceSpec.loginWindowArg,
        ]),
        UnattendedLaunchMode.loginWindow,
      );
      expect(UnattendedLaunchMode.normal.isHeadless, isFalse);
      expect(UnattendedLaunchMode.background.isHeadless, isTrue);
      expect(UnattendedLaunchMode.background.isLoginWindow, isFalse);
      expect(UnattendedLaunchMode.loginWindow.isHeadless, isTrue);
      expect(UnattendedLaunchMode.loginWindow.isLoginWindow, isTrue);
    });
  });

  group('MacSystemServiceSpec', () {
    test('validates permanent /Applications bundle paths only', () {
      expect(
        MacSystemServiceSpec.isPermanentAppBundlePath('/Applications/Osmium.app'),
        isTrue,
      );
      expect(
        MacSystemServiceSpec.isPermanentAppBundlePath(
          '/Applications/Utilities/Osmium.app',
        ),
        isTrue,
      );
      expect(
        MacSystemServiceSpec.isPermanentAppBundlePath('/Volumes/Osmium/Osmium.app'),
        isFalse,
      );
      expect(
        MacSystemServiceSpec.isPermanentAppBundlePath(
          '/private/var/folders/xx/AppTranslocation/ABC/d/Osmium.app',
        ),
        isFalse,
      );
      expect(
        MacSystemServiceSpec.isPermanentAppBundlePath('/Users/alice/Downloads/Osmium.app'),
        isFalse,
      );
      expect(
        MacSystemServiceSpec.isPermanentAppBundlePath('/Applications/Osmium'),
        isFalse,
      );
      expect(MacSystemServiceSpec.isPermanentAppBundlePath(''), isFalse);
    });

    test('builds valid LoginWindow and Aqua LaunchAgent plists with XML escaping', () {
      const exe = "/Applications/Osmium & Co's <Test>.app/Contents/MacOS/Osmium";
      final loginPlist = MacSystemServiceSpec.buildLoginWindowPlist(
        executablePath: exe,
      );
      expect(loginPlist, contains('<string>${MacSystemServiceSpec.loginWindowLabel}</string>'));
      expect(loginPlist, contains('<string>LoginWindow</string>'));
      expect(loginPlist, contains('<string>${MacSystemServiceSpec.loginWindowArg}</string>'));
      expect(loginPlist, contains('<key>KeepAlive</key>\n\t<true/>'));
      expect(
        loginPlist,
        contains(
          '/Applications/Osmium &amp; Co&apos;s &lt;Test&gt;.app/Contents/MacOS/Osmium',
        ),
      );

      final aquaPlist = MacSystemServiceSpec.buildAquaAgentPlist(
        executablePath: MacSystemServiceSpec.defaultExecutablePath,
      );
      expect(aquaPlist, contains('<string>${MacSystemServiceSpec.aquaAgentLabel}</string>'));
      expect(aquaPlist, contains('<string>Aqua</string>'));
      expect(aquaPlist, contains('<string>${MacSystemServiceSpec.backgroundArg}</string>'));
      expect(aquaPlist, contains('<key>SuccessfulExit</key>\n\t\t<false/>'));
    });

    test('packaging LaunchAgent plists and pkg scripts stay in sync with spec', () {
      String readLf(String relativePath) {
        final file = File(relativePath);
        expect(file.existsSync(), isTrue, reason: 'Missing $relativePath');
        return file.readAsStringSync().replaceAll('\r\n', '\n');
      }

      expect(
        readLf('macos/packaging/${MacSystemServiceSpec.loginWindowLabel}.plist'),
        MacSystemServiceSpec.buildLoginWindowPlist(),
      );
      expect(
        readLf('macos/packaging/${MacSystemServiceSpec.aquaAgentLabel}.plist'),
        MacSystemServiceSpec.buildAquaAgentPlist(),
      );

      final preinstall = readLf('macos/packaging/scripts/preinstall');
      expect(preinstall, contains(MacSystemServiceSpec.loginWindowLabel));
      expect(preinstall, contains(MacSystemServiceSpec.aquaAgentLabel));

      final postinstall = readLf('macos/packaging/scripts/postinstall');
      expect(postinstall, contains(MacSystemServiceSpec.loginWindowLabel));
      expect(postinstall, contains(MacSystemServiceSpec.aquaAgentLabel));
      expect(postinstall, contains(MacSystemServiceSpec.sharedSupportDir));
      expect(postinstall, contains('unattended-host.json'));

      final buildPkg = readLf('macos/packaging/build_pkg.sh');
      expect(buildPkg, contains('BundleIsRelocatable false'));
      expect(buildPkg, contains('pkgbuild'));
      expect(buildPkg, contains(MacSystemServiceSpec.loginWindowLabel));
      expect(buildPkg, contains(MacSystemServiceSpec.aquaAgentLabel));
    });
  });

  group('UnattendedHostSnapshot', () {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final validSession = AccountSessionData(
      userId: 'usr_123456',
      username: 'alice',
      email: 'alice@example.com',
      stoken: 'stoken-secret-value',
      stokenExpiresAtUnix: nowSec + 7 * 86400,
      ltoken: 'ltoken-secret-value',
      ltokenExpiresAtUnix: nowSec + 3600,
    );

    const validIdentity = DeviceIdentity(
      deviceId: '123 456 789',
      deviceName: 'Mac Studio',
      deviceSecret: '0123456789abcdef0123456789abcdef',
    );

    test('round-trips JSON and validates schema, id, and secret', () {
      final snapshot = UnattendedHostSnapshot(
        identity: validIdentity,
        settings: const OsmiumSettings(
          allowRemoteControl: true,
          useFixedAccessCode: true,
          hostAllowRemotePower: true,
        ),
        fixedAccessCode: 'AbC12345',
        temporaryCode: 'XYZ789',
        accountSession: validSession,
        updatedAtMs: 1700000000000,
      );

      final decoded = UnattendedHostSnapshot.tryFromJson(snapshot.toJson());
      expect(decoded, isNotNull);
      expect(decoded!.identity.deviceId, '123456789');
      expect(decoded.identity.deviceName, 'Mac Studio');
      expect(decoded.identity.deviceSecret, validIdentity.deviceSecret);
      expect(decoded.settings.allowRemoteControl, isTrue);
      expect(decoded.settings.useFixedAccessCode, isTrue);
      expect(decoded.fixedAccessCode, 'AbC12345');
      expect(decoded.temporaryCode, 'XYZ789');
      expect(decoded.accountSession?.userId, 'usr_123456');
      expect(decoded.accountSession?.stoken, 'stoken-secret-value');
      expect(decoded.hasUnattendedCredential, isTrue);

      final badVersion = Map<String, dynamic>.from(snapshot.toJson())
        ..['schema_version'] = 999;
      expect(UnattendedHostSnapshot.tryFromJson(badVersion), isNull);

      final badSecret = Map<String, dynamic>.from(snapshot.toJson())
        ..['device_secret'] = 'short';
      expect(UnattendedHostSnapshot.tryFromJson(badSecret), isNull);
    });

    test('sanitizedForLoginWindow strips interactive and user-session host options', () {
      final snapshot = UnattendedHostSnapshot(
        identity: validIdentity,
        settings: const OsmiumSettings(
          allowRemoteControl: true,
          useFixedAccessCode: true,
          hostAllowInputControl: true,
          hostViewOnlyApproved: false,
          requireApprovalDialog: true,
          hostLockWindowDuringRemote: true,
          hostNotifyOnConnect: true,
          hostFlashDockOnConnect: true,
          hostLockScreenAfterSession: true,
          hostAllowQuickLaunch: true,
          hostAllowClipboard: true,
          hostAllowFileTransfer: true,
          standaloneFileTransferEnabled: true,
          standaloneFileTransferExplicit: true,
          standaloneFileTransferRoot: '/Users/alice',
          standaloneFileTransferExtraRoots: ['/Users/alice/Desktop'],
          hostAllowRemotePower: true,
        ),
        updatedAtMs: 1700000000000,
      );

      final sanitized = snapshot.sanitizedForLoginWindow();
      expect(sanitized.allowRemoteControl, isTrue);
      expect(sanitized.useFixedAccessCode, isTrue);
      expect(sanitized.hostAllowInputControl, isTrue);
      expect(sanitized.hostAllowRemotePower, isTrue);
      expect(sanitized.hostViewOnlyApproved, isTrue);
      expect(sanitized.requireApprovalDialog, isFalse);
      expect(sanitized.hostLockWindowDuringRemote, isFalse);
      expect(sanitized.hostNotifyOnConnect, isFalse);
      expect(sanitized.hostFlashDockOnConnect, isFalse);
      expect(sanitized.hostLockScreenAfterSession, isFalse);
      expect(sanitized.hostAllowQuickLaunch, isFalse);
      expect(sanitized.hostAllowClipboard, isFalse);
      expect(sanitized.hostAllowFileTransfer, isFalse);
      expect(sanitized.standaloneFileTransferEnabled, isFalse);
      expect(sanitized.standaloneFileTransferExplicit, isFalse);
      expect(sanitized.standaloneFileTransferRoot, isEmpty);
      expect(sanitized.standaloneFileTransferExtraRoots, isEmpty);
    });

    test('hasUnattendedCredential checks fixed code or valid account session', () {
      final neither = UnattendedHostSnapshot(
        identity: validIdentity,
        settings: const OsmiumSettings(allowRemoteControl: true),
        updatedAtMs: 1,
      );
      expect(neither.hasUnattendedCredential, isFalse);

      final fixedOnly = UnattendedHostSnapshot(
        identity: validIdentity,
        settings: const OsmiumSettings(
          allowRemoteControl: true,
          useFixedAccessCode: true,
        ),
        fixedAccessCode: 'Secret123',
        updatedAtMs: 1,
      );
      expect(fixedOnly.hasUnattendedCredential, isTrue);

      final accountOnly = UnattendedHostSnapshot(
        identity: validIdentity,
        settings: const OsmiumSettings(allowRemoteControl: true),
        accountSession: validSession,
        updatedAtMs: 1,
      );
      expect(accountOnly.hasUnattendedCredential, isTrue);
    });
  });

  group('UnattendedHostSnapshotStore & EphemeralSecureStorageService', () {
    test('saves, loads, and deletes snapshots atomically', () async {
      final tempDir = await Directory.systemTemp.createTemp('osmium_unattended_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final nestedPath =
          '${tempDir.path}${Platform.pathSeparator}sub${Platform.pathSeparator}unattended-host.json';
      final store = UnattendedHostSnapshotStore(filePath: nestedPath);

      const snapshot = UnattendedHostSnapshot(
        identity: DeviceIdentity(
          deviceId: '987654321',
          deviceName: 'Office Mac',
          deviceSecret: 'abcdef0123456789abcdef0123456789',
        ),
        settings: OsmiumSettings(allowRemoteControl: true, useFixedAccessCode: true),
        fixedAccessCode: 'Pass9876',
        temporaryCode: 'ABCDEF',
        updatedAtMs: 1700000001000,
      );

      // Passive sync does not create missing system service directories.
      expect(await store.save(snapshot, createDirectory: false), isFalse);
      expect(await store.exists(), isFalse);

      // Explicit install/sync creates directory and persists file.
      expect(await store.save(snapshot, createDirectory: true), isTrue);
      expect(await store.exists(), isTrue);

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.identity.deviceId, '987654321');
      expect(loaded.fixedAccessCode, 'Pass9876');
      expect(loaded.temporaryCode, 'ABCDEF');

      expect(await store.delete(), isTrue);
      expect(await store.exists(), isFalse);
      expect(await store.load(), isNull);
    });

    test('EphemeralSecureStorageService stores credentials in memory only', () async {
      final storage = EphemeralSecureStorageService(
        fixedAccessCode: 'Fixed01',
        temporaryCode: 'TEMP01',
      );
      expect(await storage.loadAccountSession(), isNull);
      expect(await storage.loadFixedAccessCode(), 'Fixed01');
      expect(await storage.loadTemporaryCode(), 'TEMP01');

      await storage.saveTemporaryCode('TEMP02');
      await storage.saveFixedAccessCode('Fixed02');
      expect(await storage.loadTemporaryCode(), 'TEMP02');
      expect(await storage.loadFixedAccessCode(), 'Fixed02');
    });
  });

  group('MacSystemServiceStatus & ActionResult', () {
    test('parses native status and action result maps', () {
      expect(MacSystemServiceStatus.fromMap(null).supported, isFalse);

      final status = MacSystemServiceStatus.fromMap({
        'supported': true,
        'installed': true,
        'loginWindowInstalled': true,
        'aquaAgentInstalled': true,
        'snapshotPresent': true,
        'bundlePath': '/Applications/Osmium.app',
        'executablePath': '/Applications/Osmium.app/Contents/MacOS/Osmium',
        'bundleInApplications': true,
        'installedExecutablePath': '/Applications/Osmium.app/Contents/MacOS/Osmium',
        'needsRepair': false,
        'isLoginWindowAgent': false,
        'isBackgroundAgent': true,
      });
      expect(status.supported, isTrue);
      expect(status.installed, isTrue);
      expect(status.anyPlistInstalled, isTrue);
      expect(status.bundleInApplications, isTrue);
      expect(status.needsRepair, isFalse);
      expect(status.isBackgroundAgent, isTrue);

      final cancelled = MacSystemServiceActionResult.fromMap({
        'ok': false,
        'code': 'cancelled',
        'message': 'User canceled.',
      });
      expect(cancelled.ok, isFalse);
      expect(cancelled.cancelled, isTrue);
      expect(cancelled.notInApplications, isFalse);

      final notInApps = MacSystemServiceActionResult.fromMap({
        'ok': false,
        'code': 'not_in_applications',
        'status': {'supported': true, 'bundleInApplications': false},
      });
      expect(notInApps.notInApplications, isTrue);
      expect(notInApps.status?.supported, isTrue);
      expect(notInApps.status?.bundleInApplications, isFalse);
    });
  });
}
