import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../osmium_message_center.dart';

class LayoutShareView extends StatelessWidget {
  const LayoutShareView({
    required this.sender,
    required this.senderLabel,
    required this.noEmailLabel,
    required this.description,
    required this.guide,
    required this.secondaryColor,
    required this.fallbackIcon,
    super.key,
  });

  final ShareSender sender;
  final String senderLabel;
  final String noEmailLabel;
  final String description;
  final String guide;
  final Color secondaryColor;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final avatar = sender.avatar;
    final fallback = ColoredBox(
      color: secondaryColor.withValues(alpha: 0.12),
      child: Icon(fallbackIcon, size: 26, color: secondaryColor),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ClipOval(
              child: SizedBox.square(
                dimension: 48,
                child: avatar == null
                    ? fallback
                    : Image.memory(
                        avatar,
                        fit: BoxFit.cover,
                        cacheWidth: 144,
                        cacheHeight: 144,
                        errorBuilder: (_, _, _) => fallback,
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sender.username ?? senderLabel,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    sender.email ?? noEmailLabel,
                    style: TextStyle(color: secondaryColor),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(description, style: const TextStyle(height: 1.5)),
        const SizedBox(height: 12),
        Text(guide, style: TextStyle(height: 1.6, color: secondaryColor)),
      ],
    );
  }
}

class MessageBlockView extends StatefulWidget {
  const MessageBlockView({
    required this.block,
    required this.linkColor,
    required this.secondaryColor,
    required this.openLink,
    super.key,
  });

  final MessageBlock block;
  final Color linkColor;
  final Color secondaryColor;
  final ValueChanged<Uri> openLink;

  @override
  State<MessageBlockView> createState() => _MessageBlockViewState();
}

class _MessageBlockViewState extends State<MessageBlockView> {
  final _links = <Uri, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final link in _links.values) {
      link.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final base = DefaultTextStyle.of(context).style;
    if (block.kind == 'rule') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ColoredBox(
          color: widget.secondaryColor.withValues(alpha: 0.36),
          child: const SizedBox(height: 1),
        ),
      );
    }
    final style = switch (block.kind) {
      'heading' => base.copyWith(
        fontSize: block.level <= 2 ? 21 : 17,
        fontWeight: FontWeight.w700,
      ),
      'quote' => base.copyWith(
        color: widget.secondaryColor,
        fontStyle: FontStyle.italic,
      ),
      'code' => base.copyWith(fontFamily: 'monospace'),
      _ => base,
    };
    final segments = <Widget>[];
    final spans = <InlineSpan>[];

    void flushText() {
      if (spans.isEmpty) return;
      segments.add(
        Text.rich(
          TextSpan(style: style, children: spans.toList(growable: false)),
        ),
      );
      spans.clear();
    }

    if (block.marker case final marker?) spans.add(TextSpan(text: '$marker  '));
    for (final run in block.runs) {
      if (run.image case final image?) {
        flushText();
        segments.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 580),
              child: _MessageImage(
                key: ValueKey(image),
                uri: image,
                alternative: run.text,
              ),
            ),
          ),
        );
        continue;
      }
      final link = run.link;
      spans.add(
        TextSpan(
          text: run.text,
          style: TextStyle(
            color: link == null ? null : widget.linkColor,
            decoration: link == null ? null : TextDecoration.underline,
            fontFamily: run.code ? 'monospace' : null,
            fontStyle: run.italic ? FontStyle.italic : null,
            fontWeight: run.bold ? FontWeight.w700 : null,
          ),
          recognizer: link == null
              ? null
              : _links.putIfAbsent(
                  link,
                  () =>
                      TapGestureRecognizer()
                        ..onTap = () => widget.openLink(link),
                ),
        ),
      );
    }
    flushText();
    return Padding(
      padding: EdgeInsets.only(
        left: block.indent * 14.0 + (block.kind == 'quote' ? 12 : 0),
        bottom: 10,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: segments,
      ),
    );
  }
}

class _MessageImage extends StatefulWidget {
  const _MessageImage({
    required this.uri,
    required this.alternative,
    super.key,
  });

  final Uri uri;
  final String alternative;

  @override
  State<_MessageImage> createState() => _MessageImageState();
}

class _MessageImageState extends State<_MessageImage> {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  late final _data = _load(widget.uri);

  static const _byteLimit = 16 * 1024 * 1024;

  @override
  void dispose() {
    _client.close(force: true);
    super.dispose();
  }

  Future<Uint8List> _load(Uri start) async {
    try {
      return await _download(
        _client,
        start,
      ).timeout(const Duration(seconds: 45));
    } finally {
      _client.close(force: true);
    }
  }

  Future<Uint8List> _download(HttpClient client, Uri start) async {
    var uri = start;
    for (var redirects = 0; redirects <= 3; redirects++) {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close();
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null) break;
        final next = uri.resolve(location);
        if (next.scheme != 'https' ||
            next.host.isEmpty ||
            next.userInfo.isNotEmpty)
          break;
        uri = next;
        continue;
      }
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > _byteLimit)
        break;
      final bytes = BytesBuilder(copy: false);
      await for (final part in response) {
        if (bytes.length + part.length > _byteLimit)
          throw const FormatException('Image response is too large');
        bytes.add(part);
      }
      return bytes.takeBytes();
    }
    throw const FormatException('Invalid image response');
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _data,
    builder: (context, snapshot) {
      final data = snapshot.data;
      return data == null
          ? Text(widget.alternative)
          : Image.memory(
              data,
              cacheWidth: 1400,
              fit: BoxFit.contain,
              semanticLabel: widget.alternative,
              errorBuilder: (_, _, _) => Text(widget.alternative),
            );
    },
  );
}
