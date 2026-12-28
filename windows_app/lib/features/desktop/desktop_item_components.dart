import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';

class DesktopItemStockComponent extends StatelessWidget {
  const DesktopItemStockComponent(
      {super.key, required this.row, this.onOpenInventory});
  final InventoryDetailRow row;
  final ValueChanged<int>? onOpenInventory;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
        key: const ValueKey('desktop-item-stock-component'),
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(Icons.inventory_2_outlined,
                        size: 20, color: colors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text('批号库存分布',
                            style: Theme.of(context).textTheme.titleMedium))
                  ]),
                  const SizedBox(height: 16),
                  Text('${row.currentBoxes} 箱',
                      style: Theme.of(context).textTheme.headlineMedium),
                  Text(
                      '库存点数：${BoardCalculator.format(boxes: row.currentBoxes, boxesPerBoard: row.batch.boxesPerBoard, boxesPerLayer: row.batch.boxesPerLayer)}'),
                  Text('实物总数 ${row.totalPieces} 件 · 包含占用与冻结',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 16),
                  for (final entry in [
                    ('可用', row.availableBoxes, colors.primary),
                    ('已占用', row.reservedBoxes, colors.tertiary),
                    ('冻结', row.frozenBoxes, colors.error)
                  ]) ...[
                    Row(children: [
                      Expanded(child: Text(entry.$1)),
                      Text('${entry.$2} 箱')
                    ]),
                    const SizedBox(height: 4),
                    Semantics(
                        label:
                            '${entry.$1} ${entry.$2} 箱，实物 ${row.currentBoxes} 箱',
                        child: LinearProgressIndicator(
                            value: (entry.$2 / math.max(row.currentBoxes, 1))
                                .clamp(0.0, 1.0),
                            color: entry.$3,
                            backgroundColor: colors.surfaceContainerLow,
                            minHeight: 6)),
                    const SizedBox(height: 12),
                  ],
                  const Divider(),
                  Text('库位：${row.batch.location ?? '未填写'}'),
                  LocationPhotos(
                      images: decodeLocationPhotos(row.batch.locationImages)),
                  const SizedBox(height: 8),
                  Text('成品备注：${row.batch.remark ?? '无'}',
                      maxLines: 4, overflow: TextOverflow.ellipsis),
                  if (onOpenInventory != null) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                        onPressed: () => onOpenInventory!(row.batch.id),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('打开批号库存'))
                  ],
                ])));
  }
}

class DesktopItemChangeComponent extends StatelessWidget {
  const DesktopItemChangeComponent(
      {super.key,
      required this.row,
      required this.detail,
      required this.line,
      required this.pieces});
  final InventoryDetailRow row;
  final OrderDetail detail;
  final OrderDetailLine? line;
  final String pieces;
  @override
  Widget build(BuildContext context) {
    final unit = line?.item.piecesPerBox ?? row.product.piecesPerBox;
    final input = int.tryParse(pieces), old = line?.item.boxes ?? 0;
    final valid = input != null && input > 0 && unit > 0 && input % unit == 0;
    final next = valid ? input ~/ unit : null;
    final board = line?.item.boxesPerBoard ?? row.batch.boxesPerBoard;
    final delta = next == null ? null : next - old;
    final isDone = detail.order.status == OrderStatus.done;
    return Card(
        key: const ValueKey('desktop-item-change-component'),
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const Icon(Icons.compare_arrows, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text('数量变更预览',
                            style: Theme.of(context).textTheme.titleMedium))
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: _value(context, '原数量', '$old 箱')),
                    const Icon(Icons.arrow_forward, size: 18),
                    Expanded(
                        child: _value(
                            context, '输入数量', next == null ? '待填写' : '$next 箱'))
                  ]),
                  const SizedBox(height: 12),
                  if (next != null) ...[
                    Text('差额 ${delta! >= 0 ? '+' : ''}$delta 箱 · $input 件'),
                    Text(
                        '拣货准备：${BoardCalculator.formatQuantity(boxes: next, boxesPerBoard: math.max(board, 1), boxesPerLayer: row.batch.boxesPerLayer)}')
                  ],
                  if (!isDone && next != null)
                    Text(
                        '预估保存后可用 ${math.max(0, row.availableBoxes - delta!)} 箱（尚未提交）',
                        style: Theme.of(context).textTheme.bodySmall),
                ])));
  }

  Widget _value(BuildContext c, String label, String value) =>
      Column(children: [
        Text(label, style: Theme.of(c).textTheme.bodySmall),
        const SizedBox(height: 4),
        Text(value, style: Theme.of(c).textTheme.titleLarge)
      ]);
}

class DesktopItemOrderComponent extends StatelessWidget {
  const DesktopItemOrderComponent(
      {super.key,
      required this.detail,
      required this.line,
      required this.selected,
      required this.pieces});
  final OrderDetail detail;
  final OrderDetailLine? line;
  final InventoryDetailRow? selected;
  final String pieces;
  @override
  Widget build(BuildContext context) {
    final raw = int.tryParse(pieces),
        unit = line?.item.piecesPerBox ?? selected?.product.piecesPerBox;
    final valid =
        raw != null && unit != null && unit > 0 && raw > 0 && raw % unit == 0;
    final rows = [
      for (final l in detail.lines)
        (
          l.product.name,
          l.batch.actualBatch,
          valid && l.item.id == line?.item.id
              ? raw
              : l.item.boxes * l.item.piecesPerBox,
          l.item.id == line?.item.id
        ),
      if (line == null && selected != null && valid)
        (selected!.product.name, selected!.batch.actualBatch, raw, true)
    ];
    final total = rows.fold<int>(0, (n, r) => n + r.$3);
    final maximum = rows.fold<int>(1, (n, r) => math.max(n, r.$3));
    return Card(
        key: const ValueKey('desktop-item-order-component'),
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const Icon(Icons.receipt_long_outlined, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text('当前运单商品结构',
                            style: Theme.of(context).textTheme.titleMedium))
                  ]),
                  const SizedBox(height: 8),
                  Text(detail.order.merchantName),
                  Text(detail.order.waybillNo,
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 16),
                  Text('$total 件',
                      style: Theme.of(context).textTheme.headlineMedium),
                  Text('${rows.length} 条商品 · 未保存',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 16),
                  if (rows.isEmpty) const Text('当前运单暂无商品，选择批号后预览。'),
                  for (final r in rows.take(8)) ...[
                    Row(children: [
                      Expanded(
                          child: Text('${r.$1} · ${r.$2}',
                              maxLines: 2, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 8),
                      Text('${r.$3} 件',
                          style: TextStyle(
                              fontWeight:
                                  r.$4 ? FontWeight.w600 : FontWeight.w400))
                    ]),
                    const SizedBox(height: 6),
                    Semantics(
                        label: '${r.$1} ${r.$3} 件${r.$4 ? '，正在编辑' : ''}',
                        child: LinearProgressIndicator(
                            value: r.$3 / maximum,
                            minHeight: 6,
                            color: r.$4
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).colorScheme.outline,
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .surfaceContainerLow)),
                    const SizedBox(height: 12)
                  ],
                  if (rows.length > 8)
                    Text('另有 ${rows.length - 8} 条商品，完整明细见运单表格。'),
                ])));
  }
}
