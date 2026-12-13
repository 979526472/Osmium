import 'package:flutter/material.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';

const _noteLimit = 160;
const _colors = <String?, (int, int)>{
  null: (0, 0),
  'blue': (0xFF0059A8, 0xFF82BFFF),
  'green': (0xFF17663C, 0xFF7CDAA0),
  'orange': (0xFF974509, 0xFFFFC183),
  'red': (0xFFA92932, 0xFFFF9DA4),
  'purple': (0xFF6943A5, 0xFFC6ADFF),
};

Color? deviceAnnotationTint(String? key, bool dark) {
  final colors = _colors[key];
  return key == null || colors == null
      ? null
      : Color(dark ? colors.$2 : colors.$1);
}

Future<void> editDeviceAnnotations(
  BuildContext context,
  AppController app,
  AccountDeviceDto device,
) async {
  final userId = app.account?.userId;
  await showMiuixModalSheet<void>(
    context: context,
    title: context.l10n.editDeviceAnnotations,
    builder: (_) => _DeviceAnnotationsEditor(
      device: device,
      save: (note, tag) async =>
          app.account?.userId == userId &&
          await app.updateDeviceAnnotations(device.deviceId, note, tag),
    ),
  );
}

class _DeviceAnnotationsEditor extends StatefulWidget {
  const _DeviceAnnotationsEditor({required this.device, required this.save});

  final AccountDeviceDto device;
  final Future<bool> Function(String, String?) save;

  @override
  State<_DeviceAnnotationsEditor> createState() =>
      _DeviceAnnotationsEditorState();
}

class _DeviceAnnotationsEditorState extends State<_DeviceAnnotationsEditor> {
  late final _note = TextEditingController(text: widget.device.note ?? '');
  late String? _tag = _colors.containsKey(widget.device.tagColor)
      ? widget.device.tagColor
      : null;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final note = _note.text.trim();
    if (note.runes.length > _noteLimit) {
      setState(() => _error = context.l10n.deviceNoteLimit(_noteLimit));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    bool saved = false;
    try {
      saved = await widget.save(note, _tag);
    } catch (_) {}
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = context.l10n.deviceAnnotationsSaveFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final dark = colorScheme.brightness == Brightness.dark;
    final names = <String?, String>{
      null: l10n.deviceTagNone,
      'blue': l10n.deviceTagBlue,
      'green': l10n.deviceTagGreen,
      'orange': l10n.deviceTagOrange,
      'red': l10n.deviceTagRed,
      'purple': l10n.deviceTagPurple,
    };
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          TextField(
            controller: _note,
            readOnly: _saving,
            minLines: 2,
            maxLines: 4,
            maxLength: _noteLimit,
            decoration: InputDecoration(labelText: l10n.deviceNote),
          ),
          Text(l10n.deviceTagColor),
          Wrap(
            spacing: 10,
            children: [
              for (final key in _colors.keys)
                Semantics(
                  button: true,
                  label: names[key],
                  selected: key == _tag,
                  child: GestureDetector(
                    onTap: _saving ? null : () => setState(() => _tag = key),
                    child: Container(
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          width: key == _tag ? 2 : 1,
                          color: key == _tag
                              ? colorScheme.onPrimaryContainer
                              : colorScheme.outline,
                        ),
                      ),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: deviceAnnotationTint(key, dark),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (_error != null)
            Text(_error!, style: TextStyle(color: colorScheme.error)),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
                child: Text(l10n.actionCancel),
              ),
              FilledButton(
                onPressed: _saving ? null : _submit,
                child: Text(l10n.actionSave),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
