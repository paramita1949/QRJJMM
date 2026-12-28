import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'desktop_data.dart';

double desktopOrderColumnWidth(BuildContext context, Iterable<String> values,
    {double minimum = 80,
    double maximum = double.infinity,
    double fontSize = 16}) {
  var width = minimum;
  for (final value in values) {
    final painter = TextPainter(
        text: TextSpan(
            text: value,
            style: DefaultTextStyle.of(context)
                .style
                .copyWith(fontSize: fontSize, fontWeight: FontWeight.w700)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context))
      ..layout();
    width = math.max(width, painter.width + 24);
    painter.dispose();
  }
  return math.min(width, maximum);
}

class DesktopPickingProgress extends StatelessWidget {
  const DesktopPickingProgress({super.key, required this.detail});
  final OrderDetail detail;
  @override
  Widget build(BuildContext context) {
    final total = detail.lines.length;
    final picked = detail.lines.where((l) => l.item.isPicked).length;
    final state = total == 0
        ? '暂无明细'
        : picked == 0
            ? '待拣货'
            : picked == total
                ? '拣货完成'
                : '拣货中';
    return Semantics(
        label: '拣货进度',
        value: '$state，$picked / $total 项',
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$state · 拣货 $picked / $total 项',
                  key: const ValueKey('desktop-picking-state')),
              const SizedBox(height: 6),
              if (total > 0)
                LayoutBuilder(builder: (context, bounds) {
                  final green = Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF4ADE80)
                      : const Color(0xFF15803D);
                  final perRow = (bounds.maxWidth / 40).floor().clamp(1, 32);
                  return Column(
                      key: const ValueKey('desktop-picking-progress'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var start = 0; start < total; start += perRow)
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(children: [
                                for (var index = start;
                                    index < math.min(start + perRow, total);
                                    index++) ...[
                                  if (index > start)
                                    Expanded(
                                        child: Container(
                                            height: 3,
                                            color: detail.lines[index - 1].item
                                                        .isPicked &&
                                                    detail.lines[index].item
                                                        .isPicked
                                                ? green
                                                : Theme.of(context)
                                                    .colorScheme
                                                    .outlineVariant)),
                                  Tooltip(
                                      message:
                                          '${detail.lines[index].product.code} · ${detail.lines[index].batch.actualBatch}',
                                      child: Semantics(
                                          label: '第${index + 1}项',
                                          value: detail.lines[index].item.isPicked
                                              ? '已拣货'
                                              : '待拣货',
                                          child: Container(
                                              key: ValueKey(
                                                  'desktop-picking-node-${detail.lines[index].item.id}'),
                                              width: 28,
                                              height: 28,
                                              decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: detail.lines[index].item.isPicked
                                                      ? green
                                                      : Theme.of(context)
                                                          .colorScheme
                                                          .surface,
                                                  border: Border.all(
                                                      color: detail.lines[index].item.isPicked
                                                          ? green
                                                          : Theme.of(context)
                                                              .colorScheme
                                                              .outlineVariant,
                                                      width: 2)),
                                              child: Center(
                                                  child: detail.lines[index].item.isPicked
                                                      ? Icon(Icons.check_rounded, size: 18, color: Theme.of(context).brightness == Brightness.dark ? Colors.black : Colors.white)
                                                      : Text('${index + 1}', style: Theme.of(context).textTheme.labelSmall)))))
                                ]
                              ])),
                      ]);
                })
            ]));
  }
}

