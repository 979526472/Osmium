# Desktop translations

The macOS and Linux clients share these catalogs. Run Flutter commands from
the `mac` directory. The English template and generated Dart files follow
the same layout as `mobile/lib/l10n`.

1. Copy `app_en.arb` to `app_<locale>.arb` and set `@@locale` to the locale
   code. Set `languageName` to the language's own name for the Settings menu.
2. Translate the messages, keeping the keys and named placeholders intact.
   Placeholders may move within a sentence. Keep device names, file paths
   and other runtime values in placeholders.
3. Run `flutter gen-l10n` and `flutter test test/desktop_parity_test.dart`.
   Commit the catalogs and the regenerated files under `generated/`.

Settings reads the generated locale list. Window preferences use BCP-47 tags
or `system`. Widgets read `context.l10n`. Services without a build context
read `appStrings` in their window's isolate.

Native AppKit menus and update notes currently use Chinese for Chinese
locales and English for other locales.
