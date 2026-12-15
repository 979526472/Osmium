import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/network/lan_client.dart';
import 'package:osmium_network/lan_network.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/ui/auth/qr_scanner_page.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/shared/session_launcher.dart';

class LanDevicesEntry extends StatelessWidget {
  const LanDevicesEntry({
    super.key,
    required this.localName,
    required this.onConnect,
  });

  final String localName;
  final SessionLauncher onConnect;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return MobileCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              LanDevicesPage(localName: localName, onConnect: onConnect),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.lan_outlined, color: OsmiumColors.brand(dark), size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.lanDevices,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: OsmiumColors.textPrimary(dark),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  context.l10n.lanEntryHint,
                  style: TextStyle(
                    fontSize: 13,
                    color: OsmiumColors.textSecondary(dark),
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            color: OsmiumColors.textMuted(dark),
          ),
        ],
      ),
    );
  }
}

class LanDevicesPage extends StatefulWidget {
  const LanDevicesPage({
    super.key,
    required this.localName,
    required this.onConnect,
    this.initialCode,
  });
  final String localName;
  final SessionLauncher onConnect;
  final LanPairingCode? initialCode;

  static Future<void> openScanner(
    BuildContext context, {
    required String localName,
    required SessionLauncher onConnect,
  }) async {
    final code = await QrScannerPage.scan(context);
    if (!context.mounted || code == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LanDevicesPage(
          localName: localName,
          onConnect: onConnect,
          initialCode: code,
        ),
      ),
    );
  }

  @override
  State<LanDevicesPage> createState() => _LanDevicesPageState();
}

