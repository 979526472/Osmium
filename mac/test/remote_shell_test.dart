import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/strings.dart';
import 'package:osmium_mac/services/session/aux_channel.dart';
import 'package:osmium_mac/services/session/port_mapping_client.dart';
import 'package:osmium_mac/ui/session/shell_assistance_sheet.dart';

const _opOpenTerminal = 10;
const _opTerminalOpened = 11;
const _opTerminalInput = 12;
const _opTerminalOutput = 13;
const _opTerminalResize = 14;
const _opTerminalClosed = 15;

Uint8List _packet(int op, int id, [List<int> payload = const []]) {
  final out = Uint8List(5 + payload.length);
  out[0] = op;
  ByteData.sublistView(out).setUint32(1, id, Endian.little);
  out.setRange(5, out.length, payload);
  return out;
}

({
  AuxTransferChannel controller,
  AuxTransferChannel host,
  PortMappingClient client,
})
_createPair() {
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
  final client = PortMappingClient(controller, () {});
  return (controller: controller, host: host, client: client);
}

void main() {
  test(
    'remote shell opens, transfers chunked input/output, clamps resize, and closes',
    () async {
      final pair = _createPair();
      addTearDown(() {
        pair.client.dispose();
        pair.controller.dispose();
        pair.host.dispose();
      });

      final receivedInputs = <Uint8List>[];
      final receivedResizes = <(int, int)>[];
      final closedIds = <int>[];
      int? openedId;

      pair.host.portPacketReceived = (packet) async {
        final id = ByteData.sublistView(packet).getUint32(1, Endian.little);
        switch (packet[0]) {
          case _opOpenTerminal:
            openedId = id;
            unawaited(pair.host.sendPortPacket(_packet(_opTerminalOpened, id, [0])));
            return true;
          case _opTerminalInput:
            receivedInputs.add(Uint8List.fromList(packet.sublist(5)));
            return true;
          case _opTerminalResize:
            final fields = ByteData.sublistView(packet);
            receivedResizes.add((
              fields.getUint16(5, Endian.little),
              fields.getUint16(7, Endian.little),
            ));
            return true;
          case _opTerminalClosed:
            closedIds.add(id);
            return true;
        }
        return false;
      };

      final started = await pair.client.startTerminal(
        timeout: const Duration(seconds: 5),
      );
      expect(started.error, RemoteShellError.none);
      final shell = started.session;
      expect(shell, isNotNull);
      expect(openedId, isNotNull);

      // Concurrent terminal request should report busy while active.
      final second = await pair.client.startTerminal(
        timeout: const Duration(seconds: 1),
      );
      expect(second.session, isNull);
      expect(second.error, RemoteShellError.busy);

      // Resize values are clamped to [2..1000] x [2..600].
      expect(await shell!.resize(1, 9999), isTrue);
      expect(await shell.resize(120, 40), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(receivedResizes, [(2, 600), (120, 40)]);

      // Large input is split into chunks of <= maxPortPacketBytes - 5.
      final chunkLimit = AuxTransferChannel.maxPortPacketBytes - 5;
      final largePayload = Uint8List.fromList(
        List<int>.generate(chunkLimit + 25, (i) => i & 0xff),
      );
      expect(await shell.write(largePayload), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(receivedInputs.length, 2);
      expect(receivedInputs[0].length, chunkLimit);
      expect(receivedInputs[1].length, 25);

      // Output read works both when queued and when awaited.
      final pendingRead = shell.readOutput();
      expect(
        await pair.host.sendPortPacket(
          _packet(_opTerminalOutput, openedId!, utf8.encode('hello')),
        ),
        isTrue,
      );
      expect(utf8.decode((await pendingRead)!), 'hello');

      expect(
        await pair.host.sendPortPacket(
          _packet(_opTerminalOutput, openedId!, utf8.encode('world')),
        ),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(utf8.decode((await shell.readOutput())!), 'world');

      // Local close notifies peer and allows a subsequent terminal session.
      shell.close();
      expect(shell.isClosed, isTrue);
      expect(await shell.readOutput(), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(closedIds, [openedId]);

      final reopened = await pair.client.startTerminal(
        timeout: const Duration(seconds: 5),
      );
      expect(reopened.error, RemoteShellError.none);
      expect(reopened.session, isNotNull);
      reopened.session!.close();
    },
  );

  test('remote shell maps host errors, timeout, remote close, and overflow', () async {
    final pair = _createPair();
    addTearDown(() {
      pair.client.dispose();
      pair.controller.dispose();
      pair.host.dispose();
    });

    int? nextStatus;
    int? lastId;
    pair.host.portPacketReceived = (packet) async {
      final id = ByteData.sublistView(packet).getUint32(1, Endian.little);
      if (packet[0] == _opOpenTerminal) {
        lastId = id;
        final status = nextStatus;
        if (status != null) {
          unawaited(
            pair.host.sendPortPacket(_packet(_opTerminalOpened, id, [status])),
          );
        }
        return true;
      }
      return true;
    };

    for (final (code, expected) in [
      (1, RemoteShellError.denied),
      (2, RemoteShellError.busy),
      (3, RemoteShellError.unavailable),
    ]) {
      nextStatus = code;
      final res = await pair.client.startTerminal(
        timeout: const Duration(seconds: 2),
      );
      expect(res.session, isNull);
      expect(res.error, expected);
    }

    // Approval timeout
    nextStatus = null;
    final timedOut = await pair.client.startTerminal(
      timeout: const Duration(milliseconds: 50),
    );
    expect(timedOut.session, isNull);
    expect(timedOut.error, RemoteShellError.approvalTimeout);

    // Remote close unblocks pending readOutput
    nextStatus = 0;
    final active = await pair.client.startTerminal(
      timeout: const Duration(seconds: 2),
    );
    expect(active.session, isNotNull);
    final pendingRead = active.session!.readOutput();
    await pair.host.sendPortPacket(_packet(_opTerminalClosed, lastId!));
    expect(await pendingRead, isNull);
    expect(active.session!.isClosed, isTrue);

    // Output queue overflow (> 16 unread chunks) closes session
    final overflow = await pair.client.startTerminal(
      timeout: const Duration(seconds: 2),
    );
    expect(overflow.session, isNotNull);
    for (var i = 0; i < 17; i++) {
      await pair.host.sendPortPacket(
        _packet(_opTerminalOutput, lastId!, [65 + i]),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(overflow.session!.isClosed, isTrue);
  });

  test('remoteShellErrorMessage returns localized strings for every error', () {
    addTearDown(() => setAppLocale(const Locale('zh')));
    for (final locale in const [Locale('en'), Locale('zh')]) {
      setAppLocale(locale);
      expect(remoteShellErrorMessage(appStrings, RemoteShellError.none), isEmpty);
      for (final error in RemoteShellError.values) {
        if (error == RemoteShellError.none) continue;
        expect(
          remoteShellErrorMessage(appStrings, error),
          isNotEmpty,
          reason: '$locale / $error',
        );
      }
    }
  });
}
