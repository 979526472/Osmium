import 'package:flutter/cupertino.dart';
import 'package:macos_glass/macos_glass.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_message_center/osmium_message_center.dart';

import '../../core/strings.dart';
import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_page.dart';
import '../widgets/osmium_dialogs.dart';

String messageCenterLabel(BuildContext context) =>
    context.l10n.messageCenter;

String layoutShareTitle(BuildContext context) =>
    context.l10n.layoutShareMessageTitle;

class MacMessageCenterPage extends StatelessWidget {
  const MacMessageCenterPage({
    required this.center,
    required this.openLink,
    super.key,
  });

  final MessageCenter center;
  final Future<bool> Function(String) openLink;

  String _loadFailed(BuildContext context) =>
      context.l10n.messageCenterLoadFailed;

  Future<void> _menu(
    BuildContext context,
    InboxMessage message,
    Offset at,
  ) async {
    final label = context.l10n.messageCenterDelete;
    final choice = await showGlassMenu<int>(
      context,
      anchor: Rect.fromLTWH(at.dx, at.dy, 0, 0),
      minWidth: 144,
      items: [GlassMenuItem(value: 1, label: label)],
    );
    if (!context.mounted || choice?.value != 1 || !center.owns(message)) return;
    if (!center.signedIn) {
      OsmiumToast.show(
        context,
        context.l10n.messageCenterDeleteSignIn,
      );
      return;
    }
    final confirmed = await showOsmiumConfirm(
      context,
      title: context.l10n.messageCenterDeleteTitle,
      message: context.l10n.messageCenterDeleteBody,
      confirmLabel: label,
      cancelLabel: context.l10n.actionCancel,
      destructive: true,
    );
    if (!confirmed || !context.mounted || !center.owns(message)) return;
    try {
      await center.delete(message);
    } catch (_) {
      if (context.mounted) {
        OsmiumToast.show(
          context,
          context.l10n.messageCenterDeleteFailed,
        );
      }
    }
  }

  Future<void> _showPreview(BuildContext context, InboxMessage message) async {
    final document = center.open(message);
    await showCupertinoDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) => ListenableBuilder(
        listenable: center,
        builder: (context, child) => center.owns(message)
            ? child!
            : Center(
                child: CupertinoButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(_loadFailed(context)),
                ),
              ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (MediaQuery.sizeOf(context).width - 48)
                  .clamp(240.0, 700.0)
                  .toDouble(),
              maxHeight: (MediaQuery.sizeOf(context).height - 48)
                  .clamp(220.0, 650.0)
                  .toDouble(),
            ),
            child: CupertinoPopupSurface(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: DefaultTextStyle(
                  style: MacosTheme.of(context).typography.body,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: OsmiumText(
                              message.title,
                              style: MacosTheme.of(context).typography.title2,
                            ),
                          ),
                          MacosIconButton(
                            icon: const MacosIcon(CupertinoIcons.xmark),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                      OsmiumText(
                        _published(message.publishedAt),
                        style: TextStyle(
                          color: OsmiumMacTheme.secondaryText(context),
                        ),
                      ),
                      const SizedBox(height: 15),
                      Expanded(
                        child: FutureBuilder<MessageDocument>(
                          future: document,
                          builder: (context, snapshot) {
                            if (snapshot.hasError) {
                              return OsmiumText(_loadFailed(context));
                            }
                            final blocks = snapshot.data?.blocks;
                            if (blocks == null) {
                              return const Center(
                                child: CupertinoActivityIndicator(),
                              );
                            }
                            if (snapshot.data?.sender case final sender?) {
                              return SingleChildScrollView(
                                child: LayoutShareView(
                                  sender: sender,
                                  senderLabel: context.l10n.layoutShareSender,
                                  noEmailLabel: context.l10n.messageNoEmail,
                                  description: context.l10n.sharedLayoutDescription(message.preview),
                                  guide: snapshot.data!.accepted
                                      ? context.l10n.youAcceptedThisLayout
                                      : context.l10n.signInWithTheSameAccountOnMobile,
                                  secondaryColor: OsmiumMacTheme.secondaryText(
                                    context,
                                  ),
                                  fallbackIcon: CupertinoIcons.person,
                                ),
                              );
                            }
                            return ListView.builder(
                              itemCount: blocks.length,
                              itemBuilder: (context, index) => MessageBlockView(
                                key: ValueKey(index),
                                block: blocks[index],
                                linkColor: GlassTheme.of(context).accent,
                                secondaryColor: OsmiumMacTheme.secondaryText(
                                  context,
                                ),
                                openLink: (uri) async {
                                  if (!await openLink(uri.toString()) &&
                                      context.mounted) {
                                    OsmiumToast.show(
                                      context,
                                      context.l10n.couldNotOpenTheLink,
                                    );
                                  }
                                },
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: center,
    builder: (context, _) {
      final messages = center.messages;
      final secondary = OsmiumMacTheme.secondaryText(context);
      return OsmiumPage(
        title: messageCenterLabel(context),
        actions: [
          OsmiumButton(
            secondary: true,
            onPressed: center.canMarkAllRead ? center.markAllRead : null,
            child: OsmiumText(context.l10n.messageCenterMarkAllRead),
          ),
          OsmiumButton(
            secondary: true,
            onPressed: center.loading ? null : center.refresh,
            child: OsmiumText(context.l10n.refresh),
          ),
        ],
        spacing: 4,
        children: [
          if (center.loading) const CupertinoActivityIndicator(),
          if (!center.loading && messages.isEmpty)
            OsmiumText(
              center.failed
                  ? _loadFailed(context)
                  : context.l10n.messageCenterEmpty,
            ),
          for (final message in messages)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onSecondaryTapUp: (details) =>
                    _menu(context, message, details.globalPosition),
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => _showPreview(context, message),
                  child: OsmiumCard(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 14,
                          child: center.isUnread(message)
                              ? const Icon(
                                  CupertinoIcons.circle_fill,
                                  size: 8,
                                  color: CupertinoColors.systemRed,
                                )
                              : null,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              OsmiumText(
                                message.title,
                                style: MacosTheme.of(context).typography.body
                                    .copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 3),
                              OsmiumText(
                                message.preview,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: secondary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        OsmiumText(
                          _published(message.publishedAt),
                          style: TextStyle(color: secondary),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (center.hasMore)
            CupertinoButton(
              onPressed: center.loadingMore
                  ? null
                  : () async {
                      try {
                        await center.loadMore();
                      } catch (_) {
                        if (context.mounted) {
                          OsmiumToast.show(context, _loadFailed(context));
                        }
                      }
                    },
              child: Text(context.l10n.messageCenterMore),
            ),
        ],
      );
    },
  );
}

String _published(DateTime date) {
  final value = date.toLocal();
  String pad(int part) => part.toString().padLeft(2, '0');
  return '${value.year}-${pad(value.month)}-${pad(value.day)} ${pad(value.hour)}:${pad(value.minute)}';
}
