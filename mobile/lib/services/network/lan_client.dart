import 'dart:async';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_network/lan_network.dart';

export 'package:osmium_network/lan_client.dart';

String lanErrorText(Object error) {
  final text = OsmiumI18n.current;
  return switch (error) {
    LanError.address => text.lanInvalidAddress,
    LanError.identity => text.lanIdentityMismatch,
    LanError.pairingClosed => text.lanPairClosed,
    LanError.declined => text.lanDenied,
    LanError.revoked => text.lanRevoked,
    LanError.busy => text.lanBusy,
    LanError.pairingRateLimited => text.lanPairingRateLimited,
    LanError.invalidPairingCode => text.lanInvalidPairingCode,
    LanError.full => text.lanFull,
    LanError.storage => text.lanStorage,
    LanError.media => text.lanMedia,
    TimeoutException() => text.lanTimeout,
    _ => text.lanUnavailable,
  };
}
