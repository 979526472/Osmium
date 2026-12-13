import 'dart:async';
import 'dart:io';

import '../engine/platform_bridge.dart';

class ReceivedFileFolders {
  static final _pending = <String, _Folder>{};
  static const _mergeDelay = Duration(milliseconds: 500);

  static void reveal(String item) => begin(item)(true);

  static void Function(bool) begin(String item) {
    final directory = File(item).absolute.parent.path;
    final folder = _pending.putIfAbsent(directory, _Folder.new);
    folder.timer?.cancel();
    folder.active++;
    var finished = false;
    return (saved) {
      if (finished) return;
      finished = true;
      if (saved) folder.savedItem = item;
      if (--folder.active != 0) return;
      final path = folder.savedItem;
      if (path == null) {
        _pending.remove(directory);
        return;
      }
      folder.timer = Timer(_mergeDelay, () {
        _pending.remove(directory);
        unawaited(PlatformBridge().revealInFinder(path));
      });
    };
  }
}

class _Folder {
  int active = 0;
  String? savedItem;
  Timer? timer;
}
