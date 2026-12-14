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
        portRules: [...app.settings.portRules.where((r) => r != old), rule],
      ),
    );
    if (old == null && mounted) widget.windows?.toggle(rule, true);
  }

  Future<void> _delete(PortRule rule) async {
    if (!await showOsmiumConfirm(
          context,
          title: tr("删除「{0}」？", [rule.name]),
          confirmLabel: tr("删除"),
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    final app = ref.read(appControllerProvider);
    widget.windows?.toggle(rule, false);
    await app.updateSettings(
      app.settings.copyWith(
        portRules: app.settings.portRules.where((r) => r != rule).toList(),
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
          title: tr("端口映射"),
          children: [
            Row(
              spacing: 10,
              children: [
                Expanded(
                  child: devices.isEmpty
                      ? Text(tr("先连接设备，再启用映射。"))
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
                    child: Text(tr("开始协助")),
                  ),
                OsmiumButton(
                  onPressed: device == null ? null : () => _edit(device),
                  child: Text(tr("添加规则")),
                ),
              ],
            ),
            if (device != null)
              Text(
                route == null
                    ? tr("需要已加密、可控制的远程会话才能启用映射。")
                    : tr("已连接 · {0}", [route]),
              ),
            if (visible.isEmpty)
              OsmiumCard(
                child: Text(
                  device == null ? tr("连接设备后可添加端口映射规则。") : tr("这个设备还没有端口映射。"),
                ),
              )
            else
              SettingsGroup(
                children: [
                  for (final rule in visible)
                    Builder(
                      builder: (context) {
                        final status = windows?.status(rule) ?? tr("已关闭");
                        final running = status == '已启用' || status == '等待确认';
                        return SettingsRow(
                          title: rule.name,
                          caption:
                              '127.0.0.1:${rule.local} → ${rule.address}:${rule.target}\n${tr(status)}',
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 8,
                            children: [
                              OsmiumButton(
                                secondary: true,
                                onPressed: () => _edit(rule.device, rule),
                                child: Text(tr("编辑")),
                              ),
                              OsmiumButton(
                                secondary: true,
                                onPressed: () => _delete(rule),
                                child: Text(tr("删除")),
                              ),
                              GlassFocus(
                                onActivate: route == null
                                    ? null
                                    : () => windows?.toggle(rule, !running),
                                child: Semantics(
                                  label: tr("启用映射{0}", [rule.name]),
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
      setState(() => error = tr("填写名称、有效的目标地址和 1～65535 范围内的端口。"));
      return;
    }
    if (ref
        .read(appControllerProvider)
        .settings
        .portRules
        .any((r) => r != widget.old && r.key == rule.key)) {
      setState(() => error = tr("此设备已有使用该本地端口的规则。"));
      return;
    }
    Navigator.pop(context, rule);
  }

  @override
  Widget build(BuildContext context) => OsmiumSheet(
    title: widget.old == null ? tr("添加端口映射") : tr("编辑端口映射"),
    width: 420,
    actions: [
      OsmiumButton(
        secondary: true,
        onPressed: () => Navigator.pop(context),
        child: Text(tr("取消")),
      ),
      OsmiumButton(onPressed: save, child: Text(tr("保存"))),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        for (final (i, label) in [
          tr("名称"),
          tr("本地端口"),
          tr("目标地址"),
          tr("目标端口"),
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