/// Order card: one track segment for each distinct batch, in item order.
class DesktopOrderBatchTrack extends StatelessWidget {
  const DesktopOrderBatchTrack({super.key, required this.batches});
  final List<DesktopOrderBatchProgress> batches;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label =
        theme.textTheme.labelSmall!.copyWith(fontWeight: FontWeight.w700);
    String batchLabel(DesktopOrderBatchProgress batch) =>
        '${batch.productCode}${batch.requiresTs ? ' · TS' : ''}';
    Widget node(DesktopOrderBatchProgress batch) => Tooltip(
        key: ValueKey('desktop-card-batch-segment-${batch.id}'),
        message: '${batch.productCode} · ${batch.batch}${batch.requiresTs ? ' · TS' : ''} · '
            '${batch.pickedLines}/${batch.lines} 项已拣',
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(batchLabel(batch),
              style: label.copyWith(
                  color: batch.requiresTs ? colors.primary : null)),
          LinearProgressIndicator(
              value: batch.fraction,
              color: theme.brightness == Brightness.dark
                  ? const Color(0xFF4ADE80)
                  : const Color(0xFF15803D),
              backgroundColor: colors.outlineVariant,
              semanticsLabel:
                  '产品码 ${batch.productCode}，批号 ${batch.batch}${batch.requiresTs ? '，TS' : ''} 拣货进度',
              minHeight: 5,
              borderRadius: BorderRadius.circular(2)),
        ]));
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(
          child: Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: batches.isEmpty
            ? DecoratedBox(
                decoration: BoxDecoration(
                    color: colors.outlineVariant,
                    borderRadius: BorderRadius.circular(2)),
                child: const SizedBox(height: 5))
            : LayoutBuilder(builder: (context, bounds) {
                var minWidth = 0.0;
                for (final batch in batches) {
                  final painter = TextPainter(
                      text: TextSpan(text: batchLabel(batch), style: label),
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context))
                    ..layout();
                  minWidth = math.max(minWidth, painter.width + 2);
                  painter.dispose();
                }
                final perRow =
                    math.max(1, ((bounds.maxWidth + 4) / (minWidth + 4)).floor());
                final rows = <Widget>[];
                for (var start = 0; start < batches.length; start += perRow) {
                  final group = batches.skip(start).take(perRow).toList();
                  if (rows.isNotEmpty) rows.add(const SizedBox(height: 4));
                  rows.add(Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      spacing: 4,
                      children: [
                        for (final batch in group) Expanded(child: node(batch)),
                        // Keep the first row's columns on an incomplete last row.
                        for (var column = group.length;
                            column < math.min(perRow, batches.length);
                            column++)
                          const Spacer(),
                      ]));
                }
                return Column(mainAxisSize: MainAxisSize.min, children: rows);
              }),
      )),
      const SizedBox(width: 8),
      Tooltip(
          message: '${batches.length} 个批号',
          child: Text('${batches.length}',
              key: const ValueKey('desktop-card-batch-count'),
              style: theme.textTheme.labelMedium
                  ?.copyWith(fontWeight: FontWeight.w700))),
    ]);
  }
}

/// Natural-width navigation. Counts are information, not another row of buttons.
class DesktopOrderViewTabs extends StatelessWidget {
  const DesktopOrderViewTabs(
      {super.key,
      required this.value,
      required this.unpickedBoxes,
      required this.pickedBoxes,
      required this.hasOrder,
      required this.onChanged});
  final String value;
  final int unpickedBoxes, pickedBoxes;
  final bool hasOrder;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Wrap(spacing: 0, runSpacing: 0, children: [
      for (final e in [
        ('unpicked-view', '未拣货汇总', unpickedBoxes),
        ('picked-view', '已拣货汇总', pickedBoxes),
        ('orders', '订单详情', -1)
      ])
        Semantics(
            selected: value == e.$1,
            child: Container(
                decoration: BoxDecoration(
                    border: Border(
                        bottom: BorderSide(
                            width: 2,
                            color: value == e.$1
                                ? c.primary
                                : Colors.transparent))),
                child: TextButton(
                    key: ValueKey('desktop-right-tab-${e.$1}'),
                    onPressed: e.$1 == 'orders' && !hasOrder
                        ? null
                        : () => onChanged(e.$1),
                    style: TextButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        foregroundColor:
                            value == e.$1 ? c.primary : c.onSurfaceVariant,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6))),
                    child: Text(e.$3 < 0 ? e.$2 : '${e.$2} · ${e.$3} 箱',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: value == e.$1
                                ? FontWeight.w700
                                : FontWeight.w500)))))
    ]);
  }
}

