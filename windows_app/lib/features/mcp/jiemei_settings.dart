import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'jiemei_skills.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'jiemei_controller.dart';
import 'jiemei_tools.dart';

Future<void> _copy(BuildContext context, String text, bool secret) async {
  String message;
  try {
    await Clipboard.setData(ClipboardData(text: text));
    message = secret ? '已复制含密钥的配置，仅粘贴到本机客户端设置。' : '已复制使用说明，可粘贴给 AI。';
  } catch (_) {
    message = '复制失败，请检查剪贴板。';
  }
  if (context.mounted) {
    DesktopNotice.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class JiemeiSettings extends StatelessWidget {
  const JiemeiSettings(this.controller, {super.key});
  final JiemeiController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        return Card(
            key: const ValueKey('jiemei-mcp'),
            margin: EdgeInsets.zero,
            child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('JIEMEI · MCP',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('启用本机 MCP'),
                          subtitle: Text(c.busy
                              ? '正在切换…'
                              : c.running
                                  ? (c.allowCreate ? '运行中 · 可复核建单' : '运行中 · 只读')
                                  : '已停止'),
                          value: c.enabled,
                          onChanged:
                              c.busy ? null : (v) => c.configure(enable: v)),
                      const Text('连接本机 AI 客户端，查询库存、订单、出库报表和工作台数据。关闭后旧配置失效。'),
                      if (c.error != null) ...[
                        Text(c.error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                        Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                                onPressed: c.busy ? null : () => c.configure(),
                                child: const Text('重试')))
                      ],
                      if (c.running) ...[
                        const Divider(height: 24),
                        SelectableText(c.url!),
                        Text(
                            c.lastHandshake == null
                                ? '等待客户端连接'
                                : '上次握手：${TimeOfDay.fromDateTime(c.lastHandshake!).format(context)}',
                            style: Theme.of(context).textTheme.bodySmall),
                        SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('允许截图建单'),
                            subtitle: const Text(
                                '截图识别会调用所选 AI 服务。保存前在本机复核，切换后请重新连接。'),
                            value: c.allowCreate,
                            onChanged: (v) => c.configure(create: v)),
                        const SizedBox(height: 8),
                        const Text(
                            '先复制配置到本机客户端的 MCP 设置并重新连接。配置含密钥，请勿发到聊天中。连接后可复制使用说明给 AI。'),
                        const SizedBox(height: 12),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          FilledButton.tonal(
                              onPressed: () =>
                                  _copy(context, c.jsonConfig, true),
                              child: const Text('复制 JSON')),
                          OutlinedButton(
                              onPressed: () =>
                                  _copy(context, c.codexConfig, true),
                              child: const Text('复制 Codex 配置')),
                          OutlinedButton(
                              onPressed: () => _copy(context, c.prompt, false),
                              child: const Text('复制给 AI')),
                          TextButton(
                              onPressed: () async {
                                final ok = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                            title: const Text('重置连接密钥？'),
                                            content: const Text(
                                                '原配置和未提交的 MCP 草稿将立即失效，请重新复制配置。'),
                                            actions: [
                                              TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(ctx, false),
                                                  child: const Text('取消')),
                                              FilledButton(
                                                  onPressed: () =>
                                                      Navigator.pop(ctx, true),
                                                  child: const Text('重置'))
                                            ]));
                                if (ok == true && context.mounted) {
                                  await c.configure(rotate: true);
                                }
                              },
                              child: const Text('重置密钥'))
                        ])
                      ]
                    ])));
      });
}

class JiemeiSkillSettings extends StatefulWidget {
  const JiemeiSkillSettings(this.controller, {super.key});
  final JiemeiController controller;
  @override
  State<JiemeiSkillSettings> createState() => _JiemeiSkillSettingsState();
}

class _JiemeiSkillSettingsState extends State<JiemeiSkillSettings> {
  JiemeiSkill? _expanded;
  bool _exporting = false;

