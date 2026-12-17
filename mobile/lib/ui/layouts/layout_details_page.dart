import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/layout_exchange.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/ui/layouts/layout_submission_form.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

class LayoutDetailsPage extends StatefulWidget {
  const LayoutDetailsPage({
    super.key,
    required this.account,
    required this.scope,
    required this.view,
    required this.summary,
    required this.onChanged,
    this.onImported,
    required this.onEditCopy,
  });

  final AccountService account;
  final AccountRequestScope scope;
  final LayoutExchangeView view;
  final LayoutExchangeItem summary;
  final VoidCallback onChanged;
  final ValueChanged<String>? onImported;
  final Future<void> Function(TouchLayoutPreset) onEditCopy;

  @override
  State<LayoutDetailsPage> createState() => _LayoutDetailsPageState();
}

class _LayoutDetailsPageState extends State<LayoutDetailsPage> {
  late LayoutExchangeItem _item = widget.summary;
  Timer? _reviewTimer;
  bool _loading = false;
  bool _busy = false;
  String? _error;

  bool get _market => widget.view == LayoutExchangeView.market;
  bool get _owned => widget.view == LayoutExchangeView.mine;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reviewTimer?.cancel();
    super.dispose();
  }

  void _watchIcon() {
    _reviewTimer?.cancel();
    if (!_owned || _item.status != 'pending') return;
    _reviewTimer = Timer(const Duration(seconds: 12), () async {
      if (!mounted) return;
      if (_loading || _busy || ModalRoute.of(context)?.isCurrent != true) {
        _watchIcon();
        return;
      }
      final result = await widget.account.fetchLayoutExchangeItem(
        widget.scope,
        widget.view,
        _item.id,
      );
      if (!mounted || _loading || _busy) return;
      final item = result.data;
      if (item != null && item.layout != null && item.status != 'pending') {
        setState(() => _item = item);
        widget.onChanged();
      } else if (result.ok) {
        _watchIcon();
      }
    });
  }

  Future<void> _load() async {
    if (_loading || _busy) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final result = await widget.account.fetchLayoutExchangeItem(
      widget.scope,
      widget.view,
      _item.id,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (result.data case final item? when item.layout != null) {
        if (_item.status == 'pending' && item.status != 'pending') {
          widget.onChanged();
        }
        _item = item;
        _watchIcon();
      } else {
        _error = layoutExchangeError(context, result);
      }
    });
  }

  Future<T?> _request<T>(Future<AccountApiResult<T>> Function() send) async {
    if (_busy || _loading) return null;
    setState(() => _busy = true);
    try {
      final result = await send();
      if (!mounted) return null;
      if (!result.ok || result.data == null) {
        showMiuixToast(context, layoutExchangeError(context, result));
        return null;
      }
      return result.data;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _react(LayoutReaction reaction, bool enabled) async {
    final engagement = await _request(
      () => widget.account.setLayoutReaction(
        widget.scope,
        _item.id,
        reaction,
        enabled,
      ),
    );
    if (!mounted || engagement == null) return;
    setState(() => _item = _item.withEngagement(engagement));
    widget.onChanged();
  }

  Future<void> _import() async {
    final saved = await _request(
      () => widget.account.importExchangedLayout(
        widget.scope,
        widget.view,
        _item.id,
      ),
    );
    if (!mounted || saved == null) return;
    widget.onChanged();
    if (widget.onImported case final callback?) {
      callback(saved.id);
      Navigator.of(context).pop();
      return;
    }
    showMiuixToast(context, context.l10n.layoutExchangeImported);
    if (!_market) {
      Navigator.of(context).pop();
    } else if (saved.uses case final uses?) {
      setState(
        () => _item = _item.withEngagement(_item.engagement.withUses(uses)),
      );
    } else {
      await _load();
    }
  }

  Future<void> _delete() async {
    final l10n = context.l10n;
    final confirmed = await showMiuixConfirmDialog(
      context: context,
      title: l10n.layoutExchangeDeleteConfirm,
      message: _item.name,
      confirmLabel: l10n.actionDelete,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    final deleted = await _request(
      () => widget.account.deletePublishedLayout(widget.scope, _item.id),
    );
    if (!mounted || deleted == null) return;
    widget.onChanged();
    showMiuixToast(context, l10n.layoutExchangeDeleted);
    Navigator.of(context).pop();
  }

  Future<void> _update() async {
    final layout = _item.layout;
    if (layout == null || _item.revision == null) return;
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => LayoutSubmissionForm(
          account: widget.account,
          scope: widget.scope,
          preset: layout,
          market: true,
          publication: _item,
        ),
      ),
    );
    if (!mounted || message == null) return;
    widget.onChanged();
    showMiuixToast(context, message);
    await _load();
  }

  Future<void> _share(TouchLayoutPreset layout) async {
    final message = await showMiuixModalDialog<String>(
      context: context,
      title: context.l10n.layoutExchangeShare,
      contentBuilder: (_) => LayoutSubmissionForm(
        account: widget.account,
        scope: widget.scope,
        preset: layout,
        market: false,
        source: 'market-${_item.id}',
      ),
    );
    if (mounted && message != null) showMiuixToast(context, message);
  }

  String _binding(TouchButtonSpec button, AppLocalizations l10n) {
    return switch (button.action) {
      TouchButtonAction.key => button.keyLabel,
      TouchButtonAction.combo => button.comboLabels.join(' + '),
      TouchButtonAction.mouse => switch (button.mouseButton) {
        1 => l10n.mouseLeft,
        2 => l10n.mouseMiddle,
        3 => l10n.mouseRight,
        4 => l10n.mouseX1,
        5 => l10n.mouseX2,
        _ => button.label,
      },
      TouchButtonAction.joystick =>
        button.stickLabels.isEmpty
            ? l10n.joystick
            : button.stickLabels.join(' / '),
      TouchButtonAction.wheelUp => l10n.touchWheelUp,
      TouchButtonAction.wheelDown => l10n.touchWheelDown,
      TouchButtonAction.toggleVisibility => l10n.touchToggleButtons,
    };
  }

  Widget _marketActions(AppLocalizations l10n, bool enabled) {
    final engagement = _item.engagement;
    final colors = MiuixButtonDefaults.buttonColorsPrimary(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        MiuixTextButton(
          '${engagement.liked ? l10n.layoutExchangeUnlike : l10n.layoutExchangeLike} (${engagement.likes})',
          colors: engagement.liked ? colors : null,
          enabled: enabled,
          onPressed: enabled
              ? () => _react(LayoutReaction.like, !engagement.liked)
              : null,
        ),
        MiuixTextButton(
          engagement.favorite
              ? l10n.layoutExchangeUnfavorite
              : l10n.layoutExchangeFavorite,
          colors: engagement.favorite ? colors : null,
          enabled: enabled,
          onPressed: enabled
              ? () => _react(LayoutReaction.favorite, !engagement.favorite)
              : null,
        ),
        MiuixTextButton(
          l10n.layoutExchangeAdd,
          colors: colors,
          enabled: enabled,
          onPressed: enabled ? _import : null,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final layout = _item.layout;
    final enabled = layout != null && !_busy && !_loading && _error == null;
    final padding = responsiveHorizontalPadding(
      MediaQuery.sizeOf(context).width,
    );
    return PopScope(
      canPop: !_busy,
      child: AppBackgroundScaffold(
        backgroundColor: OsmiumColors.pageBg(isDark),
        body: Column(
          children: [
            MobileTopBar(title: l10n.layoutExchangeDetails),
            if (_loading || _busy)
              const MiuixLinearProgressIndicator(height: 3),
            Expanded(
              child: MobilePullToRefresh(
                onRefresh: _load,
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    padding,
                    14,
                    padding,
                    MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  physics: MobilePullToRefresh.physics,
                  children: [
                    MobileCard(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [
                          Row(
                            spacing: 10,
                            children: [
                              if (_item.icon case final icon?)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.memory(
                                    icon,
                                    width: 48,
                                    height: 48,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        const SizedBox.shrink(),
                                  ),
                                ),
                              Expanded(
                                child: Text(
                                  _item.name,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall,
                                ),
                              ),
                            ],
                          ),
                          if (_market || _owned)
                            Row(
                              spacing: 10,
                              children: [
                                LayoutPublisherAvatar(
                                  publisher: _item.publisher,
                                  size: 36,
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(l10n.layoutExchangePublisher),
                                      Text(
                                        _item.publisher?.username ??
                                            l10n.osmiumUser,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          if (_item.game case final game?) Text(game),
                          if (_item.description.isNotEmpty)
                            Text(_item.description),
                          if (_market)
                            Text(
                              l10n.layoutExchangeEngagement(
                                _item.uses,
                                _item.shares,
                              ),
                            ),
                          if (_owned)
                            Text(
                              layoutPublicationStatus(l10n, _item.status),
                            ),
                          if (_market || _owned)
                            SelectableText(
                              l10n.layoutExchangeIdentifier(_item.id),
                            ),
                          if (_market) _marketActions(l10n, enabled),
                          if (_error case final error?)
                            Text(
                              error,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (layout != null) ...[
                      const SizedBox(height: 14),
                      MobileCard(
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: CustomPaint(
                            painter: _LayoutPreview(layout.buttons),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      MobileCard(
                        child: Column(
                          children: [
                            if (!_market && !_owned) ...[
                              MobileListTile(
                                title: l10n.layoutExchangeAccept,
                                subtitle: l10n.layoutExchangeAcceptPrompt,
                                icon: Icons.download_outlined,
                                enabled: enabled,
                                onTap: _import,
                              ),
                            ],
                            if (_market && layout.buttons.isNotEmpty) ...[
                              MobileListTile(
                                title: l10n.layoutExchangeShare,
                                icon: Icons.mail_outline_rounded,
                                enabled: enabled,
                                onTap: () => _share(layout),
                              ),
                              const MobileDivider(),
                            ],
                            if (_market)
                              MobileListTile(
                                title: l10n.touchEditorCopyAndEdit,
                                icon: Icons.copy_outlined,
                                enabled: enabled,
                                onTap: () => widget.onEditCopy(layout),
                              ),
                            if (_owned) ...[
                              MobileListTile(
                                title: l10n.layoutExchangeUpdate,
                                icon: Icons.edit_outlined,
                                enabled: enabled &&
                                    _item.revision != null &&
                                    _item.status != 'pending',
                                onTap: _update,
                              ),
                              const MobileDivider(),
                              MobileListTile(
                                title: l10n.layoutExchangeDelete,
                                icon: Icons.delete_outline_rounded,
                                danger: true,
                                enabled: enabled,
                                onTap: _delete,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      MobileCard(
                        child: Column(
                          children: [
                            MobileListTile(
                              title: l10n.layoutExchangeComponents,
                              trailingText: layout.buttons.length.toString(),
                              showChevron: false,
                            ),
                            for (final button in layout.buttons) ...[
                              const MobileDivider(),
                              MobileListTile(
                                title: button.label.isEmpty
                                    ? _binding(button, l10n)
                                    : button.label,
                                subtitle: _binding(button, l10n),
                                showChevron: false,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LayoutPublisherAvatar extends StatelessWidget {
  const LayoutPublisherAvatar({
    super.key,
    required this.publisher,
    this.size = 34,
  });

  final LayoutPublisher? publisher;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final avatar = publisher?.avatar;
    final placeholder = ColoredBox(
      color: OsmiumColors.cardSubtleBg(isDark),
      child: Icon(Icons.person_outline_rounded, size: size * 0.6),
    );
    return ClipOval(
      child: SizedBox.square(
        dimension: size,
        child: avatar == null
            ? placeholder
            : Image.memory(
                avatar,
                fit: BoxFit.cover,
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                    .ceil(),
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

class _LayoutPreview extends CustomPainter {
  const _LayoutPreview(this.buttons);

  final List<TouchButtonSpec> buttons;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xff202833),
    );
    for (final button in buttons) {
      final radius = size.shortestSide * button.size / 2;
      final center = Offset(
        (button.x * size.width).clamp(radius, size.width - radius).toDouble(),
        (button.y * size.height).clamp(radius, size.height - radius).toDouble(),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = OsmiumColors.sessionCardFill.withValues(
            alpha: button.opacity,
          ),
      );
      final label = button.label.isNotEmpty ? button.label : button.keyLabel;
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: Colors.white,
            fontSize: (radius * 0.6).clamp(7, 15).toDouble(),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: radius * 1.7);
      painter.paint(
        canvas,
        center - Offset(painter.width / 2, painter.height / 2),
      );
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _LayoutPreview oldDelegate) =>
      oldDelegate.buttons != buttons;
}
