import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:osmium_mobile/services/storage/touch_layout_store.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/layout_exchange.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/ui/layouts/touch_layout_workspace_page.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

String layoutPublicationStatus(AppLocalizations l10n, String? status) =>
    switch (status) {
      'published' => l10n.layoutExchangePublished,
      'pending' => l10n.layoutIconPending,
      'icon_rejected' => l10n.layoutIconUpdateRejected,
      'unavailable' => l10n.layoutIconUnavailable,
      _ => l10n.layoutExchangeRejected,
    };

class LayoutSubmissionForm extends StatefulWidget {
  const LayoutSubmissionForm({
    super.key,
    required this.account,
    required this.scope,
    required this.preset,
    required this.market,
    this.source,
    this.publication,
  });

  final AccountService account;
  final AccountRequestScope scope;
  final TouchLayoutPreset preset;
  final bool market;
  final String? source;
  final LayoutExchangeItem? publication;

  @override
  State<LayoutSubmissionForm> createState() => _LayoutSubmissionFormState();
}

class _LayoutSubmissionFormState extends State<LayoutSubmissionForm> {
  static const _sourceLimit = 8 * 1024 * 1024;
  static const _iconLimit = 96 * 1024;
  static const _iconSide = 128;
  late final _text = TextEditingController(
    text: widget.publication?.description,
  );
  late final _game = TextEditingController(text: widget.publication?.game);
  late TouchLayoutPreset _draft = widget.preset;
  late Uint8List? _icon = widget.publication?.icon;
  String? _requestId;
  String? _submittedContent;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    _game.dispose();
    super.dispose();
  }

  Future<Uint8List> _loadIcon(PlatformFile file) async {
    if (file.size <= 0 || file.size > _sourceLimit) {
      throw const FormatException();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in file.xFile.openRead(0, file.size)) {
      if (bytes.length + part.length > _sourceLimit) {
        throw const FormatException();
      }
      bytes.add(part);
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes.takeBytes());
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width <= 0 ||
          descriptor.height <= 0 ||
          descriptor.width * descriptor.height > 16000000) {
        throw const FormatException();
      }
      final scale = math.min(
        1.0,
        _iconSide / math.max(descriptor.width, descriptor.height),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || png.lengthInBytes > _iconLimit) {
        throw const FormatException();
      }
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  Future<void> _pickIcon() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final files = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg'],
        withData: false,
      );
      if (files == null) return;
      final icon = await _loadIcon(files.files.single);
      if (mounted) setState(() => _icon = icon);
    } catch (_) {
      if (mounted) {
        setState(() => _error = context.l10n.layoutExchangeIconInvalid);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editTemplate() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TouchLayoutWorkspacePage(
          initial: _draft,
          onSave: (draft) async {
            if (mounted) setState(() => _draft = draft);
            return null;
          },
        ),
      ),
    );
  }

  bool _email = false;

  Future<void> _export() async {
    final text = context.l10n;
    setState(() => _busy = true);
    try {
      final preset = _draft.duplicate();
      final data = TouchLayoutConfig(
        presets: [preset], activeId: preset.id, enabled: true, gameMode: true,
      );
      final path = await FilePicker.platform.saveFile(
        dialogTitle: text.exportDialogTitle,
        fileName: text.configFileName,
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: utf8.encode(data.encode()),
      );
      if (mounted && path != null) Navigator.pop(context, text.exportSuccess);
    } catch (_) {
      if (mounted) setState(() => _error = text.exportFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final layout = _draft.copyWith(
      id: 'market-00000000-0000-0000-0000-000000000000',
      builtIn: false,
    );
    final value = _text.text.trim();
    final game = _game.text.trim();
    final json = layout.toJson();
    final publication = widget.publication;
    if (layout.buttons.isEmpty) {
      setState(() => _error = l10n.layoutExchangeTemplateEmpty);
      return;
    }
    if (utf8.encode(jsonEncode(json)).length > TouchLayoutPreset.maxBytes ||
        layout.buttons.length > TouchLayoutPreset.maxButtons) {
      setState(() => _error = l10n.touchLayoutTooLarge);
      return;
    }
    if (widget.market
        ? value.runes.length > 300
        : _email && (value.isEmpty || !value.contains('@'))) {
      setState(
        () => _error = widget.market
            ? l10n.layoutExchangeDescriptionLimit
            : l10n.layoutExchangeEmailInvalid,
      );
      return;
    }
    if (widget.market && (game.isEmpty || game.runes.length > 80)) {
      setState(() => _error = l10n.layoutExchangeGameRequired);
      return;
    }
    final payload = <String, dynamic>{
      'kind': widget.market ? 'market' : _email ? 'share' : 'code',
      'layout': json,
      if (widget.market) ...{
        'game': game,
        'description': value,
        'icon': _icon == null ? null : base64Encode(_icon!),
        if (publication != null) ...{
          'listingId': publication.id,
          'revision': publication.revision,
        },
      } else if (_email) ...{
        'email': value,
        'source': widget.source,
      },
    };
    final content = jsonEncode(payload);
    if (content != _submittedContent) {
      _submittedContent = content;
      _requestId = TouchLayoutPreset.newId();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.account.submitExchangedLayout(
        widget.scope,
        {...payload, 'requestId': _requestId},
      );
      if (!mounted) return;
      final result = response.data;
      if (result != null) {
        if (!widget.market && !_email) {
          final code = result['code'];
          if (code is! String || !RegExp(r'^OS-[A-Za-z0-9_-]{22}$').hasMatch(code)) {
            setState(() => _error = l10n.layoutCodeInvalid);
            return;
          }
          try {
            await Clipboard.setData(ClipboardData(text: code));
            if (mounted) Navigator.pop(context, l10n.layoutCodeCopied);
          } catch (_) {
            if (mounted) setState(() => _error = code);
          }
          return;
        }
        if (publication != null && result['status'] == 'rejected') {
          setState(() => _error = l10n.layoutExchangeUpdateRejected);
          return;
        }
        Navigator.pop(
          context,
          !widget.market
              ? l10n.layoutExchangeShareSubmitted
              : publication != null && result['status'] == 'published'
              ? l10n.layoutExchangeUpdated
              : layoutPublicationStatus(l10n, result['status'] as String?),
        );
      } else {
        setState(() => _error = layoutExchangeError(context, response));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = widget.market
        ? widget.publication == null
              ? l10n.layoutExchangePublish
              : l10n.layoutExchangeUpdate
        : _email ? l10n.layoutShareEmail : l10n.layoutCopyCode;
    final icon = _icon;
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (widget.market)
          MobileListTile(
            title: _draft.name,
            subtitle: l10n.editPictureButtons,
            icon: Icons.keyboard_outlined,
            enabled: !_busy,
            onTap: _editTemplate,
            padding: const EdgeInsets.symmetric(vertical: 8),
          )
        else
          Text(
            _draft.name,
            style: MiuixTheme.of(context).textStyles.body1
                .copyWith(fontWeight: FontWeight.w600),
          ),
        if (widget.market)
          OsmiumTextField(
            controller: _game,
            enabled: !_busy,
            hintText: l10n.layoutExchangeGame,
          ),
        if (!widget.market) ...[
          Wrap(
            spacing: 8,
            children: [
              for (final email in [false, true])
                ChoiceChip(
                  label: Text(email ? l10n.layoutShareEmail : l10n.layoutCopyCode),
                  selected: email == _email,
                  onSelected: _busy ? null : (_) => setState(() {
                    _email = email;
                    _error = null;
                  }),
                ),
              TextButton(onPressed: _busy ? null : _export, child: Text(l10n.exportConfig)),
            ],
          ),
        ],
        if (widget.market || _email)
        OsmiumTextField(
          controller: _text,
          enabled: !_busy,
          keyboardType: widget.market
              ? TextInputType.multiline
              : TextInputType.emailAddress,
          maxLines: widget.market ? 3 : 1,
          hintText: widget.market
              ? l10n.layoutExchangeDescription
              : l10n.layoutExchangeRecipient,
        ),
        if (!widget.market)
          Text(
            _email ? l10n.layoutShareDisclosure : l10n.layoutCodeInfo,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (widget.market)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              if (icon != null) Image.memory(icon, width: 42, height: 42),
              MiuixButton(
                enabled: !_busy,
                onPressed: _busy ? null : _pickIcon,
                minHeight: 38,
                cornerRadius: 12,
                insideMargin: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.image_outlined, size: 17),
                    const SizedBox(width: 6),
                    Text(l10n.layoutExchangeIcon),
                  ],
                ),
              ),
              if (icon != null)
                MiuixIconButton(
                  onPressed: _busy ? null : () => setState(() => _icon = null),
                  minWidth: 34,
                  minHeight: 34,
                  child: const Icon(Icons.close_rounded, size: 18),
                ),
            ],
          ),
        if (_error case final error?)
          SelectableText(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_busy) const MiuixLinearProgressIndicator(height: 3),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: MiuixTextButton(
                l10n.actionCancel,
                enabled: !_busy,
                onPressed: _busy ? null : () => Navigator.pop(context),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MiuixTextButton(
                label,
                enabled: !_busy,
                onPressed: _busy ? null : _submit,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
              ),
            ),
          ],
        ),
      ],
    );
    if (!widget.market) return PopScope(canPop: !_busy, child: form);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final padding = responsiveHorizontalPadding(
      MediaQuery.sizeOf(context).width,
    );
    return PopScope(
      canPop: !_busy,
      child: AppBackgroundScaffold(
        backgroundColor: OsmiumColors.pageBg(isDark),
        body: Column(
          children: [
            MobileTopBar(title: label),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  padding,
                  14,
                  padding,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                children: [
                  MobileCard(padding: const EdgeInsets.all(16), child: form),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> importPrivateLayout(BuildContext context, AccountService account, AccountRequestScope scope) async {
  final text = context.l10n;
  final value = await showMiuixInputDialog(
    context: context,
    title: text.layoutCodeImport,
    initialValue: '',
    hintText: 'OS-...',
    validator: (value) => RegExp(r'^OS-[A-Za-z0-9_-]{22}$').hasMatch(value.trim()) ? null : text.layoutCodeInvalid,
  );
  if (!context.mounted || value == null) return null;
  final result = await account.importLayoutCode(scope, value.trim());
  if (!context.mounted) return null;
  if (result.ok && result.data != null) return result.data;
  showMiuixToast(context, result.httpStatusCode == 404 ? text.layoutCodeInvalid : layoutExchangeError(context, result));
  return null;
}

String layoutExchangeError(
  BuildContext context,
  AccountApiResult<Object?> result,
) {
  final l10n = context.l10n;
  if (result.needsCaptcha) return l10n.securityCheckCancelled;
  return switch (result.code) {
    OsmiumErrorCode.layoutButtonTextRejected => l10n.touchButtonTextRejected,
    OsmiumErrorCode.layoutShareDailyLimit => l10n.layoutExchangeShareLimit,
    OsmiumErrorCode.layoutMarketDailyLimit => l10n.layoutExchangeMarketLimit,
    OsmiumErrorCode.invalidEmail => l10n.layoutExchangeEmailInvalid,
    OsmiumErrorCode.payloadTooLarge => l10n.touchLayoutTooLarge,
    OsmiumErrorCode.concurrentOperation => l10n.touchLayoutsConflict,
    OsmiumErrorCode.touchLayoutLimitExceeded => l10n.touchLayoutLimit(
      TouchLayoutPreset.maxAccountSaved,
    ),
    _ => l10n.requestFailedWithStatus(
      result.code > 0 ? result.code : result.httpStatusCode,
    ),
  };
}
