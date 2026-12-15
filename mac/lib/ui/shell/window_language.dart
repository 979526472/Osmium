import 'package:flutter/foundation.dart';

import '../../core/strings.dart';

/// Session and file windows receive preference changes from the main engine.
final windowLanguage = ValueNotifier(AppLanguage.system);
void updateWindowLanguage(Object? name) {
  windowLanguage.value = AppLanguage.parse(name);
}
