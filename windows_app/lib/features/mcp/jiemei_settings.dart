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

/// Both panes share the local viewport. Only the selected tab scrolls.
class AiSettingsColumns extends StatelessWidget {
  const AiSettingsColumns(
      {super.key, required this.leading, required this.detail});
  final Widget leading;
  final Widget? detail;
  // Compact: 248 (switches) + 16 + 416 (model / copy actions).
  // Enlarged text: reserve 320 + 16 + 524 before splitting.
  static bool fits(BuildContext context, double width) =>
      width >= (MediaQuery.textScalerOf(context).scale(16) > 18 ? 860 : 680);
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final wide = fits(context, box.maxWidth);
        return SingleChildScrollView(
            primary: false,
            child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 976 : 640),
                    child: Flex(
                        direction: wide ? Axis.horizontal : Axis.vertical,
                        crossAxisAlignment: wide
                            ? CrossAxisAlignment.start
                            : CrossAxisAlignment.stretch,
                        children: [
                          if (wide)
                            SizedBox(
                                width: (box.maxWidth - 432).clamp(248.0, 320.0),
                                child: leading)
                          else
                            leading,
                          if (detail != null) ...[
                            const SizedBox(width: 16, height: 12),
                            if (wide) Expanded(child: detail!) else detail!
                          ]
                        ]))));
      });
}

class AiSettingsPanel extends StatelessWidget {
  const AiSettingsPanel(this.title, this.children, {super.key});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
      margin: EdgeInsets.zero,
      child: Padding(
          padding: const EdgeInsets.all(18),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            ...children
          ])));
}