class DesktopBoxQuantity extends StatelessWidget {
  const DesktopBoxQuantity(
      {super.key,
      required this.boxes,
      required this.boxesPerBoard,
      this.boxesPerLayer,
      this.pieces,
      this.large = false});
  final int boxes, boxesPerBoard;
  final int? boxesPerLayer;
  final int? pieces;
  final bool large;
  @override
  Widget build(BuildContext context) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (boxesPerBoard > 0)
              Text(
                  BoardCalculator.format(
                      boxes: boxes,
                      boxesPerBoard: boxesPerBoard,
                      boxesPerLayer: boxesPerLayer),
                  style: TextStyle(
                      fontSize: large ? 24 : 20,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.primary))
            else
              const Text('板数换算未设置', style: TextStyle(fontSize: 14)),
            Text('$boxes 箱',
                style: const TextStyle(
                    fontSize: 17, height: 1.1, fontWeight: FontWeight.w600)),
            if (pieces != null)
              Text('$pieces 件', style: Theme.of(context).textTheme.bodySmall),
          ]);
}

/// Existing DAO meanings: actual excludes picked unfinished; reserved is remainder after reservation.
class DesktopStockRemainder extends StatelessWidget {
  const DesktopStockRemainder(
      {super.key,
      required this.actual,
      required this.reserved,
      required this.boxesPerBoard,
      this.boxesPerLayer});
  final int actual, reserved, boxesPerBoard;
  final int? boxesPerLayer;
  @override
  Widget build(BuildContext context) {
    String fmt(int n) => boxesPerBoard > 0 && n >= 0
        ? BoardCalculator.format(
            boxes: n,
            boxesPerBoard: boxesPerBoard,
            boxesPerLayer: boxesPerLayer)
        : '$n箱';
    final c = Theme.of(context).colorScheme;
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('实际余量 ${fmt(actual)}',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: c.onSurface)),
          Text('扣预占后 ${fmt(reserved)}',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: reserved < 0 ? c.error : c.primary)),
          if (reserved < 0)
            Text('库存不足', style: TextStyle(fontSize: 14, color: c.error)),
        ]);
  }
}

class DesktopBatchIdentity extends StatelessWidget {
  const DesktopBatchIdentity(
      {super.key,
      required this.batch,
      required this.date,
      required this.variants,
      this.showDate = true});
  final String batch, date;
  final List<String> variants;
  final bool showDate;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final spans = <InlineSpan>[];
    for (var i = 0; i < batch.length; i++) {
      final differs = variants.length > 1 &&
          variants.any((v) => i >= v.length || v[i] != batch[i]);
      spans.add(TextSpan(
          text: batch[i],
          style: TextStyle(
              color: differs ? c.error : c.onSurface,
              fontWeight: differs ? FontWeight.w800 : FontWeight.w600)));
    }
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(children: spans),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontFamily: 'Consolas')),
          if (showDate) const SizedBox(height: 4),
          if (showDate)
            Text(date,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: c.onSurfaceVariant))
        ]);
  }
}

class DesktopMerchantMenu extends StatelessWidget {
  const DesktopMerchantMenu(
      {super.key,
      required this.options,
      required this.selected,
      required this.onChanged});
  final List<String> options;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  @override
  Widget build(BuildContext context) => MenuAnchor(
      alignmentOffset: const Offset(0, 6),
      style: MenuStyle(
          alignment: AlignmentDirectional.bottomStart,
          shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)))),
      menuChildren: [
        MenuItemButton(
            onPressed: () => onChanged({}), child: const Text('全部商家')),
        for (final m in options)
          MenuItemButton(
              closeOnActivate: false,
              leadingIcon: selected.contains(m)
                  ? const Text('已选', style: TextStyle(fontSize: 12))
                  : null,
              onPressed: () {
                final next = {...selected};
                next.contains(m) ? next.remove(m) : next.add(m);
                onChanged(next);
              },
              child: Text(m))
      ],
      builder: (context, controller, child) => TextButton.icon(
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          icon: const Icon(Icons.storefront_outlined, size: 18),
          label: Text(selected.isEmpty ? '商家' : '商家 · ${selected.length}'),
          style: TextButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8))));
}
