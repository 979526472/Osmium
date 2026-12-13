import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/services/storage/app_background_store.dart';
import 'package:osmium_mobile/state/app_controller.dart';

final appBackgroundProvider = ChangeNotifierProvider<AppBackground>((ref) {
  final background = AppBackground();
  unawaited(background._restore());
  return background;
});

final effectiveAccentProvider = Provider<int>((ref) {
  final settings = ref.watch(
    appControllerProvider.select(
      (app) => (app.settings.themeColorArgb, app.settings.useBackgroundAccent),
    ),
  );
  if (!settings.$2) return settings.$1;
  final color = ref.watch(
    appBackgroundProvider.select((state) => state.picture?.palette.accentArgb),
  );
  return color ?? settings.$1;
});

class AppBackground extends ChangeNotifier {
  final _store = AppBackgroundStore();
  BackgroundPicture? _picture;
  bool _disposed = false;
  bool _busy = false;
  bool _unreadable = false;

  BackgroundPicture? get picture => _picture;
  bool get busy => _busy;
  bool get hasCopy => _picture != null || _unreadable;
  bool get unreadable => _unreadable;

  Future<void> _restore() async {
    _busy = true;
    try {
      _replace(await _store.restore());
    } catch (_) {
      _unreadable = true;
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> importFile(File file) => _change(() => _store.importFile(file));
  Future<void> importUrl(String url) => _change(() => _store.importUrl(url));
  Future<void> remove() => _change(() async {
    await _store.remove();
    return null;
  });

  Future<void> _change(Future<BackgroundPicture?> Function() operation) async {
    if (_disposed || _busy) return;
    _busy = true;
    notifyListeners();
    try {
      _replace(await operation());
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _replace(BackgroundPicture? next) {
    if (_disposed) {
      next?.image.dispose();
      return;
    }
    _picture?.image.dispose();
    _picture = next;
    _unreadable = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _store.dispose();
    _picture?.image.dispose();
    super.dispose();
  }
}
