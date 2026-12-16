import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/network/lan_client.dart';
import 'package:osmium_network/lan_network.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/qr_scanner_page.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/shared/session_launcher.dart';

final lanClientProvider = Provider((ref) => LanClient.instance);
final lanDiscoveryProvider = Provider((ref) => LanNetwork.discover);

class LanDevicesEntry extends ConsumerWidget {
  const LanDevicesEntry({
    super.key,
    required this.localName,
    required this.onConnect,
  });

  final String localName;
  final SessionLauncher onConnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final separate = ref.watch(
      appControllerProvider.select((app) => app.settings.showLanTab),
    );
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
                  separate
                      ? context.l10n.lanScanSettings
                      : context.l10n.lanDevices,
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

typedef LanLibraryBuilder = Widget Function({
  required List<LanPeer> online,
  required List<LanPeer> offline,
  required ValueChanged<LanPeer> forget,
  required VoidCallback openSettings,
  required Future<void> Function() refresh,
  required String? error,
  required bool loading,
});

class LanDevicesPage extends ConsumerStatefulWidget {
  const LanDevicesPage({
    super.key,
    required this.localName,
    required this.onConnect,
    this.initialCode,
    this.active = true,
    this.libraryBuilder,
  });
  final String localName;
  final SessionLauncher onConnect;
  final LanPairingCode? initialCode;
  final bool active;
  final LanLibraryBuilder? libraryBuilder;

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
  ConsumerState<LanDevicesPage> createState() => _LanDevicesPageState();
}

class _LanDevicesPageState extends ConsumerState<LanDevicesPage>
    with WidgetsBindingObserver {
  final _address = TextEditingController();
  final _port = TextEditingController(text: LanNetwork.port.toString());
  late final _client = ref.read(lanClientProvider);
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
    if (widget.active) _startScanning(widget.initialCode);
  }

  @override
  void didUpdateWidget(LanDevicesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    _stopScanning();
    if (widget.active) _startScanning(null);
  }

  void _stopScanning() {
    _timer?.cancel();
    _scanId++;
    _scanning = false;
  }

  void _startScanning(LanPairingCode? code) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active) return;
      unawaited(code == null ? _scan() : _pairFromCode(code));
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _scan());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.initialCode?.discard();
    _stopScanning();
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
      widget.active &&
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
      if (widget.libraryBuilder != null && paired.isEmpty) {
        _seen.clear();
        _error = null;
        return;
      }
      final peers = await ref.read(lanDiscoveryProvider)();
      if (!_visible || id != _scanId) return;
      final current = {for (final peer in peers) peer.fingerprint: peer};
      final checkSaved = widget.libraryBuilder != null || !_separate;
      final missing = checkSaved
          ? paired.values
                .where((peer) => !current.containsKey(peer.fingerprint))
                .toList()
          : const <LanPeer>[];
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
      if (pending.isNotEmpty) {
        setState(() {
          _error = null;
          _replaceVisible({..._seen, ...current});
        });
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
      if (_visible && id == _scanId) {
        setState(() {
          _seen.clear();
          _error = error == LanError.address
              ? context.l10n.lanUnavailable
              : lanErrorText(error);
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
    if (_paired[peer.fingerprint] case final known?) {
      await _client.rememberAddress(peer);
      if (!mounted) return;
      _paired[peer.fingerprint] = peer.withName(known.name);
      showMiuixToast(context, _pairedMessage);
    } else {
      _manual = peer;
    }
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
            if (ctx.mounted && ModalRoute.isCurrentOf(ctx) == true) {
              Navigator.of(ctx).pop();
            }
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
      final paired = await _client.pairWithCode(
        code,
        widget.localName,
        active: () => _visible,
      );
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
      showMiuixToast(context, _pairedMessage);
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

  bool get _separate => ref.read(appControllerProvider).settings.showLanTab;

  String get _pairedMessage =>
      _separate ? context.l10n.lanPairedTab : context.l10n.lanAlreadyPaired;

  void _recordPairing(LanPeer paired) {
    if (!mounted) return;
    _paired[paired.fingerprint] = paired;
    _seen[paired.fingerprint] = paired;
    if (_manual?.fingerprint == paired.fingerprint) _manual = null;
    showMiuixToast(
      context,
      _separate ? context.l10n.lanPairedTab : context.l10n.lanPairSuccess,
    );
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
                    online || _initialScan ? current.endpoint : text.lanOffline,
                    style: TextStyle(
                      fontSize: 12,
                      color: OsmiumColors.textSecondary(dark),
                    ),
                  ),
                ],
              ),
            ),
            if (online || paired)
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

  Future<void> _openSettings() async {
    if (_busy) return;
    _stopScanning();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LanDevicesPage(
          localName: widget.localName,
          onConnect: widget.onConnect,
        ),
      ),
    );
    if (mounted && widget.active) _startScanning(null);
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.libraryBuilder;
    if (library != null) {
      final online = <LanPeer>[];
      final offline = <LanPeer>[];
      for (final saved in _paired.values) {
        final current = _seen[saved.fingerprint];
        if (current == null) {
          offline.add(saved);
        } else {
          online.add(current.withName(saved.name));
        }
      }
      return library(
        online: online,
        offline: offline,
        forget: _forget,
        openSettings: _openSettings,
        refresh: _scan,
        error: _error,
        loading: _initialScan,
      );
    }
    final separate = ref.watch(
      appControllerProvider.select((app) => app.settings.showLanTab),
    );
    final text = context.l10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final nearby = _seen.values
        .where((peer) => !_paired.containsKey(peer.fingerprint))
        .toList();
    final showNearby =
        separate || nearby.isNotEmpty || _paired.isEmpty || _error != null;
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
            title: separate ? text.lanScanSettings : text.lanDevices,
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
                    child: Column(
                      children: [
                        MobileListTile(
                          icon: Icons.qr_code_scanner_rounded,
                          title: text.lanScanPair,
                          subtitle: text.lanScanHint,
                          enabled: !_busy,
                          onTap: _busy ? null : _scanCode,
                        ),
                        const MobileDivider(),
                        MobileOptionTile<bool>(
                          title: text.lanLayout,
                          options: const [true, false],
                          value: separate,
                          labelFor: (tab) =>
                              tab ? text.lanTabLayout : text.lanHomeLayout,
                          onSelected: (tab) {
                            final app = ref.read(appControllerProvider);
                            app.updateSettings(
                              app.settings.copyWith(showLanTab: tab),
                            );
                          },
                        ),
                      ],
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
                  if (!separate && _paired.isNotEmpty) ...[
                    heading(text.lanSaved),
                    for (final peer in _paired.values) _row(peer, true),
                  ],
                  if (showNearby) heading(text.lanNearby),
                  if (!_busy && nearby.isEmpty && showNearby)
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
