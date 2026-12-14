import 'package:flutter/cupertino.dart';

import '../../core/strings.dart';
import '../../services/network/lan_discovery.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_page.dart';
import '../shell/shell_scope.dart';

class LanPage extends StatefulWidget {
  const LanPage({
    super.key,
    this.discover,
    this.peers,
    this.selected,
    this.onResults,
  });
  final Future<List<LanPeer>> Function()? discover;
  final List<LanPeer>? peers;
  final String? selected;
  final ValueChanged<List<LanPeer>>? onResults;
  @override
  State<LanPage> createState() => _LanPageState();
}

class _LanPageState extends State<LanPage> {
  LanDiscovery? _search;
  List<LanPeer>? _results;
  String? _error;

  Future<void> _refresh() async {
    final search = LanDiscovery();
    setState(() {
      _search = search;
      _error = null;
      _results = null;
    });
    try {
      final peers = await (widget.discover?.call() ?? search.search());
      if (mounted && _search == search) {
        setState(() => _results = peers);
        widget.onResults?.call(peers);
      }
    } catch (_) {
      if (mounted && _search == search) {
        setState(() => _error = tr("搜索失败。请检查本地网络权限和网络连接。"));
      }
    } finally {
      if (mounted && _search == search) setState(() => _search = null);
    }
  }

  @override
  void dispose() {
    _search?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OsmiumPage(
    title: tr("局域网设备"),
    actions: [
      OsmiumButton(
        onPressed: _search == null
            ? _refresh
            : () {
                _search?.cancel();
                setState(() => _search = null);
              },
        child: Text(_search == null ? tr("搜索设备") : tr("取消")),
      ),
    ],
    children: [
      SettingsGroup(
        children: [
          SettingsRow(
            icon: CupertinoIcons.desktopcomputer,
            title: tr("添加与管理"),
            caption: tr(
              "搜索同一局域网中已开启局域网服务的 Osmium 设备。此 Mac 暂不支持离线配对和局域网托管。请使用设备 ID 发起协助。",
            ),
            trailing: OsmiumButton(
              secondary: true,
              onPressed: () =>
                  ShellScope.of(context).navigate(ShellDestination.connect),
              child: Text(tr("开始协助")),
            ),
          ),
        ],
      ),
      if (_search != null) const Center(child: CupertinoActivityIndicator()),
      if (_error != null) Text(_error!),
      if (_error == null &&
          _search == null &&
          (_results ?? widget.peers)?.isEmpty == true)
        EmptyState(icon: CupertinoIcons.wifi, title: tr("未发现局域网设备")),
      if (_search == null && _error == null)
        for (final peer in _results ?? widget.peers ?? const <LanPeer>[])
          if (widget.selected == null || widget.selected == peer.fingerprint)
            OsmiumCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Text(
                    peer.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(tr("{0}:{1} · 未配对", [peer.address, peer.port])),
                  Text(
                    tr("设备指纹  {0}", [peer.fingerprint]),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
    ],
  );
}
