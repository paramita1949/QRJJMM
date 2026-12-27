import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'desktop_data.dart';
import 'desktop_select.dart';
import 'desktop_source_orders.dart';
import 'desktop_order_components.dart';

Set<int> desktopLocationFloors(String? location) {
  const digits = {
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9
  };
  final text = location ?? '', result = <int>{};
  for (final m in RegExp(r'(\d+)\s*[楼层]').allMatches(text)) {
    result.add(int.parse(m[1]!));
  }
  for (final m in RegExp(r'([一二三四五六七八九十]+)\s*[楼层]').allMatches(text)) {
    final raw = m[1]!;
    int? n;
    if (raw == '十') {
      n = 10;
    } else if (!raw.contains('十')) {
      n = digits[raw];
    } else {
      final parts = raw.split('十');
      n = (parts.first.isEmpty ? 1 : digits[parts.first] ?? 0) * 10 +
          (parts.last.isEmpty ? 0 : digits[parts.last] ?? 0);
    }
    if (n != null && n > 0) result.add(n);
  }
  return result;
}

class DesktopPickingSummary extends StatefulWidget {
  const DesktopPickingSummary(
      {super.key,
      required this.picked,
      required this.rows,
      this.onOpenOrder,
      this.onOpenBatch,
      this.loading = false,
      this.failed = false,
      this.merchantOptions = const [],
      this.selectedMerchants = const {},
      this.onMerchantsChanged});
  final bool picked, loading, failed;
  final List<DesktopPickingRow> rows;
  final ValueChanged<int>? onOpenOrder, onOpenBatch;
  final List<String> merchantOptions;
  final Set<String> selectedMerchants;
  final ValueChanged<Set<String>>? onMerchantsChanged;
  @override
  State<DesktopPickingSummary> createState() => _DesktopPickingSummaryState();
}

class _DesktopPickingSummaryState extends State<DesktopPickingSummary> {
  int? _floor;
  final _scroll = ScrollController();
  final _horizontal = ScrollController();
  final _expanded = <String>{};

  void _toggle(String key) => setState(() {
        if (!_expanded.remove(key)) _expanded.add(key);
      });
  @override
  void dispose() {
    _scroll.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DesktopPickingSummary old) {
    super.didUpdateWidget(old);
    if (old.rows != widget.rows) {
      _expanded.retainAll(widget.rows.map((r) => r.key));
    }
    if (_floor != null &&
        !widget.rows
            .any((r) => desktopLocationFloors(r.location).contains(_floor))) {
      _floor = null;
    }
  }

  static String _boardQuantity(DesktopPickingRow row) {
    if (row.boxesPerBoard <= 0) return '—';
    final boards = row.boxes ~/ row.boxesPerBoard;
    final remainder = row.boxes % row.boxesPerBoard;
    if (boards > 0 && remainder == 0) return '$boards板';
    final loose = BoardCalculator.formatLoose(boxes: remainder);
    return boards == 0 ? loose : '$boards板＋$loose';
  }