class _LanDevicesPageState extends State<LanDevicesPage>
    with WidgetsBindingObserver {
  final _address = TextEditingController();
  final _port = TextEditingController(text: LanNetwork.port.toString());
  final _client = LanClient.instance;
  final _seen = <String, LanPeer>{};
  LanPeer? _manual;
  Map<String, LanPeer> _paired = {};
  Timer? _timer;
  bool _scanning = false;
  bool _initialScan = true;
  bool _busy = false;
  int _scanId = 0;
  int _probeIndex = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final code = widget.initialCode;
      unawaited(code == null ? _scan() : _pairFromCode(code));
    });
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _scan());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.initialCode?.discard();
    _timer?.cancel();
    _address.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_scan());
  }

  bool get _visible =>
      mounted &&
      ModalRoute.isCurrentOf(context) == true &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> _scan() async {
    if (!_visible || _scanning || _busy) return;
    final id = ++_scanId;
    setState(() => _scanning = true);
    try {
      final paired = await _client.savedHosts();
      if (!_visible || id != _scanId) return;
      setState(() => _paired = paired);
      final peers = await LanNetwork.discover();
      if (!_visible || id != _scanId) return;
      final current = {for (final peer in peers) peer.fingerprint: peer};
      final missing = paired.values
          .where((peer) => !current.containsKey(peer.fingerprint))
          .toList();
      final pending = <LanPeer>[];
      final manual = _manual;
      if (manual != null &&
          !paired.containsKey(manual.fingerprint) &&
          !current.containsKey(manual.fingerprint)) {
        pending.add(manual);
      }
      for (var i = 0; i < 4 && i < missing.length; i++) {
        pending.add(missing[_probeIndex++ % missing.length]);
      }
      for (final saved in missing) {
        final last = _seen[saved.fingerprint];
        if (last != null && !pending.contains(saved)) {
          current[saved.fingerprint] = last;
        }
      }
      await Future.wait(
        pending.map((saved) async {
          try {
            final peer = await _client.probe(
              saved.address,
              saved.port,
              pin: saved.fingerprint,
            );
            current[peer.fingerprint] = peer;
          } catch (_) {
            return;
          }
        }),
      );
      if (!_visible || id != _scanId) return;
      setState(() {
        _error = null;
        if (manual != null && !current.containsKey(manual.fingerprint)) {
          _manual = null;
        }
        _replaceVisible(current);
      });
    } catch (error) {
      if (mounted && id == _scanId) {
        setState(() {
          _seen.clear();
          _error = lanErrorText(error);
        });
      }
    } finally {
      if (mounted && id == _scanId) {
        setState(() {
          _scanning = false;
          _initialScan = false;
        });
      }
    }
  }

  void _replaceVisible(Map<String, LanPeer> current) {
    final manual = current[_manual?.fingerprint];
    _seen.clear();
    if (manual != null) _seen[manual.fingerprint] = manual;
    var remaining = LanNetwork.limit - _seen.length;
    for (final entry in current.entries) {
      if (_seen.containsKey(entry.key)) continue;
      if (!_paired.containsKey(entry.key)) {
        if (remaining == 0) continue;
        remaining--;
      }
      _seen[entry.key] = entry.value;
    }
  }

  Future<void> _perform(Future<void> Function() operation) async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _scanId++;
    setState(() {
      _busy = true;
      _scanning = false;
      _initialScan = false;
      _error = null;
    });
    try {
      await operation();
    } catch (error) {
      if (mounted) showMiuixToast(context, lanErrorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _probe() => _perform(() async {
    final peer = await _client.probe(
      _address.text.trim(),
      int.tryParse(_port.text.trim()) ?? 0,
    );
    if (!mounted) return;
    if (!_paired.containsKey(peer.fingerprint)) _manual = peer;
    _replaceVisible({..._seen, peer.fingerprint: peer});
    _address.clear();
  });

  Future<void> _showPairingCode(
    String name,
    String code,
    Future<void> cancelled,
  ) async {
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    final text = context.l10n;
    ModalRoute<dynamic>? prompt;
    var expired = false;
    unawaited(
      cancelled.then((_) {
        expired = true;
        final route = prompt;
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
      }),
    );
    await showMiuixModalDialog<void>(
      context: context,
      title: text.lanVerify,
      summary: name,
      barrierDismissible: false,
      contentBuilder: (ctx) {
        prompt = ModalRoute.of(ctx);
        if (expired) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (ctx.mounted && ModalRoute.isCurrentOf(ctx) == true) Navigator.of(ctx).pop();
          });
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              code,
              style: const TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w700,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 10),
            Text(text.lanVerifyHint, textAlign: TextAlign.center),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: MiuixTextButton(
                text.lanReject,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        );
      },
    );
    prompt = null;
  }

  Future<void> _scanCode() async {
    if (_busy) return;
    final code = await QrScannerPage.scan(context, lanOnly: true);
    if (!mounted || code == null) return;
    await _pairFromCode(code);
  }

  Future<void> _pairFromCode(LanPairingCode code) => _perform(() async {
    final saved = await _client.savedHosts();
    if (!mounted) return;
    setState(() => _paired = saved);
    if (code.hasCredential) {
      final paired = await _client.pairWithCode(code, widget.localName, active: () => _visible);
      _recordPairing(paired);
      return;
    }
    final peer = await _client.probePairingCode(code);
    if (!_visible) return;
    final known = saved[peer.fingerprint];
    if (known != null) {
      await _client.rememberAddress(peer);
      if (!mounted) return;
      _paired[peer.fingerprint] = peer.withName(known.name);
      _seen[peer.fingerprint] = peer;
      showMiuixToast(context, context.l10n.lanAlreadyPaired);
      return;
    }
    _manual = peer;
    _replaceVisible({..._seen, peer.fingerprint: peer});
    await _pair(peer);
  });

  Future<void> _pair(LanPeer peer) async {
    final paired = await _client.pair(peer, widget.localName, _showPairingCode);
    _recordPairing(paired);
  }

  void _recordPairing(LanPeer paired) {
    if (!mounted) return;
    _paired[paired.fingerprint] = paired;
    _seen[paired.fingerprint] = paired;
    if (_manual?.fingerprint == paired.fingerprint) _manual = null;
    showMiuixToast(context, context.l10n.lanPairSuccess);
  }

  Future<void> _forget(LanPeer peer) => _perform(() async {
    final text = context.l10n;
    if (!await showMiuixConfirmDialog(
          context: context,
          title: text.lanForget,
          message: text.lanForgetHint,
          confirmLabel: text.lanForget,
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    await _client.forget(peer);
    _paired.remove(peer.fingerprint);
    _replaceVisible({..._seen});
  });

  Widget _row(LanPeer peer, bool paired) {
    final text = context.l10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final online = _seen.containsKey(peer.fingerprint);
    final current = (_seen[peer.fingerprint] ?? peer).withName(peer.name);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: MobileCard(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            Icon(
              Icons.desktop_windows_outlined,
              color: online
                  ? OsmiumColors.brand(dark)
                  : OsmiumColors.textMuted(dark),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    peer.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: online
                          ? OsmiumColors.textPrimary(dark)
                          : OsmiumColors.textMuted(dark),
                    ),
                  ),
                  Text(
                    online ? current.endpoint : text.lanOffline,
                    style: TextStyle(
                      fontSize: 12,
                      color: OsmiumColors.textSecondary(dark),
                    ),
                  ),
                ],
              ),
            ),
            if (online)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => paired
                          ? widget.onConnect(
                              SessionConnectRequest(
                                targetDeviceId: current.id,
                                targetDeviceName: current.name,
                                lanPeer: current,
                              ),
                            )
                          : _perform(() => _pair(current)),
                child: Text(paired ? text.lanControl : text.lanPair),
              ),
            if (paired)
              IconButton(
                tooltip: text.lanForget,
                onPressed: _busy ? null : () => _forget(peer),
                icon: const Icon(Icons.link_off_rounded, size: 20),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final nearby = _seen.values
        .where((peer) => !_paired.containsKey(peer.fingerprint))
        .toList();
    final muted = TextStyle(
      color: OsmiumColors.textSecondary(dark),
      fontSize: 14,
    );
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 10),
      child: Text(title, style: muted.copyWith(fontWeight: FontWeight.w600)),
    );
    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(dark),
      body: Column(
        children: [
          MobileTopBar(
            title: text.lanDevices,
            trailing: IconButton(
              tooltip: text.lanSearch,
              onPressed: _busy || _scanning ? null : _scan,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ),
          Expanded(
            child: MobilePullToRefresh(
              topInset: 0,
              onRefresh: _scan,
              child: ListView(
                physics: MobilePullToRefresh.physics,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  16,
                  10,
                  16,
                  24 + MediaQuery.paddingOf(context).bottom,
                ),
                children: [
                  MobileCard(
                    child: MobileListTile(
                      icon: Icons.qr_code_scanner_rounded,
                      title: text.lanScanPair,
                      subtitle: text.lanScanHint,
                      enabled: !_busy,
                      onTap: _busy ? null : _scanCode,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(text.lanIntro, style: muted),
                  SizedBox(
                    height: 15,
                    child: _busy || _scanning
                        ? const Align(
                            alignment: Alignment.bottomCenter,
                            child: MiuixLinearProgressIndicator(height: 3),
                          )
                        : null,
                  ),
                  if (_paired.isNotEmpty) ...[
                    heading(text.lanSaved),
                    for (final peer in _paired.values) _row(peer, true),
                  ],
                  if (nearby.isNotEmpty || _paired.isEmpty || _error != null)
                    heading(text.lanNearby),
                  if (!_busy && nearby.isEmpty && (_paired.isEmpty || _error != null))
                    MobileCard(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        _initialScan && _scanning
                            ? text.lanScanning
                            : _error ?? text.lanNoPeers,
                        style: muted,
                      ),
                    ),
                  for (final peer in nearby) _row(peer, false),
                  heading(text.lanManual),
                  MobileCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        OsmiumTextField(
                          controller: _address,
                          hintText: text.lanAddress,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OsmiumTextField(
                                controller: _port,
                                label: text.lanPort,
                                keyboardType: TextInputType.number,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (_) => _probe(),
                              ),
                            ),
                            const SizedBox(width: 12),
                            MiuixTextButton(
                              text.lanProbe,
                              onPressed: _busy ? null : _probe,
                              colors: MiuixButtonDefaults.buttonColorsPrimary(
                                context,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
