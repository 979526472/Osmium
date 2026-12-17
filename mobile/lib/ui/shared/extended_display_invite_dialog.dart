import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/extended_display_spec.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/core/models/remote_session_profile.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/services/signaling/signaling_client.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';

const List<int> _extDisplayFpsOptions = [0, 60, 90, 120];

const List<ExtendedDisplayScalePreset> _extDisplayScaleOptions = [
  ExtendedDisplayScalePreset.native,
  ExtendedDisplayScalePreset.comfortable,
  ExtendedDisplayScalePreset.fhd1080p,
  ExtendedDisplayScalePreset.qhd1440p,
];

const List<ExtendedDisplayOrientation> _extDisplayOrientationOptions = [
  ExtendedDisplayOrientation.landscape,
  ExtendedDisplayOrientation.portrait,
  ExtendedDisplayOrientation.followDevice,
];

typedef _ExtendedDisplayDialogChoice = ({
  ExtendedDisplayResolution? custom,
  ExtendedDisplayScalePreset scalePreset,
  ExtendedDisplayOrientation orientation,
  int maxFps,
  bool viewOnly,
});

Future<SessionConnectRequest?> chooseExtendedDisplaySession(
  BuildContext context, {
  required AppController app,
  required PlatformBridge platformBridge,
  required String deviceId,
  required String deviceName,
  ExtendedDisplayInviteEvent? invite,
  bool reconnect = false,
}) async {
  final metrics = await platformBridge.getDisplayMetrics();
  final native = await RemoteSessionController.resolveNativeExtendedDisplaySpec(
    platformBridge,
    metrics: metrics,
  );
  if (!context.mounted) return null;

  var resolvedSpec = resolveExtendedDisplaySpec(
    metrics: metrics,
    scalePreset: app.settings.extendedDisplayScalePreset,
    orientation: app.settings.extendedDisplayOrientation,
    maxFps: app.settings.extendedDisplayMaxFps,
  );
  final nativeSize = (width: native.width, height: native.height);
  var selection = (width: resolvedSpec.width, height: resolvedSpec.height);
  var portrait = resolvedSpec.isPortrait;

  final profile = app.sessionProfileFor(deviceId);
  final choice = await showMiuixModalDialog<_ExtendedDisplayDialogChoice>(
    context: context,
    title: context.l10n.extendedDisplayResolution,
    summary: invite == null
        ? deviceName
        : context.l10n.extendedDisplayConfigureInvite(deviceName),
    barrierDismissible: invite == null,
    canPop: invite == null,
    contentBuilder: (_) => _ExtendedDisplayResolutionForm(
      native: nativeSize,
      metrics: metrics,
      initialSettings: app.settings,
      custom: profile.extendedDisplaySize,
      confirmLabel: reconnect
          ? context.l10n.extendedDisplayApplyAndReconnect
          : context.l10n.useAsExtendedDisplay,
      cancelLabel: invite == null
          ? context.l10n.actionCancel
          : context.l10n.decline,
    ),
  );
  if (!context.mounted || choice == null) return null;

  await app.updateSettings(
    app.settings.copyWith(
      extendedDisplayScalePreset: choice.scalePreset,
      extendedDisplayOrientation: choice.orientation,
      extendedDisplayMaxFps: choice.maxFps,
      extendedDisplayViewOnly: choice.viewOnly,
    ),
  );
  if (!context.mounted) return null;

  if (profile.extendedDisplaySize != choice.custom) {
    profile.extendedDisplaySize = choice.custom;
    await app.saveSessionProfile(deviceId, profile);
  }

  resolvedSpec = resolveExtendedDisplaySpec(
    metrics: metrics,
    scalePreset: choice.scalePreset,
    orientation: choice.orientation,
    maxFps: choice.maxFps,
  );
  if (choice.custom != null) {
    selection = choice.custom!;
    portrait = selection.height > selection.width;
  } else {
    selection = (width: resolvedSpec.width, height: resolvedSpec.height);
    portrait = resolvedSpec.isPortrait;
  }


  var physW = resolvedSpec.physicalWidthMm;
  var physH = resolvedSpec.physicalHeightMm;
  if (portrait != resolvedSpec.isPortrait && physW > 0 && physH > 0) {
    final swap = physW;
    physW = physH;
    physH = swap;
  }

  return SessionConnectRequest(
    targetDeviceId: deviceId,
    targetDeviceName: deviceName,
    sameAccount: true,
    extendedDisplay: true,
    extendedDisplayWidth: selection.width,
    extendedDisplayHeight: selection.height,
    extendedDisplayRefreshRate: resolvedSpec.refreshRate,
    extendedDisplayInviteId: invite?.inviteId ?? '',
    extendedDisplayPhysicalWidthMm: physW.clamp(0, 1500),
    extendedDisplayPhysicalHeightMm: physH.clamp(0, 1000),
    extendedDisplayPortrait: portrait,
  );
}

class _ExtendedDisplayResolutionForm extends StatefulWidget {
  const _ExtendedDisplayResolutionForm({
    required this.native,
    required this.metrics,
    required this.initialSettings,
    required this.custom,
    required this.confirmLabel,
    required this.cancelLabel,
  });

  final ExtendedDisplayResolution native;
  final NativeDisplayMetrics? metrics;
  final OsmiumSettings initialSettings;
  final ExtendedDisplayResolution? custom;
  final String confirmLabel;
  final String cancelLabel;

  @override
  State<_ExtendedDisplayResolutionForm> createState() =>
      _ExtendedDisplayResolutionFormState();
}

