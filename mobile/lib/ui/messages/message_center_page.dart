import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart' show MiuixCircularProgressIndicator;
import 'package:osmium_message_center/osmium_message_center.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart'
    show MobilePullToRefresh;

class MessageCenterEntry extends StatelessWidget {
  const MessageCenterEntry({
    required this.center,
    required this.onTap,
    super.key,
  });

  final MessageCenter center;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: center,
    builder: (context, _) => IconButton(
      onPressed: onTap,
      tooltip: center.hasNew
          ? context.l10n.messageCenterUnread
          : context.l10n.messageCenter,
      icon: Badge(
        isLabelVisible: center.hasNew,
        backgroundColor: Theme.of(context).colorScheme.error,
        child: const Icon(Icons.notifications_none_rounded, size: 23),
      ),
    ),
  );
}

class MessageCenterPage extends StatelessWidget {
  const MessageCenterPage({
    required this.center,
    required this.openLink,
    super.key,
  });

  final MessageCenter center;
  final Future<bool> Function(String) openLink;

  Future<void> _delete(BuildContext context, InboxMessage message) async {
    final text = context.l10n;
    if (!center.signedIn) {
      showMiuixToast(context, text.messageCenterDeleteSignIn);
      return;
    }
    final confirmed = await showMiuixConfirmDialog(
      context: context,
      title: text.messageCenterDeleteTitle,
      message: text.messageCenterDeleteBody,
      confirmLabel: text.messageCenterDelete,
      destructive: true,
    );
    if (!confirmed || !context.mounted || !center.owns(message)) return;
    try {
      await center.delete(message);
    } catch (_) {
      if (context.mounted) {
        showMiuixToast(context, text.messageCenterDeleteFailed);
      }
    }
  }

  Future<void> _open(BuildContext context, InboxMessage message) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _MessageDetail(
          center: center,
          message: message,
          openLink: openLink,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(text.messageCenter),
        actions: [
          ListenableBuilder(
            listenable: center,
            builder: (context, _) => TextButton(
              onPressed: center.canMarkAllRead ? center.markAllRead : null,
              child: Text(text.messageCenterMarkAllRead),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: center,
        builder: (context, _) {
          if (center.loading) {
            return const Center(child: MiuixCircularProgressIndicator());
          }
          final items = center.messages;
          return MobilePullToRefresh(
            onRefresh: center.refresh,
            child: ListView(
              physics: MobilePullToRefresh.physics,
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
              children: [
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      center.failed
                          ? text.messageCenterLoadFailed
                          : text.messageCenterEmpty,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                for (final message in items)
                  ListTile(
                    key: ValueKey(message.id),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    onLongPress: () => _delete(context, message),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            message.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (center.isUnread(message))
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Icon(
                              Icons.circle,
                              color: colors.error,
                              size: 8,
                            ),
                          ),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          message.preview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _messageTime(context, message.publishedAt),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    onTap: () => _open(context, message),
                  ),
                if (center.hasMore)
                  TextButton(
                    onPressed: center.loadingMore
                        ? null
                        : () async {
                            try {
                              await center.loadMore();
                            } catch (_) {
                              if (context.mounted) {
                                showMiuixToast(
                                  context,
                                  text.messageCenterLoadFailed,
                                );
                              }
                            }
                          },
                    child: Text(text.messageCenterMore),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _MessageDetail extends StatefulWidget {
  const _MessageDetail({
    required this.center,
    required this.message,
    required this.openLink,
  });

  final MessageCenter center;
  final InboxMessage message;
  final Future<bool> Function(String) openLink;

  @override
  State<_MessageDetail> createState() => _MessageDetailState();
}

class _MessageDetailState extends State<_MessageDetail> {
  late Future<MessageDocument> _document = widget.center.open(widget.message);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.messageCenter)),
      body: ListenableBuilder(
        listenable: widget.center,
        builder: (context, child) => widget.center.owns(widget.message)
            ? child!
            : Center(child: Text(context.l10n.messageCenterLoadFailed)),
        child: FutureBuilder<MessageDocument>(
          future: _document,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => setState(
                    () => _document = widget.center.open(widget.message),
                  ),
                  child: Text(context.l10n.messageCenterLoadFailed),
                ),
              );
            }
            final doc = snapshot.data;
            if (doc == null) {
              return const Center(child: MiuixCircularProgressIndicator());
            }
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 28),
              itemCount: doc.sender == null ? doc.blocks.length + 1 : 2,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          doc.message.title,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _messageTime(context, doc.message.publishedAt),
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  );
                }
                if (doc.sender case final sender?) {
                  final text = context.l10n;
                  return LayoutShareView(
                    sender: sender,
                    senderLabel: text.layoutShareSender,
                    noEmailLabel: text.layoutShareMissingEmail,
                    description: text.layoutShareMessageBody(
                      doc.message.preview,
                    ),
                    guide: doc.accepted
                        ? text.layoutShareAccepted
                        : text.layoutShareGuide,
                    secondaryColor: colors.onSurfaceVariant,
                    fallbackIcon: Icons.person_outline,
                  );
                }
                return MessageBlockView(
                  block: doc.blocks[index - 1],
                  linkColor: colors.onPrimaryContainer,
                  secondaryColor: colors.onSurfaceVariant,
                  openLink: (link) async {
                    if (!await widget.openLink(link.toString()) &&
                        context.mounted) {
                      showMiuixToast(
                        context,
                        context.l10n.unableToOpenTheDownloadLink,
                      );
                    }
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}

String _messageTime(BuildContext context, DateTime value) {
  final format = MaterialLocalizations.of(context);
  return '${format.formatMediumDate(value)} ${format.formatTimeOfDay(TimeOfDay.fromDateTime(value))}';
}
