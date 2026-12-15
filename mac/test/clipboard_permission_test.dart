import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/services/session/aux_channel.dart';

void main() {
  test('clipboard permission follows the host independently of files', () async {
    late final AuxTransferChannel client, host;
    Uint8List? config;
    var dropAck = false;
    client = AuxTransferChannel(
      clipboardSource: Future.value(Uint8List(16)..[0] = 1),
      sendRaw: (packet) {
        config = Uint8List.fromList(packet);
        scheduleMicrotask(() => host.handleIncomingPacket(packet));
        return true;
      },
    );
    host = AuxTransferChannel(
      isHost: true,
      clipboardSource: Future.value(Uint8List(16)..[0] = 2),
      sendRaw: (packet) {
        if (!dropAck) scheduleMicrotask(() => client.handleIncomingPacket(packet));
        return true;
      },
    );
    addTearDown(client.dispose);
    addTearDown(host.dispose);

    host.sendFeatureConfig(sharedClipboard: false, fileTransfer: true);
    client.sendFeatureConfig(sharedClipboard: true, fileTransfer: false);
    await Future<void>.delayed(Duration.zero);
    expect(client.hostClipboardDenied, isTrue);
    expect(client.canSendClipboard, isFalse);
    expect(host.canSendClipboard, isFalse);

    // A repeat of the same config must recover a lost permission update.
    dropAck = true;
    host.sendFeatureConfig(sharedClipboard: true, fileTransfer: false);
    expect(client.canSendClipboard, isFalse);
    dropAck = false;
    host.handleIncomingPacket(config!);
    await Future<void>.delayed(Duration.zero);
    expect(client.hostClipboardAllowed, isTrue);
    expect(client.canSendClipboard, isTrue);
    expect(host.canSendClipboard, isTrue);
    expect(client.canSendClipboardFiles, isFalse);

    host.sendFeatureConfig(sharedClipboard: false, fileTransfer: false);
    await Future<void>.delayed(Duration.zero);
    expect(client.hostClipboardDenied, isTrue);
    expect(client.canSendClipboard, isFalse);
    expect(host.canSendClipboard, isFalse);
  });
}
