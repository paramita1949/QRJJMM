import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';

/// Desktop entry: searchable product, visible batch rows, then whole boxes.
class DesktopNewOrderItems extends StatelessWidget {
  const DesktopNewOrderItems(
      {super.key,
      required this.database,
      required this.products,
      required this.rows,
      required this.productId,
      required this.batchId,
      required this.productController,
      required this.boxesController,
      required this.onProduct,
      required this.onBatch,
      required this.onBoxes,
      this.currentOrderBoxes = const {},
      this.enabled = true});
  final AppDatabase database;
  final List<Product> products;
  final List<InventoryDetailRow> rows;
  final int? productId, batchId;
  final TextEditingController productController, boxesController;
  final ValueChanged<int?> onProduct;
  final ValueChanged<int> onBatch;
  final VoidCallback onBoxes;
  final Map<int, int> currentOrderBoxes;
  final bool enabled;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final choices = rows.where((r) => r.product.id == productId).toList();
    final selected = choices.where((r) => r.batch.id == batchId).firstOrNull;
    final boxes = int.tryParse(boxesController.text);
    int available(InventoryDetailRow row) => math.max(
        0, row.availableBoxes - (currentOrderBoxes[row.batch.id] ?? 0));
    Widget cell(String value, {double? width}) => SizedBox(
        width: width,
        child: Text(value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall));
    Widget batchRow(InventoryDetailRow r) => Semantics(
        selected: r.batch.id == batchId,
        button: true,
        child: Material(
            color: r.batch.id == batchId
                ? colors.primaryContainer
                : colors.surface,
            child: InkWell(
              key: ValueKey('new-order-batch-row-${r.batch.id}'),
              onTap: enabled ? () => onBatch(r.batch.id) : null,
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(children: [
                    Icon(
                        r.batch.id == batchId
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 16,
                        color: r.batch.id == batchId
                            ? colors.primary
                            : colors.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(
                        flex: 3,
                        child: BatchCodeText(
                            database: database,
                            productCode: r.product.code,
                            dateBatch: r.batch.dateBatch,
                            batch: r.batch.actualBatch,
                            style: Theme.of(context).textTheme.bodySmall)),
                    const SizedBox(width: 8),
                    Expanded(flex: 2, child: cell(r.batch.dateBatch)),
                    const SizedBox(width: 8),
                    cell('${available(r)}', width: 60),
                    const SizedBox(width: 8),
                    Expanded(flex: 2, child: cell(r.batch.location ?? '—')),
                  ])),
            )));
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
              builder: (context, c) => DropdownMenu<int>(
                  key: const ValueKey('new-order-product'),
                  controller: productController,
                  initialSelection: productId,
                  enabled: enabled,
                  width: c.maxWidth,
                  menuHeight: 260,
                  requestFocusOnTap: true,
                  enableFilter: true,
                  enableSearch: true,
                  filterCallback: (entries, filter) {
                    final query = filter.trim().toLowerCase();
                    final matchingIds = products
                        .where((p) =>
                            p.code.toLowerCase().contains(query) ||
                            p.name.toLowerCase().contains(query))
                        .map((p) => p.id)
                        .toSet();
                    return entries
                        .where((e) => matchingIds.contains(e.value))
                        .toList();
                  },
                  searchCallback: (entries, query) {
                    final text = query.trim().toLowerCase();
                    final index = entries.indexWhere((e) => products.any((p) =>
                        p.id == e.value &&
                        (p.code.toLowerCase().contains(text) ||
                            p.name.toLowerCase().contains(text))));
                    return index < 0 ? null : index;
                  },
                  label: const Text('产品码'),
                  hintText: '输入产品码或品名',
                  leadingIcon: const Icon(Icons.search, size: 18),
                  dropdownMenuEntries: [
                    for (final p in products)
                      DropdownMenuEntry(value: p.id, label: p.code)
                  ],
                  onSelected: onProduct)),
          const SizedBox(height: 10),
          if (productId == null)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('先选择产品码，再选择批号'))
          else if (choices.isEmpty)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('该产品暂无可用库存批号'))
          else
            Container(
                decoration: BoxDecoration(
                    border: Border.all(color: colors.outlineVariant),
                    borderRadius: BorderRadius.circular(6)),
                clipBehavior: Clip.antiAlias,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ColoredBox(
                      color: colors.surfaceContainerLow,
                      child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          child: Row(children: [
                            const SizedBox(width: 24),
                            Expanded(flex: 3, child: cell('批号')),
                            const SizedBox(width: 8),
                            Expanded(flex: 2, child: cell('日期批号')),
                            const SizedBox(width: 8),
                            cell('可用箱数', width: 60),
                            const SizedBox(width: 8),
                            Expanded(flex: 2, child: cell('库位'))
                          ]))),
                  SizedBox(
                      key: const ValueKey('new-order-batch-rows'),
                      height: math.min(choices.length * 48.0, 192),
                      child: ListView.builder(
                          primary: false,
                          itemCount: choices.length,
                          itemBuilder: (c, i) => batchRow(choices[i]))),
                ])),
          const SizedBox(height: 12),
          Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                    width: 160,
                    child: TextField(
                        key: const ValueKey('new-order-boxes'),
                        controller: boxesController,
                        enabled: enabled && selected != null,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          TextInputFormatter.withFunction(
                              (oldValue, newValue) =>
                                  RegExp(r'^[0-9]*$').hasMatch(newValue.text)
                                      ? newValue
                                      : oldValue)
                        ],
                        decoration: const InputDecoration(labelText: '箱数'),
                        onChanged: (_) => onBoxes())),
                if (selected != null)
                  Text('可追加 ${available(selected)} 箱',
                      style: TextStyle(color: colors.primary)),
                if (selected != null && boxes != null && boxes >= 0)
                  Text(
                      '${boxes * selected.product.piecesPerBox}件${selected.batch.boxesPerBoard > 0 && boxes >= selected.batch.boxesPerBoard ? ' · ${BoardCalculator.format(boxes: boxes, boxesPerBoard: selected.batch.boxesPerBoard, boxesPerLayer: selected.batch.boxesPerLayer)}' : ''}',
                      style: Theme.of(context).textTheme.bodySmall),
              ]),
        ]);
  }
}
