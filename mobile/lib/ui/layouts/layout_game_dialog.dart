import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/layout_exchange.dart';
import 'package:osmium_mobile/services/account/account_service.dart';
import 'package:osmium_mobile/ui/layouts/layout_submission_form.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';

class LayoutGameDialog extends StatefulWidget {
  const LayoutGameDialog({
    super.key,
    required this.account,
    required this.scope,
  });

  final AccountService account;
  final AccountRequestScope scope;

  @override
  State<LayoutGameDialog> createState() => _LayoutGameDialogState();
}

class _LayoutGameDialogState extends State<LayoutGameDialog> {
  final _input = TextEditingController();
  final _previous = <String?>[];
  LayoutGamePage? _page;
  String? _current;
  String? _error;
  String _search = '';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load(0);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _load(int direction) async {
    if (_loading) return;
    final cursor = direction > 0
        ? _page?.next
        : direction < 0
        ? _previous.last
        : null;
    setState(() {
      _loading = true;
      _error = null;
    });
    final search = direction == 0 ? _input.text.trim() : _search;
    final result = await widget.account.fetchLayoutGames(
      widget.scope,
      cursor: cursor,
      search: search,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (result.data == null) {
        _error = layoutExchangeError(context, result);
        return;
      }
      if (direction == 0) _previous.clear();
      if (direction > 0) _previous.add(_current);
      if (direction < 0) _previous.removeLast();
      _search = search;
      _current = cursor;
      _page = result.data;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final page = _page;
    return SizedBox(
      height: 390,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OsmiumTextField(
            controller: _input,
            hintText: l10n.layoutExchangeGame,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(0),
            trailingIcon: MiuixIconButton(
              onPressed: _loading ? null : () => _load(0),
              minWidth: 36,
              minHeight: 36,
              child: const Icon(Icons.search_rounded, size: 19),
            ),
          ),
          if (_loading) ...[
            const SizedBox(height: 8),
            const MiuixLinearProgressIndicator(height: 3),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 8),
            Text(error),
          ],
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              children: [
                ListTile(
                  title: Text(l10n.layoutExchangeAllGames),
                  onTap: () => Navigator.pop(
                    context,
                    LayoutGameChoice('', l10n.layoutExchangeAllGames),
                  ),
                ),
                for (final game in page?.items ?? const <LayoutGameChoice>[])
                  ListTile(
                    title: Text(game.name),
                    onTap: () => Navigator.pop(context, game),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: MiuixTextButton(
                  l10n.layoutExchangePrevious,
                  enabled: !(_loading || _previous.isEmpty),
                  onPressed: _loading || _previous.isEmpty
                      ? null
                      : () => _load(-1),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: MiuixTextButton(
                  l10n.layoutExchangeMore,
                  enabled: !(_loading || page?.next == null),
                  onPressed: _loading || page?.next == null
                      ? null
                      : () => _load(1),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: MiuixTextButton(
                  l10n.actionCancel,
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
