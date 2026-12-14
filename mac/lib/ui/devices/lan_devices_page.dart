import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_network/lan_client.dart';
import 'package:osmium_network/lan_network.dart';

import '../../services/network/lan_host_service.dart';
import '../../services/network/lan_media.dart';
import '../../services/session/remote_session_controller.dart';
import '../shell/shell_scope.dart';
import '../theme/osmium_mac_theme.dart';
import '../theme/osmium_typography.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';

Future<bool> showLanPairing(
  BuildContext context,
  String name,
  String address,
  String code,
  Future<void> closed, {
  required bool incoming,
}) async {
  return showSessionAlert(
    context: context,
    dismissOn: closed,
    builder: (ctx) => MacosAlertDialog(
      appIcon: const Image(image: AssetImage('assets/images/osmium_logo.png'), width: 48, height: 48),
      title: OsmiumText(incoming ? '收到局域网配对请求' : '等待电脑确认配对'),
      message: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          OsmiumText(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
          OsmiumText(address, style: TextStyle(color: OsmiumMacTheme.secondaryText(ctx))),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: OsmiumText(
              code,
              style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w600, letterSpacing: 2),
            ),
          ),
          OsmiumText(
            incoming ? '配对后，此设备可通过局域网访问本机。仅当主控端显示相同的配对码时才允许。' : '请在被控电脑上核对配对码并允许。配对码不一致时请取消。',
            textAlign: TextAlign.center,
          ),
        ],
      ),
      primaryButton: PushButton(
        controlSize: ControlSize.large,
        onPressed: () => Navigator.of(ctx).pop(incoming),
        child: OsmiumText(incoming ? '配对码一致，允许配对' : '取消配对'),
      ),
      secondaryButton: incoming
          ? PushButton(
              controlSize: ControlSize.large,
              secondary: true,
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const OsmiumText('拒绝'),
            )
          : null,
    ),
  );
}

class LanDevicesPage extends StatefulWidget {
  const LanDevicesPage({super.key, required this.service, required this.localName});
  final LanHostService service;
  final String localName;

  @override
  State<LanDevicesPage> createState() => _LanDevicesPageState();
}

