import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/services/permissions/file_permission_service.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/me/avatar_crop_page.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';

void showAvatarPreview(BuildContext context, AppController app) {
  final scope = app.accountService.requestScope;
  if (scope == null) return;
  OsmiumHaptics.selection();
  Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => _AvatarPreviewPage(scope: scope)),
  );
}

class _AvatarPreviewPage extends ConsumerStatefulWidget {
  const _AvatarPreviewPage({required this.scope});

  final AccountRequestScope scope;

  @override
  ConsumerState<_AvatarPreviewPage> createState() => _AvatarPreviewPageState();
}

class _AvatarPreviewPageState extends ConsumerState<_AvatarPreviewPage> {
  bool _busy = false;
  String? _avatarData;
  Uint8List? _bytes;

  AccountSessionData? _currentAccount(AppController app) =>
      app.accountService.requestScope == widget.scope &&
          app.account?.userId == widget.scope.userId
      ? app.account
      : null;

  bool get _canChange {
    if (!mounted) return false;
    final account = _currentAccount(ref.read(appControllerProvider));
    return account != null &&
        account.isProfileComplete &&
        !account.avatarReview.pending;
  }

  Future<void> _changeAvatar() async {
    if (_busy || !_canChange) return;
    OsmiumHaptics.selection();
    setState(() => _busy = true);
    try {
      final bridge = ref.read(platformBridgeProvider);
      await FilePermissionService.ensureImagePickerAccess(
        platformBridge: bridge,
      );
      if (!_canChange) return;
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (!_canChange || result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      var rawBytes = picked.bytes;
      final path = picked.path;
      if ((rawBytes == null || rawBytes.isEmpty) &&
          path != null &&
          path.isNotEmpty) {
        rawBytes = await File(path).readAsBytes();
      }
      if (!mounted || !_canChange) return;
      if (rawBytes == null || rawBytes.isEmpty) {
        showMiuixToast(context, context.l10n.couldnTReadTheSelectedImage);
        return;
      }
      final cropped = await showAvatarCropPage(
        context: context,
        imageBytes: rawBytes,
      );
      if (!_canChange || cropped == null || cropped.isEmpty) return;
      final data = await bridge.compressAvatar(cropped);
      if (!mounted || !_canChange) return;
      if (data == null || data.isEmpty) {
        showMiuixToast(
          context,
          context.l10n.imageProcessingFailedTryADifferentImage,
        );
        return;
      }
      final app = ref.read(appControllerProvider);
      final resultUpdate = await app.updateAccountProfile(avatarData: data);
      if (!mounted || _currentAccount(app) == null) return;
      if (resultUpdate.ok) {
        OsmiumHaptics.confirm();
      } else {
        showMiuixToast(
          context,
          resultUpdate.message.isNotEmpty
              ? resultUpdate.message
              : context.l10n.couldnTUpdateTheAvatar,
        );
      }
    } catch (_) {
      if (mounted && _currentAccount(ref.read(appControllerProvider)) != null) {
        showMiuixToast(context, context.l10n.avatarUploadFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadAvatar() async {
    final data = _avatarData;
    final bytes = _bytes;
    if (_busy ||
        bytes == null ||
        data == null ||
        _currentAccount(ref.read(appControllerProvider))?.avatarData != data) {
      return;
    }
    final extension = switch (data
        .substring(0, data.indexOf(';'))
        .trim()
        .toLowerCase()) {
      'data:image/png' => 'png',
      'data:image/webp' => 'webp',
      'data:image/jpeg' || 'data:image/jpg' => 'jpg',
      _ => null,
    };
    if (extension == null) {
      showMiuixToast(context, context.l10n.avatarSaveFailed);
      return;
    }
    OsmiumHaptics.selection();
    setState(() => _busy = true);
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final path = await FilePicker.platform.saveFile(
        fileName: 'Osmium-avatar-$stamp.$extension',
        type: FileType.custom,
        allowedExtensions: [extension],
        bytes: bytes,
      );
      if (mounted && path != null) {
        showMiuixToast(context, context.l10n.avatarSaved);
      }
    } catch (_) {
      if (mounted) showMiuixToast(context, context.l10n.avatarSaveFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(appControllerProvider.select(_currentAccount));
    if (_avatarData != account?.avatarData) {
      _avatarData = account?.avatarData;
      _bytes = decodeAvatarDataUri(_avatarData);
    }
    final bytes = _bytes;
    final l10n = context.l10n;
    final hint = switch (account) {
      null => null,
      _ when account.avatarReview.pending => l10n.avatarReviewPending,
      _ when !account.isProfileComplete => l10n.avatarProfileRequired,
      _ when account.avatarReview.state == 'unavailable' =>
        l10n.avatarReviewUnavailable,
      _ => null,
    };
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0C10),
        body: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  const BackButton(color: Colors.white),
                  Expanded(
                    child: Text(
                      l10n.avatarTitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 17,
                      ),
                    ),
                  ),
                  if (bytes != null)
                    IconButton(
                      tooltip: l10n.downloadAvatar,
                      color: Colors.white,
                      disabledColor: Colors.white38,
                      icon: const Icon(Icons.file_download_outlined),
                      onPressed: _busy ? null : _downloadAvatar,
                    )
                  else
                    const SizedBox(width: 48),
                ],
              ),
              Expanded(
                child: bytes == null
                    ? Center(
                        child: Text(
                          account == null ? l10n.notSignedIn : l10n.noAvatar,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      )
                    : InteractiveViewer(
                        key: ValueKey(_avatarData),
                        maxScale: 5,
                        child: SizedBox.expand(
                          child: Image.memory(
                            bytes,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.high,
                            errorBuilder: (_, _, _) => Center(
                              child: Text(
                                l10n.theAvatarImageIsInvalidOrTooLarge,
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
              if (hint != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: Text(
                    hint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              if (account != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  child: FilledButton.icon(
                    onPressed: !_busy && _canChange ? _changeAvatar : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: OsmiumColors.brand(true),
                      foregroundColor: OsmiumColors.onBrandFor(true),
                      disabledBackgroundColor: Colors.white12,
                      disabledForegroundColor: Colors.white60,
                      minimumSize: const Size(168, 46),
                    ),
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white70,
                            ),
                          )
                        : const Icon(Icons.photo_camera_outlined, size: 20),
                    label: Text(l10n.changeAvatar),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
