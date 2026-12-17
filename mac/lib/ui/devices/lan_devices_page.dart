import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_network/lan_client.dart';
import 'package:osmium_network/lan_network.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/strings.dart';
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
      title: OsmiumText(incoming ? context.l10n.lanIncoming : context.l10n.lanVerify),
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
            incoming ? context.l10n.lanIncomingHint : context.l10n.lanVerifyHint,
            textAlign: TextAlign.center,
          ),
        ],
      ),
      primaryButton: PushButton(
        controlSize: ControlSize.large,
        onPressed: () => Navigator.of(ctx).pop(incoming),
        child: OsmiumText(incoming ? context.l10n.lanAllow : context.l10n.lanReject),
      ),
      secondaryButton: incoming
          ? PushButton(
              controlSize: ControlSize.large,
              secondary: true,
              onPressed: () => Navigator.of(ctx).pop(false),
              child: OsmiumText(context.l10n.deny),
            )
          : null,
    ),
  );
}

class LanDevicesPage extends StatefulWidget {
  const LanDevicesPage({
    super.key,
    required this.service,
    required this.localName,
    this.selected,
    this.onResults,
    this.client,
    this.discover = LanNetwork.discover,
  });
  final LanHostService service;
  final String localName;
  final String? selected;
  final ValueChanged<List<LanPeer>>? onResults;
  final LanClient? client;
  final Future<List<LanPeer>> Function() discover;

  @override
  State<LanDevicesPage> createState() => _LanDevicesPageState();
}

class _LanDevicesPageState extends State<LanDevicesPage> {
  LanClient get _client => widget.client ?? LanClient.instance;
  final _address = TextEditingController();
  final _port = TextEditingController(text: LanNetwork.port.toString());
  Map<String, LanPeer> _paired = {}, _found = {};
  Timer? _timer;
  bool _busy = false, _scanning = false;
  int _scan = 0;
  Object? _error;
  LanPeer? _manual;
  final _probes = LanHostProbes();
  late final StreamSubscription<LanPeer> _unavailable;

  List<LanPeer> get _devices => [
    for (final saved in _paired.values) _found[saved.fingerprint]?.withName(saved.name) ?? saved,
    ..._found.values.where((p) => !_paired.containsKey(p.fingerprint)),
  ];

