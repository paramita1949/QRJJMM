import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'jiemei_controller.dart';
import 'jiemei_tools.dart';

class JiemeiSettings extends StatelessWidget {
  const JiemeiSettings(this.controller, {super.key});
  final JiemeiController controller;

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
