import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';

typedef SuperScreenMode = ({int width, int height, int hz});

Future<SuperScreenMode?> showSuperScreenDialog(
  BuildContext context,
  HostSessionVirtualDisplayDto display,
) {
  final view = View.of(context);
  final w = view.physicalSize.width.toInt() & ~1;
  final h = view.physicalSize.height.toInt() & ~1;
  final rate = view.display.refreshRate;
  final hz = rate.isFinite && rate >= 30 ? rate.round().clamp(30, 240) : 60;
  final local = HostSessionVirtualDisplayDto.isValidMode(w, h, hz)
      ? (
          width: w,
          height: h,
          hz: hz.clamp(
            30,
            HostSessionVirtualDisplayDto.maxPixelsPerSecond ~/ (w * h),
          ),
        )
      : null;
  return showMiuixModalDialog<SuperScreenMode>(
    context: context,
    maxWidth: 460,
    title: display.exclusive
        ? context.l10n.superScreenAdjust
        : context.l10n.superScreenStart,
    summary: context.l10n.superScreenHint,
    contentBuilder: (_) => _SuperScreenForm(
      local: local,
      initial: display.exclusive
          ? (
              width: display.width,
              height: display.height,
              hz: display.refreshRate,
            )
          : local ?? (width: 1920, height: 1080, hz: 60),
    ),
  );
}

class _SuperScreenForm extends StatefulWidget {
  const _SuperScreenForm({required this.local, required this.initial});

  final SuperScreenMode? local;
  final SuperScreenMode initial;

  @override
  State<_SuperScreenForm> createState() => _SuperScreenFormState();
}

class _SuperScreenFormState extends State<_SuperScreenForm> {
  late final _width = TextEditingController(
    text: widget.initial.width.toString(),
  );
  late final _height = TextEditingController(
    text: widget.initial.height.toString(),
  );
  late final _rate = TextEditingController(text: widget.initial.hz.toString());
  bool _invalid = false;

  @override
  void dispose() {
    _width.dispose();
    _height.dispose();
    _rate.dispose();
    super.dispose();
  }

  void _submit() {
    final w = int.tryParse(_width.text.trim()) ?? 0;
    final h = int.tryParse(_height.text.trim()) ?? 0;
    final hz = int.tryParse(_rate.text.trim()) ?? 0;
    if (!HostSessionVirtualDisplayDto.isValidSuperMode(w, h, hz)) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.pop(context, (width: w, height: h, hz: hz));
  }

  Widget _preset(SuperScreenMode mode, [String? label]) {
    return MiuixTextButton(
      label ?? '${mode.height}p ${mode.hz} Hz',
      onPressed: () {
        _width.text = mode.width.toString();
        _height.text = mode.height.toString();
        _rate.text = mode.hz.toString();
        setState(() => _invalid = false);
      },
    );
  }

  Widget _field(TextEditingController controller, String label) => Expanded(
    child: OsmiumTextField(
      label: label,
      controller: controller,
      keyboardType: TextInputType.number,
      textInputAction: controller == _rate
          ? TextInputAction.done
          : TextInputAction.next,
      onSubmitted: controller == _rate ? (_) => _submit() : null,
      insideMargin: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              if (widget.local case final mode?)
                _preset(mode, text.superScreenLocal),
              _preset((width: 1920, height: 1080, hz: 60)),
              _preset((width: 1920, height: 1080, hz: 120)),
              _preset((width: 2560, height: 1440, hz: 180)),
              _preset((width: 3840, height: 2160, hz: 144)),
            ],
          ),
        ),
        Row(
          spacing: 8,
          children: [
            _field(_width, text.superScreenWidth),
            _field(_height, text.superScreenHeight),
            _field(_rate, text.superScreenHz),
          ],
        ),
        if (_invalid)
          MiuixText(
            text.superScreenInvalid,
            color: Theme.of(context).colorScheme.error,
          ),
        Row(
          spacing: 10,
          children: [
            Expanded(
              child: MiuixTextButton(
                text.actionCancel,
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Expanded(
              child: MiuixTextButton(
                text.confirm,
                onPressed: _submit,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