  Widget _table(BuildContext context, List<DesktopPickingRow> rows) =>
      LayoutBuilder(builder: (context, bounds) {
        final c = Theme.of(context).colorScheme;
        final merchantsByProduct = <String, Set<String>>{};
        for (final row in rows) {
          final merchants =
              merchantsByProduct.putIfAbsent(row.productCode, () => {});
          final names = row.sources.isEmpty
              ? row.merchantNames
              : row.sources.map((s) => s.merchant);
          merchants.addAll(names
              .map((name) => name.trim())
              .where((name) => name.isNotEmpty));
        }
        bool showLayers(DesktopPickingRow row) =>
            merchantsByProduct[row.productCode]!.length <= 1;
        const titles = [
          '产品码',
          '品名',
          '批号',
          '日期批号',
          '拣货板数',
          '拣货箱数',
          '库存余量',
          '来源'
        ];
        final values = <Iterable<String>>[
          rows.map((r) => r.productCode),
          rows.map((r) => r.productName),
          rows.map((r) => r.actualBatch),
          rows.map((r) => r.dateBatch),
          rows.map(_boardQuantity),
          rows.map((r) => '${r.boxes} 箱'),
          rows.expand((r) => [
                '实际余量 ${r.boxesPerBoard > 0 && r.actualInventoryBoxes >= 0 ? BoardCalculator.format(boxes: r.actualInventoryBoxes, boxesPerBoard: r.boxesPerBoard, boxesPerLayer: r.boxesPerLayer) : '${r.actualInventoryBoxes}箱'}',
                '扣预占后 ${r.boxesPerBoard > 0 && r.availableAfterReserveBoxes >= 0 ? BoardCalculator.format(boxes: r.availableAfterReserveBoxes, boxesPerBoard: r.boxesPerBoard, boxesPerLayer: r.boxesPerLayer) : '${r.availableAfterReserveBoxes}箱'}',
                if (r.availableAfterReserveBoxes < 0) '库存不足'
              ]),
          rows.map((r) => '${r.orderIds.length} 单'),
        ];
        final widths = [
          for (var i = 0; i < titles.length; i++)
            desktopOrderColumnWidth(context, [titles[i], ...values[i]],
                    minimum: i == 0 ? 116 : 100,
                    fontSize: i == 2 || i == 6 ? 18 : 16,
                    maximum: i == 1 ? 240 : double.infinity) +
                (i == 0 ? 22 : 0)
        ];
        Widget cell(int i, Widget child) => SizedBox(
            width: widths[i],
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Align(
                    alignment: i == 4 || i == 5
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: child)));
        Widget text(String value, {Color? color}) => Tooltip(
            message: value,
            child: Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: color)));
        final tableWidth = widths.fold<double>(0, (n, w) => n + w);
        final sourceWidth =
            math.min(640.0, math.min(tableWidth, bounds.maxWidth));
        return SingleChildScrollView(
            controller: _horizontal,
            key: const ValueKey('desktop-summary-horizontal'),
            scrollDirection: Axis.horizontal,
            child: SizedBox(
                width: tableWidth,
                height: bounds.maxHeight,
                child: Column(children: [
                  Container(
                      height: math.max(
                          40, MediaQuery.textScalerOf(context).scale(16) + 20),
                      color: c.surfaceContainerLow,
                      child: Row(children: [
                        for (var i = 0; i < titles.length; i++)
                          cell(i, Text(titles[i]))
                      ])),
                  Expanded(
                      child: ListView.separated(
                          controller: _scroll,
                          itemCount: rows.length,
                          separatorBuilder: (_, __) =>
                              Divider(height: 1, color: c.outlineVariant),
                          itemBuilder: (context, i) {
                            final r = rows[i];
                            final expanded = _expanded.contains(r.key);
                            final detailsWidth = r.locationPhotos.isEmpty
                                ? sourceWidth
                                : math.min(932.0,
                                    math.min(tableWidth, bounds.maxWidth));
                            final header = Material(
                                color: i.isOdd
                                    ? c.surfaceContainerLowest
                                    : c.surface,
                                child: Semantics(
                                    expanded: expanded,
                                    button: true,
                                    child: InkWell(
                                        key: ValueKey(
                                            'desktop-summary-row-${r.key}'),
                                        onTap: () => _toggle(r.key),
                                        child: SizedBox(
                                            height: math.max(
                                                88,
                                                MediaQuery.textScalerOf(context)
                                                            .scale(18) *
                                                        4 +
                                                    20),
                                            child: Row(children: [
                                              cell(
                                                  0,
                                                  Row(children: [
                                                    Icon(
                                                        expanded
                                                            ? Icons.expand_less
                                                            : Icons.expand_more,
                                                        color: c.primary,
                                                        size: 18),
                                                    const SizedBox(width: 4),
                                                    Flexible(
                                                        child: text(
                                                            r.productCode)),
                                                  ])),
                                              cell(1, text(r.productName)),
                                              cell(
                                                  2,
                                                  Tooltip(
                                                      message: r.actualBatch,
                                                      child: DesktopBatchIdentity(
                                                          batch: r.actualBatch,
                                                          date: r.dateBatch,
                                                          variants: r
                                                              .batchCodeVariants,
                                                          showDate: false))),
                                              cell(3, text(r.dateBatch)),
                                              cell(
                                                  4,
                                                  r.boxesPerBoard > 0
                                                      ? text(_boardQuantity(r),
                                                          color: r.boxes <
                                                                  r
                                                                      .boxesPerBoard
                                                              ? c.primary
                                                              : null)
                                                      : const Tooltip(
                                                          message: '板数换算未设置',
                                                          child: Text('—'))),
                                              cell(5, text('${r.boxes} 箱')),
                                              cell(
                                                  6,
                                                  Tooltip(
                                                      message:
                                                          '库位 ${r.location ?? '未填写'}',
                                                      child: DesktopStockRemainder(
                                                          actual: r
                                                              .actualInventoryBoxes,
                                                          reserved: r
                                                              .availableAfterReserveBoxes,
                                                          boxesPerBoard:
                                                              r.boxesPerBoard,
                                                          boxesPerLayer: r
                                                              .boxesPerLayer))),
                                              cell(
                                                  7,
                                                  Text('${r.orderIds.length} 单',
                                                      style: TextStyle(
                                                          color: c.primary,
                                                          fontWeight: FontWeight
                                                              .w600))),
                                            ])))));
                            if (!expanded) return header;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                header,
                                ListenableBuilder(
                                    listenable: _horizontal,
                                    child: SizedBox(
                                        width: detailsWidth,
                                        child: DesktopPickingSourceDetails(
                                            row: r,
                                            picked: widget.picked,
                                            showLayers: showLayers(r),
                                            onOpenOrder: widget.onOpenOrder,
                                            onOpenBatch: widget.onOpenBatch ==
                                                    null
                                                ? null
                                                : () => widget
                                                    .onOpenBatch!(r.batchId))),
                                    builder: (context, child) => Padding(
                                        padding: EdgeInsets.only(
                                            left: _horizontal.hasClients
                                                ? _horizontal.offset.clamp(0.0,
                                                    tableWidth - detailsWidth)
                                                : 0),
                                        child: Align(
                                            alignment: Alignment.topLeft,
                                            child: child))),
                              ],
                            );
                          }))
                ])));
      });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final rows = widget.picked || _floor == null
        ? widget.rows
        : widget.rows
            .where((r) => desktopLocationFloors(r.location).contains(_floor))
            .toList();
    final floors = widget.rows
        .expand((r) => desktopLocationFloors(r.location))
        .toSet()
        .toList()
      ..sort();
    final allExpanded =
        rows.isNotEmpty && rows.every((r) => _expanded.contains(r.key));
    final boxes = rows.fold<int>(0, (n, r) => n + r.boxes),
        pieces = rows.fold<int>(0, (n, r) => n + r.pieces),
        orders = rows.expand((r) => r.orderIds).toSet().length;
    return Column(
        key: ValueKey(
            widget.picked ? 'desktop-picked-board' : 'desktop-unpicked-board'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Wrap(
                  spacing: 20,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('$boxes 箱',
                        key: const ValueKey('desktop-picking-total-boxes'),
                        style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: c.primary)),
                    Text('$pieces 件',
                        key: const ValueKey('desktop-picking-total-pieces'),
                        style:
                            TextStyle(fontSize: 16, color: c.onSurfaceVariant)),
                    Text('$orders 个订单',
                        key: const ValueKey('desktop-picking-order-count'),
                        style:
                            TextStyle(fontSize: 15, color: c.onSurfaceVariant)),
                    if (!widget.picked && floors.length > 1)
                      SizedBox(
                          width: 112,
                          child: DesktopSelect<int>(
                              value: _floor ?? -1,
                              label: '库位楼层',
                              options: {
                                -1: '全部楼层',
                                for (final f in floors) f: '$f楼'
                              },
                              onChanged: (v) =>
                                  setState(() => _floor = v == -1 ? null : v))),
                    if (!widget.picked &&
                        widget.merchantOptions.length > 1 &&
                        widget.onMerchantsChanged != null)
                      DesktopMerchantMenu(
                          options: widget.merchantOptions,
                          selected: widget.selectedMerchants,
                          onChanged: widget.onMerchantsChanged!),
                    if (rows.isNotEmpty && !widget.loading && !widget.failed)
                      TextButton(
                          onPressed: () => setState(() {
                                final keys = rows.map((r) => r.key);
                                if (allExpanded) {
                                  _expanded.removeAll(keys);
                                } else {
                                  _expanded.addAll(keys);
                                }
                              }),
                          child: Text(allExpanded ? '全部收起' : '全部展开'))
                  ])),
          Expanded(
              child: widget.loading
                  ? const Center(child: CircularProgressIndicator())
                  : widget.failed
                      ? const Center(child: Text('汇总读取失败，请刷新重试'))
                      : rows.isEmpty
                          ? Center(
                              child: Text(widget.picked
                                  ? '当前范围内没有已拣商品'
                                  : '当前范围内没有待拣商品'))
                          : _table(context, rows)),
          Padding(
              padding: const EdgeInsets.all(12),
              child: Text('${rows.length} 个产品批次 · 按运单日期汇总',
                  style: TextStyle(fontSize: 13, color: c.onSurfaceVariant)))
        ]);
  }
}