  @override
  void initState() {
    super.initState();
    _unavailable = LanClient.unavailableHosts.listen((peer) {
      if (!mounted || _found[peer.fingerprint]?.endpoint != peer.endpoint) return;
      _scan++;
      setState(() {
        _scanning = false;
        _found.remove(peer.fingerprint);
      });
      widget.onResults?.call(_devices);
    });
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_unavailable.cancel());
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
      final manual = _manual;
      final found = await _probes.scan(
        _client,
        discover: widget.discover,
        saved: paired.values,
        previous: _found,
        manual: manual,
        active: () => mounted && _scan == id,
        onFound: (peers) => setState(() {
          _found = Map.fromEntries({..._found, ...peers}.entries.take(LanNetwork.limit));
        }),
      );
      if (!mounted || _scan != id) return;
      if (manual != null && !found.containsKey(manual.fingerprint)) _manual = null;
      while (found.length > LanNetwork.limit) {
        found.remove(found.keys.firstWhere((key) => key != manual?.fingerprint && !paired.containsKey(key),
            orElse: () => found.keys.last));
      }
      setState(() {
        _error = null;
        _found = found;
      });
    } catch (error) {
      if (mounted && _scan == id) {
        setState(() {
          _error = error;
          _found = {};
        });
      }
    } finally {
      if (mounted && _scan == id) {
        setState(() => _scanning = false);
        widget.onResults?.call(_devices);
      }
    }
  }

  Future<void> _perform(Future<void> Function() operation) async {
    if (_busy) return;
    _scan++;
    setState(() {
      _busy = true;
      _scanning = false;
      _error = null;
    });
    try {
      await operation();
    } catch (error) {
      if (mounted) OsmiumToast.show(context, lanErrorText(error));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onResults?.call(_devices);
      }
    }
  }

  Future<void> _probe() => _perform(() async {
    final peer = await _client.probe(_address.text.trim(), int.tryParse(_port.text) ?? 0);
    if (!mounted) return;
    _manual = peer;
    _found.remove(peer.fingerprint);
    _found = Map.fromEntries({peer.fingerprint: peer, ..._found}.entries.take(LanNetwork.limit));
    _address.clear();
    if (widget.selected != null) ShellScope.of(context).navigate(ShellDestination.lan);
  });

  Future<void> _pair(LanPeer peer) => _perform(() async {
    final paired = await _client.pair(peer, widget.localName, (name, code, closed) async {
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      await showLanPairing(context, name, peer.endpoint, code, closed, incoming: false);
    });
    if (!mounted) return;
    _paired[paired.fingerprint] = paired;
    _found[paired.fingerprint] = paired;
    OsmiumToast.show(context, context.l10n.lanSuccess);
  });

  Future<void> _forget(String name, Future<void> Function() remove) => _perform(() async {
    if (await showOsmiumConfirm(
          context,
          title: context.l10n.removeItemPrompt(name),
          message: context.l10n.lanForgetHint,
          confirmLabel: context.l10n.actionRemove,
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

  Widget _peer(LanPeer target) {
    final pin = target.fingerprint;
    final saved = _paired[pin];
    final shell = ShellScope.of(context);
    final disabled = _busy || shell.sessionOpen || widget.service.host.streaming;
    final online = _found.containsKey(pin);
    final state = saved == null
        ? context.l10n.lanNotPaired
        : online
        ? context.l10n.lanSaved
        : context.l10n.offline;
    final subtitle = '${target.endpoint} - $state';
    return _device(
      target.name,
      widget.selected == pin ? '$subtitle\n${context.l10n.deviceFingerprint(pin)}' : subtitle,
      [
        if (saved != null)
          OsmiumButton(
            secondary: true,
            onPressed: disabled
                ? null
                : () => _forget(target.name, () async {
                    await _client.forget(saved);
                    _paired.remove(pin);
                  }),
            child: OsmiumText(context.l10n.lanReject),
          ),
        if (online) ...[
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
            child: OsmiumText(saved == null ? context.l10n.lanPair : context.l10n.connect),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    return ListenableBuilder(
      listenable: Listenable.merge([service, service.host]),
      builder: (context, _) {
        final devices = _devices;
        return OsmiumPage(
          title: context.l10n.localNetworkDevices,
          children: [
            OsmiumCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: OsmiumText(
                          context.l10n.lanNearbyAndPaired,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      OsmiumButton(
                        secondary: true,
                        onPressed: _busy || _scanning ? null : _refresh,
                        child: OsmiumText(_scanning ? context.l10n.lanScanning : context.l10n.lanSearch),
                      ),
                    ],
                  ),
                  if (_error case final error?)
                    OsmiumText(error is LanError ? lanErrorText(error) : context.l10n.lanSearchFailed),
                  if (devices.isEmpty && !_scanning && _error == null) OsmiumText(context.l10n.lanNoPeers),
                  for (final device in devices)
                    if (widget.selected == null || widget.selected == device.fingerprint) _peer(device),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: OsmiumField(
                          controller: _address,
                          placeholder: context.l10n.lanAddress,
                          inputFormatters: [LengthLimitingTextInputFormatter(15)],
                        ),
                      ),
                      SizedBox(
                        width: 90,
                        child: OsmiumField(
                          controller: _port,
                          placeholder: context.l10n.lanPort,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(5),
                          ],
                        ),
                      ),
                      OsmiumButton(
                        secondary: true,
                        onPressed: _busy ? null : _probe,
                        child: OsmiumText(context.l10n.lanProbe),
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
                    title: context.l10n.lanAllowControl,
                    caption: service.enabled && !service.host.enabled
                        ? context.l10n.lanEnableHostFirst
                        : context.l10n.lanControlHint,
                    value: service.enabled,
                    onChanged: service.busy || service.host.streaming ? null : service.setEnabled,
                  ),
                  if (service.error != null) OsmiumText(service.error!),
                  if (service.canShowPairingCode) _PhonePairingCode(service: service),
                  if (service.controllers.isNotEmpty)
                    OsmiumText(
                      context.l10n.lanAuthorized,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  for (final entry in service.controllers.entries)
                    _device(entry.value, context.l10n.lanHostOnly, [
                      OsmiumButton(
                        secondary: true,
                        onPressed: _busy || service.busy || service.host.streaming
                            ? null
                            : () => _forget(entry.value, () => service.revoke(entry.key)),
                        child: OsmiumText(context.l10n.lanRevoke),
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

class _PhonePairingCode extends StatefulWidget {
  const _PhonePairingCode({required this.service});
  final LanHostService service;

  @override
  State<_PhonePairingCode> createState() => _PhonePairingCodeState();
}

class _PhonePairingCodeState extends State<_PhonePairingCode> {
  bool _expanded = false;

  @override
  void dispose() {
    if (_expanded) widget.service.hidePairingCode();
    super.dispose();
  }

  void _toggle() {
    if (_expanded) widget.service.hidePairingCode();
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final code = _expanded ? widget.service.pairingCode : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        OsmiumButton(
          secondary: true,
          onPressed: _toggle,
          child: OsmiumText(_expanded ? context.l10n.lanHidePairingQr : context.l10n.lanShowPairingQr),
        ),
        if (_expanded) ...[
          if (code != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: QrImageView(
                data: code,
                size: 236,
                backgroundColor: CupertinoColors.white,
                padding: const EdgeInsets.all(20),
                errorCorrectionLevel: QrErrorCorrectLevel.M,
              ),
            ),
          OsmiumText(code == null ? context.l10n.lanPairingQrNoNetwork : context.l10n.lanPairingQrHint),
        ],
      ],
    );
  }
}
