import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/services/session/aux_channel.dart';

void main() {
  for (final dropCancel in [false, true]) {
    test(
      'new copy wins after ${dropCancel ? "lost" : "received"} Cancel',
      () async {
        late final AuxTransferChannel host, client;
        final sent = <Uint8List>[];
        final replies = <Uint8List>[];
        final firstChunk = Completer<Uint8List>();
        final writes = <int>[];
        final statuses = <String>[];
        int id(Uint8List packet) =>
            ByteData.sublistView(packet).getUint32(1, Endian.little);
        host = AuxTransferChannel(
          isHost: true,
          clipboardSource: Future.value(
            Uint8List(16)..[0] = dropCancel ? 3 : 1,
          ),
          sendRaw: (packet) {
            sent.add(packet);
            if (packet[0] == 12 && id(packet) == 2) {
              if (!firstChunk.isCompleted) firstChunk.complete(packet);
            } else if (packet[0] != 14) {
              scheduleMicrotask(() => client.handleIncomingPacket(packet));
            }
            return true;
          },
        );
        client = AuxTransferChannel(
          clipboardSource: Future.value(Uint8List(16)..[0] = 2),
          sendRaw: (packet) {
            replies.add(packet);
            scheduleMicrotask(() => host.handleIncomingPacket(packet));
            return true;
          },
        );
        addTearDown(() {
          host.dispose();
          client.dispose();
        });
        client.clipboardContentChanged = (_, phase) => statuses.add(phase);
        client.readClipboardRevision = () async => 1;
        client.writeClipboard = (formats, stamp, revision, current) async {
          if (!current()) return false;
          writes.add(stamp.copyId);
          return true;
        };
        for (final channel in [host, client]) {
          channel.sendFeatureConfig(sharedClipboard: true, fileTransfer: false);
        }
        await Future<void>.delayed(Duration.zero);

        Future<bool> copy(int revision) => host.sendClipboardSnapshot(
          {
            'formats': {
              'text/plain;charset=utf-8': Uint8List.fromList([revision]),
            },
          },
          host.clipboardStampFor(revision)!,
          () => true,
        );
        final old = copy(1);
        final chunk = await firstChunk.future.timeout(
          const Duration(seconds: 2),
        );
        final start = sent.firstWhere((p) => p.first == 10);
        final ack = replies.firstWhere((p) => p.first == 11);
        host.withdrawClipboardContent();
        expect(await old, false);
        final cancel = sent.singleWhere((p) => p.first == 14);
        expect(cancel, [14, 2, 0, 0, 0, 5]);
        if (!dropCancel) {
          client.handleIncomingPacket(cancel);
          expect(statuses.last, "cancelled");
        }

        final next = copy(2);
        await Future<void>.delayed(Duration.zero);
        if (dropCancel) {
          expect(replies.singleWhere((p) => p.first == 14), cancel);
        }
        // A late Cancel, Start, chunk or ACK must not target the new transfer.
        client.handleIncomingPacket(cancel);
        client.handleIncomingPacket(start);
        expect(replies.last[5], 0);
        client.handleIncomingPacket(chunk);
        host.handleIncomingPacket(ack);
        expect(await next.timeout(const Duration(seconds: 2)), true);
        expect(writes, [2]);
        expect(statuses.last, 'synced');
        client.handleIncomingPacket(chunk);
        expect(await copy(3).timeout(const Duration(seconds: 2)), true);
        expect(writes, [2, 3]);
      },
    );
  }
}
