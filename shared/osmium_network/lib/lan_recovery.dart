import 'dart:ffi';
import 'dart:io';

import 'lan_channel.dart';
import 'lan_native.dart';
import 'lan_network.dart';

class LanRecovery {
  static const silenceMs = 5000;
  static const _retryWindow = Duration(seconds: 75);
  final _clock = Stopwatch();
  int _attempt = 0;
  int _generation = 0;

  bool get active => _clock.isRunning;
  int get generation => _generation;

  static bool silent(Pointer<Void>? session) =>
      session != null && (LanNative.lanSilenceMs?.call(session) ?? 0) >= silenceMs;

  static Future<bool> waitForInterruption(LanChannel channel) async {
    try {
      await channel.waitForClose();
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      return true;
    } catch (_) {
      if (channel.closed) return false;
    }
    return !channel.closed && !LanNetwork.interfaces().any(
      (net) => net.local == channel.localIp && net.reaches(channel.remoteIp),
    );
  }

  void reset() {
    _generation++;
    _attempt = 0;
    _clock
      ..stop()
      ..reset();
  }

  Duration? nextDelay({int cooldownMs = 0}) {
    if (!active) _clock.start();
    final delay = switch (_attempt) {
      0 => 500,
      1 => 1200,
      2 => 2500,
      _ => 5000,
    };
    final wait = Duration(milliseconds: cooldownMs > delay ? cooldownMs : delay);
    if (_clock.elapsed + wait >= _retryWindow) return null;
    _attempt++;
    return wait;
  }
}