class JiemeiSettings extends StatelessWidget {
  const JiemeiSettings(this.controller, {super.key});
  final JiemeiController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final theme = Theme.of(context);
        final active = c.running && !c.busy;
        return AiSettingsColumns(
            leading: AiSettingsPanel('服务与权限', [
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用本机 MCP'),
                  subtitle: Text(c.busy
                      ? '正在切换…'
                      : c.running
                          ? '运行中'
                          : '已停止'),
                  value: c.enabled,
                  onChanged: c.busy ? null : (v) => c.configure(enable: v)),
              const Divider(),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许截图建单'),
                  subtitle: const Text('图片发给所选识别服务，保存订单前在本机复核。'),
                  value: c.allowCreate,
                  onChanged: active ? (v) => c.configure(create: v) : null),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('全库只读'),
                  subtitle: const Text('读取全部业务表，含考勤、工资和定位。'),
                  value: c.allowDatabase,
                  onChanged: active ? (v) => c.configure(database: v) : null),
              const SizedBox(height: 8),
              Text('更改权限后请重新连接。关闭服务后原配置失效。', style: theme.textTheme.bodySmall),
              if (c.error != null) ...[
                Text(c.error!,
                    style: TextStyle(color: theme.colorScheme.error)),
                TextButton(
                    onPressed: c.busy ? null : () => c.configure(),
                    child: const Text('重试'))
              ]
            ]),
            detail: AiSettingsPanel(
                '连接 JIEMEI',
                key: const ValueKey('jiemei-mcp'),
                [
                  if (!active)
                    Text(c.busy ? '正在更新连接…' : '启用本机 MCP 后，可自动生成客户端配置。')
                  else ...[
                    SelectableText(c.url!, style: theme.textTheme.bodyLarge),
                    const SizedBox(height: 4),
                    Text(
                        c.lastHandshake == null
                            ? '等待客户端连接'
                            : '上次握手：${TimeOfDay.fromDateTime(c.lastHandshake!).format(context)}',
                        style: theme.textTheme.bodySmall),
                    const Divider(height: 28),
                    Text('客户端配置', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 6),
                    const Text('复制一种配置，粘贴到本机 AI 客户端的 MCP 设置并连接。配置含密钥，请勿发到聊天中。'),
                    const SizedBox(height: 12),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton.tonal(
                          onPressed: () => _copy(context, c.jsonConfig, true),
                          child: const Text('复制 JSON')),
                      OutlinedButton(
                          onPressed: () => _copy(context, c.codexConfig, true),
                          child: const Text('复制 Codex 配置')),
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
                    ]),
                    const Divider(height: 28),
                    const Text('连接时自动发送已启用的技能。若客户端需要使用说明，可单独复制给 AI。'),
                    Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                            onPressed: () => _copy(context, c.prompt, false),
                            icon: const Icon(Icons.copy_outlined, size: 16),
                            label: const Text('复制给 AI')))
                  ]
                ]));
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
        builder: (context, _) => LayoutBuilder(builder: (context, box) {
              final wide = AiSettingsColumns.fits(context, box.maxWidth);
              final available = c.skills.available(c.allowCreate);
              final current = _expanded ?? (wide ? JiemeiSkill.daily : null);
              Widget detail(JiemeiSkill skill) => AiSettingsPanel(
                      '${skill.title} · 执行步骤',
                      key: const ValueKey('jiemei-skills'),
                      [
                        Text(skill.description,
                            style: theme.textTheme.bodyMedium),
                        const Divider(height: 24),
                        for (final (i, step) in skill.steps.indexed)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('${i + 1}.  ',
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                                color:
                                                    theme.colorScheme.primary)),
                                    Expanded(
                                        child: SelectableText(step,
                                            style: theme.textTheme.bodyMedium))
                                  ])),
                        Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            children: [
                              SelectableText(skill.id,
                                  style: theme.textTheme.bodySmall),
                              TextButton.icon(
                                  onPressed: available.contains(skill)
                                      ? () => _copy(
                                          context, skill.instructions, false)
                                      : null,
                                  icon:
                                      const Icon(Icons.copy_outlined, size: 16),
                                  label: const Text('复制技能指令'))
                            ])
                      ]);
              Widget row(JiemeiSkill skill) {
                final locked = skill == JiemeiSkill.create && !c.allowCreate;
                final selected = skill == current;
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Material(
                                color: selected
                                    ? theme.colorScheme.secondaryContainer
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                                child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () => setState(() => _expanded =
                                        selected && !wide ? null : skill),
                                    child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 10, horizontal: 8),
                                        child: Row(children: [
                                          Expanded(
                                              child: Text(skill.title,
                                                  style: theme
                                                      .textTheme.titleSmall
                                                      ?.copyWith(
                                                          color: selected
                                                              ? theme
                                                                  .colorScheme
                                                                  .onSecondaryContainer
                                                              : null))),
                                          Icon(
                                              locked
                                                  ? Icons.lock_outline
                                                  : wide
                                                      ? Icons.chevron_right
                                                      : selected
                                                          ? Icons.expand_less
                                                          : Icons.expand_more,
                                              size: 18)
                                        ]))))),
                        const SizedBox(width: 8),
                        Semantics(
                            label: '启用${skill.title}技能',
                            child: Switch(
                                key: ValueKey('skill-${skill.id}'),
                                value: available.contains(skill),
                                onChanged: locked || c.busy || c.savingSkill
                                    ? null
                                    : (value) => c.toggleSkill(skill, value)))
                      ]),
                      if (locked)
                        Text('需先开启「允许截图建单」', style: theme.textTheme.bodySmall),
                      if (selected && !wide) detail(skill)
                    ]);
              }

              return AiSettingsColumns(
                  leading: AiSettingsPanel(
                      '业务技能',
                      key: const ValueKey('jiemei-skill-list'),
                      [
                        Text(
                            c.running
                                ? '随连接发送，修改后请重连。'
                                : '技能已内置，在「MCP 连接」启用服务后随连接发送。',
                            style: theme.textTheme.bodySmall),
                        if (c.skillError != null)
                          Text(c.skillError!,
                              style: TextStyle(color: theme.colorScheme.error)),
                        const SizedBox(height: 8),
                        for (final skill in JiemeiSkill.values) row(skill),
                        const Divider(height: 20),
                        Text('开关不改变工具权限。', style: theme.textTheme.bodySmall),
                        const SizedBox(height: 8),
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
                  detail: wide ? detail(current!) : null);
            }));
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
