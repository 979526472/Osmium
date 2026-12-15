import 'package:flutter/widgets.dart';

import '../l10n/generated/app_localizations.dart';

export '../l10n/generated/app_localizations.dart' show AppLocalizations;

extension LocalizedContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

/// Persist BCP-47 tags, including the original "en" and "zh" preferences.
/// The language menu and secondary windows use the same generated catalog.
extension type const AppLanguage._(String name) {
  static const system = AppLanguage._('system');
  static final choices = {
    for (final locale in AppLocalizations.supportedLocales)
      AppLanguage._(locale.toLanguageTag()): locale,
  };

  static AppLanguage parse(Object? value) {
    if (value is! String) return system;
    final language = AppLanguage._(value);
    return choices.containsKey(language) ? language : system;
  }

  Locale resolve(List<Locale> preferred) =>
      choices[this] ??
      basicLocaleListResolution(preferred, AppLocalizations.supportedLocales);
}

/// Each desktop window has its own Flutter isolate. Services without a widget
/// context use the same generated messages as the window's localization delegate.
AppLocalizations _messages = lookupAppLocalizations(const Locale('zh'));
AppLocalizations get appStrings => _messages;
void setAppLocale(Locale locale) {
  _messages = lookupAppLocalizations(locale);
}

String languageName(Locale locale) =>
    lookupAppLocalizations(locale).languageName;
