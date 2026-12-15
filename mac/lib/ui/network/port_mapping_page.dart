import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/strings.dart';
import '../widgets/glass_focus.dart';
import '../../core/models/port_rule.dart';
import '../../state/app_controller.dart';
import '../session/session_windows.dart';
import '../shell/shell_scope.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';

class PortMappingPage extends ConsumerStatefulWidget {
  const PortMappingPage({super.key, required this.windows});
  final SessionWindows? windows;
  @override
  ConsumerState<PortMappingPage> createState() => _PortMappingPageState();
}

class _PortMappingPageState extends ConsumerState<PortMappingPage> {
  String? _selected;
  Future<void> _edit(String device, [PortRule? old]) async {
    final rule = await showCupertinoDialog<PortRule>(
      context: context,
      builder: (_) => _Editor(device, old),
    );
    if (!mounted || rule == null) return;
    final app = ref.read(appControllerProvider);
    if (old != null) widget.windows?.toggle(old, false);
    await app.updateSettings(
      app.settings.copyWith(
        portRules: [
          ...app.settings.portRules.where((r) => r.key != old?.key),
          rule,
        ],
      ),
    );
    if (old == null && mounted) widget.windows?.toggle(rule, true);
  }

  Future<void> _delete(PortRule rule) async {
    if (!await showOsmiumConfirm(
          context,
          title: appStrings.deleteItemPrompt(rule.name),
          confirmLabel: appStrings.actionDelete,
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    final app = ref.read(appControllerProvider);
    widget.windows?.toggle(rule, false);
    await app.updateSettings(
      app.settings.copyWith(
        portRules: app.settings.portRules
            .where((r) => r.key != rule.key)
            .toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rules = ref.watch(appControllerProvider).settings.portRules;
    final windows = widget.windows;
    return ListenableBuilder(
      listenable: Listenable.merge([windows?.mappingChanges]),
      builder: (context, _) {
        final devices = {
          for (final rule in rules) rule.device: rule.device,
          ...?windows?.devices,
        };
        final device = devices.containsKey(_selected)
            ? _selected
            : devices.keys.firstOrNull;
        final route = device == null ? null : windows?.route(device);
        final visible = rules.where((r) => r.device == device);
        return OsmiumPage(
          title: context.l10n.portMapping,
          children: [
            Row(
              spacing: 10,
              children: [
                Expanded(
                  child: devices.isEmpty
                      ? Text(context.l10n.connectToADeviceToEnableMappings)
                      : OsmiumDropdown<String>(
                          value: device,
                          options: devices,
                          onChanged: (v) => setState(() => _selected = v),
                        ),
                ),
                if (route == null)
                  OsmiumButton(
                    secondary: true,
                    onPressed: () =>
                        ShellScope.of(context)
                            .navigate(ShellDestination.connect),
                    child: Text(context.l10n.connectDevice),
                  ),
                OsmiumButton(
                  onPressed: device == null ? null : () => _edit(device),
                  child: Text(context.l10n.addRule),
                ),
              ],
            ),
            if (device != null)
              Text(
                route == null
                    ? context.l10n.portMappingRequirements
                    : context.l10n.sessionConnected(route),
              ),
            if (visible.isEmpty)
              OsmiumCard(
                child: Text(
                  device == null
                      ? context.l10n.connectADeviceToAddAMapping
                      : context.l10n.thisDeviceHasNoMappings,
                ),
              )
            else
              SettingsGroup(
                children: [
                  for (final rule in visible)
                    Builder(
                      builder: (context) {
                        final status =
                            windows?.status(rule) ?? context.l10n.offLabel;
                        final statusLabel = switch (status) {
                          '已启用' => context.l10n.portEnabled,
                          '等待确认' => context.l10n.portPending,
                          _ => status,
                        };
                        final running = status == '已启用' || status == '等待确认';
                        return SettingsRow(
                          title: rule.name,
                          caption:
                              '127.0.0.1:${rule.local} → ${rule.address}:${rule.target}\n$statusLabel',
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 8,
                            children: [
                              OsmiumButton(
                                secondary: true,
                                onPressed: () => _edit(rule.device, rule),
                                child: Text(context.l10n.edit),
                              ),
                              OsmiumButton(
                                secondary: true,
                                onPressed: () => _delete(rule),
                                child: Text(context.l10n.actionDelete),
                              ),
                              GlassFocus(
                                onActivate: route == null
                                    ? null
                                    : () => windows?.toggle(rule, !running),
                                child: Semantics(
                                  label: context.l10n.enableGamepadMapping(
                                    rule.name,
                                  ),
                                  child: OsmiumSwitch(
                                    value: running,
                                    onChanged: route == null
                                        ? null
                                        : (on) => windows?.toggle(rule, on),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor(this.device, this.old);
  final String device;
  final PortRule? old;
  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final fields = [
    TextEditingController(text: widget.old?.name),
    TextEditingController(text: widget.old?.local.toString()),
    TextEditingController(text: widget.old?.address ?? '127.0.0.1'),
    TextEditingController(text: widget.old?.target.toString()),
  ];
  String? error;
  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  void save() {
    final rule = PortRule(
      widget.device,
      fields[0].text.trim(),
      int.tryParse(fields[1].text) ?? 0,
      fields[2].text.trim(),
      int.tryParse(fields[3].text) ?? 0,
    );
    if (!rule.valid) {
      setState(() => error = appStrings.enterANameAValidHostAndPorts);
      return;
    }
    if (ref
        .read(appControllerProvider)
        .settings
        .portRules
        .any((r) => r.key != widget.old?.key && r.key == rule.key)) {
      setState(() => error = appStrings.portRuleAlreadyExists);
      return;
    }
    Navigator.pop(context, rule);
  }

  @override
  Widget build(BuildContext context) => OsmiumSheet(
    title: widget.old == null
        ? context.l10n.addMapping
        : context.l10n.editMapping,
    width: 420,
    actions: [
      OsmiumButton(
        secondary: true,
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.actionCancel),
      ),
      OsmiumButton(onPressed: save, child: Text(context.l10n.actionSave)),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        for (final (i, label) in [
          context.l10n.name,
          context.l10n.localPort,
          context.l10n.targetAddress,
          context.l10n.targetPort,
        ].indexed) ...[
          Text(label),
          OsmiumField(
            controller: fields[i],
            autofocus: i == 0,
            onSubmitted: (_) => save(),
          ),
        ],
        if (error != null) Text(error!),
      ],
    ),
  );
}