  Future<void> _export() async {
    final c = widget.controller;
    setState(() => _exporting = true);
    try {
      final bytes = c.skills.archive(c.allowCreate);
      final path = await FilePicker.platform.saveFile(
          dialogTitle: '导出业务技能包',
          fileName: 'JIEMEI-skills.zip',
          type: FileType.custom,
          allowedExtensions: ['zip']);
      if (path == null || path.isEmpty) return;
      if (!path.toLowerCase().endsWith('.zip')) throw const FormatException();
      await File(path).writeAsBytes(bytes, flush: true);
      if (mounted) {
        DesktopNotice.of(context).showSnackBar(
            const SnackBar(content: Text('已导出技能包，解压后可查看各项 SKILL.md。')));
      }
    } catch (_) {
      if (mounted) {
        DesktopNotice.of(context).showSnackBar(
            const SnackBar(content: Text('导出失败，请选择可写入的 ZIP 文件。')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    return ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final available = c.skills.available(c.allowCreate);
          return Card(
              key: const ValueKey('jiemei-skills'),
              margin: EdgeInsets.zero,
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              Text('业务技能 · SKILLS',
                                  style: theme.textTheme.titleMedium),
                              OutlinedButton.icon(
                                  onPressed: available.isEmpty ||
                                          c.busy ||
                                          c.savingSkill ||
                                          _exporting
                                      ? null
                                      : _export,
                                  icon: const Icon(Icons.file_download_outlined,
                                      size: 18),
                                  label: Text(_exporting
                                      ? '导出中…'
                                      : '导出技能包（${available.length}）'))
                            ]),
                        const SizedBox(height: 8),
                        Text('点击技能查看步骤。开关只控制技能列表和导出，不改变工具权限。',
                            style: theme.textTheme.bodySmall),
                        if (!c.running)
                          Text('连接 AI 前请先启用上方的本机 MCP。',
                              style: theme.textTheme.bodySmall),
                        if (c.skillError != null)
                          Text(c.skillError!,
                              style: TextStyle(color: theme.colorScheme.error)),
                        const SizedBox(height: 12),
                        for (final skill in JiemeiSkill.values) ...[
                          const Divider(height: 1),
                          _row(c, skill, available.contains(skill))
                        ]
                      ])));
        });
  }

  Widget _row(JiemeiController c, JiemeiSkill skill, bool selected) {
    final expanded = _expanded == skill;
    final locked = skill == JiemeiSkill.create && !c.allowCreate;
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
            child: Semantics(
                expanded: expanded,
                button: true,
                child: InkWell(
                    onTap: () =>
                        setState(() => _expanded = expanded ? null : skill),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Row(children: [
                          Icon(expanded ? Icons.expand_less : Icons.expand_more,
                              size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text(skill.title,
                                    style: theme.textTheme.titleSmall),
                                Text(
                                    locked ? '需先开启「允许截图建单」' : skill.description,
                                    style: theme.textTheme.bodySmall)
                              ]))
                        ]))))),
        const SizedBox(width: 8),
        Semantics(
            label: '展示${skill.title}技能',
            child: Switch(
                key: ValueKey('skill-${skill.id}'),
                value: selected,
                onChanged: locked || c.busy || c.savingSkill
                    ? null
                    : (value) => c.toggleSkill(skill, value)))
      ]),
      if (expanded)
        Padding(
            padding: const EdgeInsets.only(left: 28, bottom: 12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SelectableText(skill.id, style: theme.textTheme.bodySmall),
                    TextButton.icon(
                        onPressed: selected
                            ? () => _copy(context, skill.instructions, false)
                            : null,
                        icon: const Icon(Icons.copy_outlined, size: 16),
                        label: const Text('复制技能指令'))
                  ]),
              const SizedBox(height: 4),
              SelectableText(skill.instructions,
                  style: theme.textTheme.bodyMedium)
            ]))
    ]);
  }
}

Future<bool> confirmJiemeiOrder(BuildContext context, Json draft,
    {Listenable? cancel}) async {
  if (ModalRoute.of(context)?.isCurrent != true) return false;
  final nav = Navigator.of(context);
  final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
              title: const Text('JIEMEI · 复核新订单'),
              scrollable: true,
              content: SizedBox(
                  width: 480,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('商家：${draft['merchantName']}'),
                        Text('运单号：${draft['waybillNo']}'),
                        Text('订单日期：${draft['orderDate']}'),
                        for (final row in draft['rows']) ...[
                          const Divider(height: 24),
                          Text("${row['productCode']} · ${row['productName']}"),
                          Text(
                              "批号：${row['actualBatch']} · ${row['dateBatch']}"),
                          Text(
                              "${row['boxes']} 箱（可用 ${row['availableBoxes']} 箱）")
                        ],
                        const Divider(height: 24),
                        Text("合计 ${draft['totalBoxes']} 箱",
                            style: Theme.of(ctx).textTheme.titleMedium),
                        const Text('仅创建未完成订单，占用库存，不执行出库。请与原图核对，90 秒未确认将取消。')
                      ])),
              actions: [
                TextButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('确认建单'))
              ]));
  void dismiss() {
    if (route.isActive) nav.removeRoute(route);
  }

  void onCancel() => scheduleMicrotask(dismiss);
  cancel?.addListener(onCancel);
  final timeout = Timer(const Duration(seconds: 90), dismiss);
  try {
    return await nav.push(route) ?? false;
  } finally {
    cancel?.removeListener(onCancel);
    timeout.cancel();
  }
}