class _LanDevicesPageState extends State<LanDevicesPage> {
  final _client = LanClient.instance;
  final _address = TextEditingController();
  final _port = TextEditingController(text: LanNetwork.port.toString());
  Map<String, LanPeer> _paired = {}, _found = {};
  Timer? _timer;
  bool _busy = false, _scanning = false;
  int _scan = 0;
  String? _error;
  LanPeer? _manual;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _address.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_scanning || _busy) return;
    final id = ++_scan;
    setState(() => _scanning = true);
    try {
      final paired = await _client.savedHosts();
      if (!mounted || _scan != id) return;
      setState(() => _paired = paired);
      final peers = await LanNetwork.discover();
      if (!mounted || _scan != id) return;
      final found = {for (final peer in peers) peer.fingerprint: peer};
      final manual = _manual;
      if (manual != null && !found.containsKey(manual.fingerprint)) {
        try {
          final refreshed = await _client.probe(manual.address, manual.port, pin: manual.fingerprint);
          if (found.length >= LanNetwork.limit) found.remove(found.keys.last);
          found[manual.fingerprint] = refreshed;
        } catch (_) {
          if (mounted && _scan == id) _manual = null;
        }
      }
      if (!mounted || _scan != id) return;
      setState(() {
        _error = null;
        _found = found;
      });
    } catch (error) {
      if (mounted && _scan == id) {
        setState(() {
          _error = lanErrorText(error);
          _found = {};
        });
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _perform(Future<void> Function() operation) async {
    if (_busy) return;
    _scan++;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } catch (error) {
      if (mounted) OsmiumToast.show(context, lanErrorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _probe() => _perform(() async {
    final peer = await _client.probe(_address.text.trim(), int.tryParse(_port.text) ?? 0);
    if (!mounted) return;
    _manual = peer;
    _found.remove(peer.fingerprint);
    _found = Map.fromEntries({peer.fingerprint: peer, ..._found}.entries.take(LanNetwork.limit));
    _address.clear();
  });

  Future<void> _pair(LanPeer peer) => _perform(() async {
    final paired = await _client.pair(peer, widget.localName, (name, code, closed) async {
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      await showLanPairing(context, name, peer.endpoint, code, closed, incoming: false);
    });
    if (!mounted) return;
    _paired[paired.fingerprint] = paired;
    _found[paired.fingerprint] = paired;
    OsmiumToast.show(context, '配对成功');
  });

  Future<void> _forget(String name, Future<void> Function() remove) => _perform(() async {
    if (await showOsmiumConfirm(
          context,
          title: '移除「$name」？',
          message: '下次连接需要重新配对。',
          confirmLabel: '移除',
          destructive: true,
        ) &&
        mounted) {
      await remove();
    }
  });

  Widget _device(String name, String subtitle, List<Widget> actions) {
    return Row(
      children: [
        const MacosIcon(CupertinoIcons.desktopcomputer, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OsmiumText(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              OsmiumText(
                subtitle,
                style: TextStyle(fontSize: 12, color: OsmiumMacTheme.secondaryText(context)),
              ),
            ],
          ),
        ),
        ...actions,
      ],
    );
  }

  Widget _peer(LanPeer peer) {
    final pin = peer.fingerprint;
    final saved = _paired[pin];
    final target = (_found[pin] ?? peer).withName(saved?.name ?? peer.name);
    final shell = ShellScope.of(context);
    final disabled = _busy || shell.sessionOpen || widget.service.host.streaming;
    final state = saved == null
        ? '未配对'
        : _found.containsKey(pin)
        ? '已配对'
        : '未发现，可尝试直连';
    return _device(target.name, '${target.endpoint} - $state', [
      if (saved != null)
        OsmiumButton(
          secondary: true,
          onPressed: disabled
              ? null
              : () => _forget(target.name, () async {
                  await _client.forget(saved);
                  _paired.remove(pin);
                }),
          child: const OsmiumText('取消配对'),
        ),
      const SizedBox(width: 8),
      OsmiumButton(
        onPressed: disabled
            ? null
            : () {
                if (saved == null) {
                  unawaited(_pair(target));
                } else {
                  shell.openSession(
                    SessionConnectRequest(
                      targetDeviceId: target.id,
                      targetDeviceName: target.name,
                      lanPeer: target,
                    ),
                  );
                }
              },
        child: OsmiumText(saved == null ? '配对' : '连接'),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    return ListenableBuilder(
      listenable: Listenable.merge([service, service.host]),
      builder: (context, _) {
        final devices = [
          ..._paired.values,
          ..._found.values.where((p) => !_paired.containsKey(p.fingerprint)),
        ];
        return OsmiumPage(
          title: '局域网设备',
          children: [
            OsmiumCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: OsmiumText('附近和已配对的电脑', style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      OsmiumButton(
                        secondary: true,
                        onPressed: _busy || _scanning ? null : _refresh,
                        child: OsmiumText(_scanning ? '正在探测' : '重新探测'),
                      ),
                    ],
                  ),
                  if (_error != null) OsmiumText(_error!),
                  if (devices.isEmpty && !_scanning && _error == null)
                    const OsmiumText('未发现电脑，请在对方电脑上开启局域网控制，或手动输入局域网地址。'),
                  for (final device in devices) _peer(device),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: OsmiumField(
                          controller: _address,
                          placeholder: '电脑的局域网IPv4地址',
                          inputFormatters: [LengthLimitingTextInputFormatter(15)],
                        ),
                      ),
                      SizedBox(
                        width: 90,
                        child: OsmiumField(
                          controller: _port,
                          placeholder: '端口',
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(5),
                          ],
                        ),
                      ),
                      OsmiumButton(
                        secondary: true,
                        onPressed: _busy ? null : _probe,
                        child: const OsmiumText('探测'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            OsmiumCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  SwitchRow(
                    title: '允许局域网设备控制本机',
                    caption: service.enabled && !service.host.enabled
                        ? '请先开启本机远程控制并完成系统授权。'
                        : '开启后，附近设备可请求配对。核对配对码并允许后才能连接。',
                    value: service.enabled,
                    onChanged: service.busy || service.host.streaming ? null : service.setEnabled,
                  ),
                  if (service.error != null) OsmiumText(service.error!),
                  if (service.controllers.isNotEmpty)
                    const OsmiumText('已授权的主控设备', style: TextStyle(fontWeight: FontWeight.w600)),
                  for (final entry in service.controllers.entries)
                    _device(entry.value, '仅允许控制本机', [
                      OsmiumButton(
                        secondary: true,
                        onPressed: _busy || service.busy || service.host.streaming
                            ? null
                            : () => _forget(entry.value, () => service.revoke(entry.key)),
                        child: const OsmiumText('撤销授权'),
                      ),
                    ]),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
