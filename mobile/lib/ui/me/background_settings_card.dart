import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/storage/app_background_store.dart';
import 'package:osmium_mobile/state/app_background.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

class BackgroundSettingsCard extends ConsumerStatefulWidget {
  const BackgroundSettingsCard({super.key});

  @override
  ConsumerState<BackgroundSettingsCard> createState() =>
      _BackgroundSettingsCardState();
}

class _BackgroundSettingsCardState
    extends ConsumerState<BackgroundSettingsCard> {
  bool _choosing = false;

  Future<void> _choose({required bool fromUrl}) async {
    final state = ref.read(appBackgroundProvider);
    if (_choosing || state.busy) return;
    setState(() => _choosing = true);
    try {
      if (fromUrl) {
        final strings = context.l10n;
        final url = await showMiuixInputDialog(
          context: context,
          title: strings.appBackgroundUrl,
          initialValue: '',
          keyboardType: TextInputType.url,
          hintText: 'https://',
          validator: (value) => AppBackgroundStore.parseUrl(value) == null
              ? strings.appBackgroundUrlHint
              : null,
        );
        if (url == null || !mounted) return;
        await state.importUrl(url);
      } else {
        final picked = await FilePicker.platform.pickFiles(
          type: FileType.image,
          withData: false,
        );
        if (picked == null || !mounted) return;
        final path = picked.files.single.path;
        if (path == null || path.isEmpty) throw const FormatException();
        await state.importFile(File(path));
      }
    } catch (_) {
      if (mounted) {
        showMiuixToast(context, context.l10n.appBackgroundImportError);
      }
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  Future<void> _remove() async {
    try {
      await ref.read(appBackgroundProvider).remove();
    } catch (_) {
      if (mounted) {
        showMiuixToast(context, context.l10n.appBackgroundRemoveError);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final state = ref.watch(appBackgroundProvider);
    final picture = state.picture;
    final automatic = ref.watch(
      appControllerProvider.select((app) => app.settings.useBackgroundAccent),
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final busy = state.busy || _choosing;
    return MobileCard(
      child: Column(
        children: [
          MobileListTile(
            title: strings.appBackground,
            subtitle: state.unreadable
                ? strings.appBackgroundImportError
                : strings.appBackgroundHint,
            showChevron: false,
            trailing: busy
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : state.hasCopy
                ? TextButton(
                    onPressed: _remove,
                    style: TextButton.styleFrom(
                      foregroundColor: OsmiumColors.dangerFg(isDark),
                    ),
                    child: Text(strings.remove),
                  )
                : null,
          ),
          if (picture != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: TweenAnimationBuilder<double>(
                key: ObjectKey(picture),
                tween: Tween(begin: 0, end: 1),
                duration: OsmiumMotion.durationOr(
                  context,
                  const Duration(milliseconds: 400),
                ),
                curve: Curves.easeOutCirc,
                builder: (context, value, child) =>
                    Opacity(opacity: value, child: child),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: RawImage(
                    image: picture.image,
                    width: double.infinity,
                    height: 126,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
          const MobileDivider(),
          MobileListTile(
            icon: Icons.photo_outlined,
            title: strings.appBackgroundFile,
            enabled: !busy,
            onTap: busy ? null : () => _choose(fromUrl: false),
          ),
          const MobileDivider(),
          MobileListTile(
            icon: Icons.link_rounded,
            title: strings.appBackgroundUrl,
            enabled: !busy,
            onTap: busy ? null : () => _choose(fromUrl: true),
          ),
          if (picture != null) ...[
            const MobileDivider(),
            MobileListTile(
              title: strings.appBackgroundAccent,
              subtitle: automatic && picture.palette.accentArgb == null
                  ? strings.appBackgroundNeutral
                  : strings.appBackgroundAccentHint,
              showChevron: false,
              trailing: MobileSwitch(
                value: automatic,
                onChanged: (value) {
                  final app = ref.read(appControllerProvider);
                  app.updateSettings(
                    app.settings.copyWith(useBackgroundAccent: value),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
