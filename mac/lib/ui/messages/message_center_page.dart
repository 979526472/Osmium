import 'package:flutter/cupertino.dart';
import 'package:macos_glass/macos_glass.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_message_center/osmium_message_center.dart';

import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';

String messageCenterLabel(BuildContext context) =>
    _localized(context, '消息中心', 'Message center');

String layoutShareTitle(BuildContext context) =>
    _localized(context, '收到新的键位方案', 'New key layout shared with you');

String _localized(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class MacMessageCenterPage extends StatelessWidget {
  const MacMessageCenterPage({
    required this.center,
    required this.openLink,
    super.key,
  });

  final MessageCenter center;
  final Future<bool> Function(String) openLink;

  String _loadFailed(BuildContext context) =>
      _localized(context, '消息加载失败，请重试。', 'Could not load messages. Try again.');

  Future<void> _menu(
    BuildContext context,
    InboxMessage message,
    Offset at,
  ) async {
    final label = _localized(context, '删除消息', 'Delete message');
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
        _localized(context, '请先登录再删除消息。', 'Sign in to delete messages.'),
      );
      return;
    }
    final confirmed = await showOsmiumConfirm(
      context,
      title: _localized(
        context,
        '永久删除这条消息？',
        'Permanently delete this message?',
      ),
      message: _localized(
        context,
        '这条消息将从你的云端消息中心和所有已登录设备中移除，无法恢复。',
        'This will remove the message from your cloud inbox and all signed-in devices. This cannot be undone.',
      ),
      confirmLabel: label,
      cancelLabel: _localized(context, '取消', 'Cancel'),
      destructive: true,
    );
    if (!confirmed || !context.mounted || !center.owns(message)) return;
    try {
      await center.delete(message);
    } catch (_) {
      if (context.mounted) {
        OsmiumToast.show(
          context,
          _localized(
            context,
            '未能删除消息，请刷新后重试。',
            'Could not delete the message. Refresh and try again.',
          ),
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
                                  senderLabel: _localized(
                                    context,
                                    '分享者',
                                    'Sender',
                                  ),
                                  noEmailLabel: _localized(
                                    context,
                                    '未绑定邮箱',
                                    'No email linked',
                                  ),
                                  description: _localized(
                                    context,
                                    '对方向你分享了键位方案“${message.preview}”。',
                                    'This user shared the key layout “${message.preview}” with you.',
                                  ),
                                  guide: snapshot.data!.accepted
                                      ? _localized(
                                          context,
                                          '你已接收这份方案。',
                                          'You accepted this layout.',
                                        )
                                      : _localized(
                                          context,
                                          '请在30天内用同一账户打开手机端的我的-键位工坊-收件箱，或Windows端的键位模板-管理模板-收件箱。检查按键后点击确认接收。',
                                          'Sign in with the same account on mobile (Me - Key Layouts - Inbox) or Windows (Key layouts - Manage layouts - Inbox). Review and accept the layout within 30 days.',
                                        ),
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
                                      _localized(
                                        context,
                                        '无法打开链接',
                                        'Could not open the link',
                                      ),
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
      return ListView(
        padding: const EdgeInsets.fromLTRB(26, 20, 26, 30),
        children: [
          Row(
            children: [
              Expanded(
                child: OsmiumText(
                  messageCenterLabel(context),
                  style: MacosTheme.of(context).typography.largeTitle,
                ),
              ),
              CupertinoButton(
                onPressed: center.canMarkAllRead ? center.markAllRead : null,
                child: OsmiumText(
                  _localized(context, '一键已读', 'Mark all as read'),
                ),
              ),
              MacosIconButton(
                icon: const MacosIcon(CupertinoIcons.refresh),
                onPressed: center.refresh,
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (center.loading) const CupertinoActivityIndicator(),
          if (!center.loading && messages.isEmpty)
            OsmiumText(
              center.failed
                  ? _loadFailed(context)
                  : _localized(context, '暂无消息', 'No messages'),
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
              child: Text(_localized(context, '加载更多', 'Load more')),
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
