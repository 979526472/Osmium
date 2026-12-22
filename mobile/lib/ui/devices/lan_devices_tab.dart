part of 'devices_tab.dart';

class LanDevicesTab extends ConsumerStatefulWidget {
  const LanDevicesTab({
    super.key,
    required this.active,
    required this.bottomInset,
    required this.onConnect,
  });

  final bool active;
  final double bottomInset;
  final SessionLauncher onConnect;

  @override
  ConsumerState<LanDevicesTab> createState() => _LanDevicesTabState();
}

class _LanDevicesTabState extends ConsumerState<LanDevicesTab> {
  bool _gridMode = true;
  bool _onlineExpanded = true;
  bool _offlineExpanded = true;

  void _connect(LanPeer peer) {
    widget.onConnect(
      SessionConnectRequest(
        targetDeviceId: peer.id,
        targetDeviceName: peer.name,
        lanPeer: peer,
      ),
    );
  }

  Widget _group(
    List<LanPeer> peers,
    bool online,
    ValueChanged<LanPeer> forget, {
    bool checking = false,
  }) {
    return _DeviceGroup(
      key: ValueKey(online),
      label: online
          ? context.l10n.onlineDevices
          : checking
          ? context.l10n.lanSaved
          : context.l10n.offlineDevices,
      count: peers.length,
      expanded: online ? _onlineExpanded : _offlineExpanded,
      expandedBottomGap: 20,
      collapsedBottomGap: 8,
      onTap: () {
        OsmiumHaptics.selection();
        setState(() {
          if (online) {
            _onlineExpanded = !_onlineExpanded;
          } else {
            _offlineExpanded = !_offlineExpanded;
          }
        });
      },
      child: _AnimatedDeviceGroupLayout(
        devices: [
          for (final peer in peers)
            _DeviceCardData.lan(
              peer,
              online,
              online ? () => _connect(peer) : null,
              () => forget(peer),
            ),
        ],
        gridMode: _gridMode,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = ref.watch(
      appControllerProvider.select((app) => app.identity.deviceName),
    );
    return LanDevicesPage(
      active: widget.active,
      localName: name,
      onConnect: widget.onConnect,
      libraryBuilder:
          ({
            required online,
            required offline,
            required forget,
            required openSettings,
            required refresh,
            required error,
            required loading,
          }) {
            final text = context.l10n;
            final top = MediaQuery.paddingOf(context).top;
            final Widget results;
            if (online.isNotEmpty || offline.isNotEmpty) {
              results = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _FilterSection(
                    key: const ValueKey('online'),
                    child: online.isEmpty ? null : _group(online, true, forget),
                  ),
                  _FilterSection(
                    key: const ValueKey('offline'),
                    child: offline.isEmpty
                        ? null
                        : _group(offline, false, forget, checking: loading),
                  ),
                ],
              );
            } else if (loading) {
              results = _DeviceListSkeleton(gridMode: _gridMode);
            } else {
              results = MobileCard(
                child: MobileListTile(
                  icon: Icons.lan_outlined,
                  title: text.lanEmpty,
                  subtitle: text.lanScanSettings,
                  onTap: openSettings,
                ),
              );
            }
            return MobilePullToRefresh(
              topInset: top,
              onRefresh: refresh,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final pad = responsiveHorizontalPadding(constraints.maxWidth);
                  return ListView(
                    physics: MobilePullToRefresh.physics,
                    padding: EdgeInsets.fromLTRB(
                      pad,
                      top + 8,
                      pad,
                      widget.bottomInset + 24,
                    ),
                    children: [
                      MobilePageHeader(
                        title: text.lanDevices,
                        padding: const EdgeInsets.fromLTRB(0, 10, 0, 16),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ViewModeToggleButton(
                              gridMode: _gridMode,
                              onTap: () {
                                OsmiumHaptics.selection();
                                setState(() => _gridMode = !_gridMode);
                              },
                            ),
                            const SizedBox(width: 6),
                            IconButton(
                              tooltip: text.lanScanSettings,
                              onPressed: openSettings,
                              icon: const Icon(Icons.add_rounded),
                            ),
                          ],
                        ),
                      ),
                      _FilterSection(
                        key: const ValueKey('error'),
                        child: error == null
                            ? null
                            : Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Text(error),
                              ),
                      ),
                      _DeviceResultsTransition(child: results),
                    ],
                  );
                },
              ),
            );
          },
    );
  }
}