class _ExtendedDisplayResolutionFormState
    extends State<_ExtendedDisplayResolutionForm> {
  late bool _custom = widget.custom != null;
  late ExtendedDisplayScalePreset _scalePreset =
      widget.initialSettings.extendedDisplayScalePreset;
  late ExtendedDisplayOrientation _orientation =
      widget.initialSettings.extendedDisplayOrientation;
  late int _maxFps = widget.initialSettings.extendedDisplayMaxFps;
  late bool _viewOnly = widget.initialSettings.extendedDisplayViewOnly;
  late final _width = TextEditingController(
    text: '${widget.custom?.width ?? widget.native.width}',
  );
  late final _height = TextEditingController(
    text: '${widget.custom?.height ?? widget.native.height}',
  );
  bool _invalid = false;

  @override
  void dispose() {
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  ResolvedExtendedDisplaySpec get _previewSpec => resolveExtendedDisplaySpec(
    metrics: widget.metrics,
    scalePreset: _scalePreset,
    orientation: _orientation,
    maxFps: _maxFps,
  );

  String _scaleLabel(AppLocalizations l10n, ExtendedDisplayScalePreset preset) =>
      switch (preset) {
        ExtendedDisplayScalePreset.native => l10n.extDisplayPresetNative,
        ExtendedDisplayScalePreset.comfortable =>
          l10n.extDisplayPresetComfortable,
        ExtendedDisplayScalePreset.fhd1080p => l10n.extDisplayPreset1080p,
        ExtendedDisplayScalePreset.qhd1440p => l10n.extDisplayPreset1440p,
      };

  String _orientationLabel(
    AppLocalizations l10n,
    ExtendedDisplayOrientation value,
  ) => switch (value) {
    ExtendedDisplayOrientation.landscape => l10n.landscape,
    ExtendedDisplayOrientation.portrait => l10n.portrait,
    ExtendedDisplayOrientation.followDevice => l10n.extDisplayOrientationFollow,
  };

  void _confirm() {
    final size = _custom
        ? extendedDisplayResolution(
            int.tryParse(_width.text.trim(), radix: 10),
            int.tryParse(_height.text.trim(), radix: 10),
          )
        : null;
    if (_custom && size == null) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop((
      custom: size,
      scalePreset: _scalePreset,
      orientation: _orientation,
      maxFps: _maxFps,
      viewOnly: _viewOnly,
    ));
  }

  Widget _buildOptionSection<T>({
    required String label,
    required List<T> options,
    required T selected,
    required String Function(T) labelOf,
    required ValueChanged<T> onSelected,
  }) {
    final colors = MiuixTheme.of(context).colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final opt in options)
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onSelected(opt),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: opt == selected
                          ? colors.primary.withValues(alpha: 0.16)
                          : colors.surfaceContainer,
                      border: Border.all(
                        color: opt == selected
                            ? colors.primary
                            : colors.onSurfaceSecondary.withValues(alpha: 0.28),
                      ),
                    ),
                    child: Text(
                      labelOf(opt),
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 12.5,
                        fontWeight: opt == selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: opt == selected
                            ? colors.primary
                            : colors.onSurface,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = MiuixTheme.of(context).colors;
    final preview = _previewSpec;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(l10n.extendedDisplayCustomResolution)),
            MiuixSwitch(
              value: _custom,
              onChanged: (value) {
                FocusScope.of(context).unfocus();
                setState(() {
                  _custom = value;
                  _invalid = false;
                });
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_custom)
          Row(
            children: [
              Expanded(
                child: OsmiumTextField(
                  controller: _width,
                  label: l10n.extendedDisplayWidth,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OsmiumTextField(
                  controller: _height,
                  label: l10n.extendedDisplayHeight,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                ),
              ),
            ],
          )
        else ...[
          _buildOptionSection<ExtendedDisplayScalePreset>(
            label: l10n.extDisplayScaleLabel,
            options: _extDisplayScaleOptions,
            selected: _scalePreset,
            labelOf: (p) => _scaleLabel(l10n, p),
            onSelected: (p) => setState(() => _scalePreset = p),
          ),
          _buildOptionSection<int>(
            label: l10n.extDisplayRefreshCapLabel,
            options: _extDisplayFpsOptions,
            selected: _maxFps,
            labelOf: (fps) =>
                fps == 0 ? l10n.extDisplayRefreshAuto : '${fps}Hz',
            onSelected: (fps) => setState(() => _maxFps = fps),
          ),
          _buildOptionSection<ExtendedDisplayOrientation>(
            label: l10n.extDisplayOrientationLabel,
            options: _extDisplayOrientationOptions,
            selected: _orientation,
            labelOf: (o) => _orientationLabel(l10n, o),
            onSelected: (o) => setState(() => _orientation = o),
          ),
          Text(
            '${l10n.extDisplaySpecSummary}: ${preview.width} × ${preview.height} @ ${preview.refreshRate}Hz',
            style: OsmiumTheme.monoStyle(
              fontSize: 12,
              color: colors.onSurfaceSecondary,
            ),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.extDisplayPureDisplayMode,
                style: const TextStyle(fontSize: 13),
              ),
            ),
            MiuixSwitch(
              value: _viewOnly,
              onChanged: (value) => setState(() => _viewOnly = value),
            ),
          ],
        ),
        if (_invalid) ...[
          const SizedBox(height: 8),
          Text(
            l10n.extendedDisplayInvalidResolution,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: MiuixTextButton(
                widget.cancelLabel,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MiuixTextButton(
                widget.confirmLabel,
                onPressed: _confirm,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
