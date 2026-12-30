import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'desktop_base_editor.dart';
import 'desktop_dates.dart';
import 'desktop_preferences.dart';
import 'desktop_select.dart';
import 'desktop_workspaces.dart';

class DesktopBaseWorkspace extends StatefulWidget {
  const DesktopBaseWorkspace(
      {super.key,
      required this.database,
      required this.task,
      required this.onOpenInventory,
      required this.onOpenOrders,
      this.layoutStore});
  final AppDatabase database;
  final DesktopTaskContext task;
  final DesktopPreferenceStore? layoutStore;
  final ValueChanged<int> onOpenInventory, onOpenOrders;
  @override
  State<DesktopBaseWorkspace> createState() => _DesktopBaseWorkspaceState();
}

class _DesktopBaseWorkspaceState extends State<DesktopBaseWorkspace> {
  late Stream<(List<Product>, List<InventoryDetailRow>)> _rows;
  String _search = '';
  String? _ledgerSort;
  bool _ledgerAscending = true;
  String get _stockFilter => widget.task.baseStockFilter;
  int? get _receivedYear => widget.task.baseReceivedYear;
  List<int> _receiptYears = [];
  static const _defaultEditorWidth = 440.0;
  static const _layoutKey = 'base_editor_layout';
  final _ledgerHorizontal = ScrollController();
  bool _splitterFocused = false;

  int _revision = 0;
  String? _error;
  String? _notice;
  int? get _product => widget.task.baseProductId;
  int? get _batch => widget.task.baseBatchId;
  @override
  void initState() {
    super.initState();
    _search = widget.task.baseQuery;
    if (widget.task.linkedBatchId != null &&
        !widget.task.drafts.keys.any((k) => k.startsWith('base-editor-'))) {
      widget.task.baseBatchId = widget.task.linkedBatchId;
    }
    _load();
    unawaited(_restoreEditorWidth());
  }

  @override
  void dispose() {
    _ledgerHorizontal.dispose();
    super.dispose();
  }

  Future<void> _restoreEditorWidth() async {
    final store = widget.layoutStore;
    final task = widget.task;
    if (store == null || task.baseEditorWidth != null) return;
    try {
      final raw = await store.read(_layoutKey);
      if (!mounted ||
          raw == null ||
          widget.task != task ||
          task.baseEditorWidth != null) {
        return;
      }
      final data = jsonDecode(raw);
      final width = data is Map ? data['editorWidth'] : null;
      if (width is num && width.isFinite && width >= 320 && width <= 960) {
        setState(() => task.baseEditorWidth = width.toDouble());
      }
    } catch (_) {
      // A damaged preference is left intact until the user makes a new choice.
    }
  }

  Future<void> _persistEditorWidth() async {
    final store = widget.layoutStore;
    final width = widget.task.baseEditorWidth;
    if (store == null || width == null) return;
    try {
      await store.write(_layoutKey, jsonEncode({'editorWidth': width}));
    } catch (_) {
      if (mounted) {
        DesktopNotice.of(context).showSnackBar(
            const SnackBar(content: Text('编辑区宽度未能保存，下次打开可能恢复默认。')));
      }
    }
  }

  void _load() {
    final db = widget.database;
    _rows = db
        .customSelect('SELECT 1', readsFrom: {
          db.products,
          db.batches,
          db.stockMovements,
        })
        .watch()
        .asyncMap((_) async => (
              await ProductDao(db).allProducts(),
              await StockDao(db).inventoryDetailRows(),
            ));
  }

  Future<bool> _leaveDraft() async {
    final keys = widget.task.drafts.keys
        .where((k) => k.startsWith('base-editor-'))
        .toList();
    if (keys.isEmpty) return true;
    final discard = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                    title: const Text('切换资料前处理草稿'),
                    content: const Text('当前资料尚未保存，确认放弃本次资料输入？其他工作台和已保存业务数据不变。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('保留')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('放弃并切换'))
                    ])) ??
        false;
    if (discard) {
      for (final key in keys) {
        widget.task.drafts.remove(key);
      }
    }
    return discard;
  }

  Future<void> _choose({int? product, int? batch}) async {
    if (widget.task.businessSaving) return;
    if (!await _leaveDraft() || !mounted) return;
    setState(() {
      widget.task.baseProductId = product;
      widget.task.baseBatchId = batch;
      _revision++;
      _error = null;
    });
  }

  Future<void> _saved(int batch, bool same) async {
    final record = await (widget.database.select(widget.database.batches)
          ..where((b) => b.id.equals(batch)))
        .getSingle();
    if (!mounted) return;
    setState(() {
      if (_batch == null) {
        widget.task.baseProductId = same ? record.productId : null;
        widget.task.baseBatchId = null;
      } else {
        widget.task.baseBatchId = batch;
        widget.task.baseProductId = record.productId;
      }
      _revision++;
      _notice = '资料已保存';
      _load();
    });
  }

  Future<void> _delete(int id) async {
    if (widget.task.businessSaving) return;
    final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                    title: const Text('删除批号资料？'),
                    content: const Text('关联订单或库存流水的批号禁止删除。若无其他批号，产品会同时删除。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('确认删除'))
                    ])) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await ProductDao(widget.database).deleteBatchWithRelations(id);
      if (mounted) {
        setState(() {
          widget.task.drafts.remove('base-editor-$id');
          widget.task.baseBatchId = null;
          widget.task.baseProductId = null;
          _revision++;
          _load();
        });
      }
    } on BatchDeleteBlockedException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '删除失败，原资料保留，请刷新重试');
    }
  }

  Widget _metric(
          BuildContext context, String title, String value, String note) =>
      SizedBox(
          width: 224,
          child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 8),
                        Text(value,
                            style: Theme.of(context).textTheme.titleLarge),
                        Text(note,
                            style: Theme.of(context).textTheme.bodySmall),
                      ]))));
  Widget _newProduct() => TextButton.icon(
      key: const ValueKey('base-new-product'),
      onPressed: () => _choose(),
      icon: const Icon(Icons.add, size: 18),
      label: const Text('新增产品'));

  Widget _catalog(List<Product> products, Product? selected,
      {required bool wide}) {
    if (!wide) {
      return Card(
          key: const ValueKey('base-product-catalog'),
          margin: EdgeInsets.zero,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('产品目录'),
                    SizedBox(
                        width: 224,
                        child: DesktopSelect<int>(
                            value: selected?.id ?? -1,
                            options: {
                              -1: '全部产品',
                              if (selected != null)
                                selected.id:
                                    '${selected.code} · ${selected.name}',
                              for (final p in products)
                                p.id: '${p.code} · ${p.name}'
                            },
                            label: '选择产品',
                            onChanged: (id) =>
                                _choose(product: id == -1 ? null : id))),
                    _newProduct(),
                  ])));
    }
    return SizedBox(
        key: const ValueKey('base-product-catalog'),
        width: 248,
        child: Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
                  child: Row(children: [
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          const Text('产品目录'),
                          Text('${products.length} 个产品',
                              style: Theme.of(context).textTheme.bodySmall),
                        ])),
                    _newProduct(),
                  ])),
              const Divider(height: 1),
              Expanded(
                  child: ListView(primary: false, children: [
                ListTile(
                    title: const Text('全部产品'),
                    selected: _product == null,
                    onTap: () => _choose()),
                for (final p in products)
                  ListTile(
                      key: ValueKey('base-product-${p.id}'),
                      title: Text(p.code),
                      subtitle: _clippedBaseValue(
                          p.name,
                          Text(p.name,
                              maxLines: 3, overflow: TextOverflow.ellipsis),
                          maxLines: 3),
                      selected: _product == p.id,
                      onTap: () => _choose(product: p.id)),
              ])),
            ])));
  }

  void _sortLedger(String column) => setState(() {
        if (_ledgerSort != column) {
          _ledgerSort = column;
          _ledgerAscending = true;
        } else if (_ledgerAscending) {
          _ledgerAscending = false;
        } else {
          _ledgerSort = null;
          _ledgerAscending = true;
        }
      });

  List<InventoryDetailRow> _orderedLedger(List<InventoryDetailRow> rows) {
    if (_ledgerSort == null) return rows;
    final original = {
      for (var i = 0; i < rows.length; i++) rows[i].batch.id: i
    };
    final ordered = rows.toList();
    ordered.sort((a, b) {
      int result;
      if (_ledgerSort == 'received') {
        final ad = a.batch.receivedAt, bd = b.batch.receivedAt;
        // Unknown receipt dates stay at the end in either direction.
        if (ad == null || bd == null) {
          if (ad == null && bd != null) return 1;
          if (ad != null && bd == null) return -1;
          return original[a.batch.id]!.compareTo(original[b.batch.id]!);
        }
        result = desktopDay(ad).compareTo(desktopDay(bd));
      } else if (_ledgerSort == 'initial') {
        result = a.batch.initialBoxes.compareTo(b.batch.initialBoxes);
      } else {
        result = a.currentBoxes.compareTo(b.currentBoxes);
      }
      if (result != 0) return _ledgerAscending ? result : -result;
      return original[a.batch.id]!.compareTo(original[b.batch.id]!);
    });
    return ordered;
  }

  Widget _ledger(List<InventoryDetailRow> rows, InventoryDetailRow? selected,
          Product? product) =>
      Card(
          key: const ValueKey('base-ledger-panel'),
          margin: EdgeInsets.zero,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Wrap(
                    alignment: WrapAlignment.start,
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('批号台账 · ${rows.length} 条'),
                      SegmentedButton<String>(
                          key: const ValueKey('base-stock-filter'),
                          showSelectedIcon: false,
                          style: desktopFilterButtonStyle(context),
                          segments: const [
                            ButtonSegment(value: '全部', label: Text('全部')),
                            ButtonSegment(value: '有库存', label: Text('有库存')),
                            ButtonSegment(value: '零库存', label: Text('零库存')),
                          ],
                          selected: {_stockFilter},
                          onSelectionChanged: (v) => setState(
                              () => widget.task.baseStockFilter = v.first)),
                      Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (_ledgerSort != null)
                              IconButton(
                                  key: const ValueKey('base-sort-reset'),
                                  tooltip: '恢复默认排序（保留筛选）',
                                  onPressed: () => setState(() {
                                        _ledgerSort = null;
                                        _ledgerAscending = true;
                                      }),
                                  icon:
                                      const Icon(Icons.restart_alt, size: 18)),
                            TextButton.icon(
                                key: const ValueKey('base-new-batch'),
                                onPressed: product == null
                                    ? null
                                    : () => _choose(product: product.id),
                                icon: const Icon(Icons.playlist_add, size: 18),
                                label: const Text('新增批号')),
                            if (selected != null)
                              IconButton(
                                  tooltip: '删除当前批号',
                                  onPressed: () => _delete(selected.batch.id),
                                  icon: const Icon(Icons.delete_outline)),
                          ]),
                    ])),
            Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<int>(
                        key: const ValueKey('base-year-filter'),
                        showSelectedIcon: false,
                        style: desktopFilterButtonStyle(context),
                        segments: [
                          const ButtonSegment(value: -1, label: Text('全部年份')),
                          for (final year in _receiptYears)
                            ButtonSegment(value: year, label: Text('$year年')),
                          const ButtonSegment(
                              value: 0,
                              label: Tooltip(
                                  message: '未标记入库时间', child: Text('未标记'))),
                        ],
                        selected: {_receivedYear ?? -1},
                        onSelectionChanged: (v) => setState(() =>
                            widget.task.baseReceivedYear =
                                v.first == -1 ? null : v.first)))),
            Expanded(child: _ledgerTable(_orderedLedger(rows))),
            if (selected != null)
              Padding(
                  padding: const EdgeInsets.all(8),
                  child: Wrap(spacing: 8, children: [
                    TextButton(
                        onPressed: () =>
                            widget.onOpenInventory(selected.batch.id),
                        child: const Text('关联库存')),
                    TextButton(
                        onPressed: () => widget.onOpenOrders(selected.batch.id),
                        child: const Text('关联运单')),
                  ])),
          ]));

  Widget _ledgerTable(List<InventoryDetailRow> rows) =>
      LayoutBuilder(builder: (context, bounds) {
        const columns = [
          'code',
          'batch',
          'date',
          'received',
          'initial',
          'boxes',
          'current',
          'location'
        ];
        const labels = [
          '产品编号',
          '批号',
          '日期批号',
          '入库日期',
          '入库箱数',
          '实物箱数',
          '实物件数',
          '库位'
        ];
        const body = TextStyle(fontSize: 16);
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final widths = [88.0, 102.0, 108.0, 128.0, 112.0, 112.0, 88.0, 112.0]
            .map((v) => v * scale)
            .toList();
        final minimum = widths.fold<double>(0, (n, w) => n + w);
        final total = math.max(minimum, bounds.maxWidth);
        widths[columns.indexOf('location')] += total - minimum;
        Widget cell(int column, Key key, Widget child) => SizedBox(
            key: key,
            width: widths[column],
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Align(
                    alignment: const {'initial', 'boxes', 'current'}
                            .contains(columns[column])
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: child)));
        Widget value(String text) => _clippedBaseValue(
            text,
            Text(text,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: body),
            style: body);
        Widget heading(int i) {
          final column = columns[i];
          final sortable =
              const {'received', 'initial', 'boxes'}.contains(column);
          final active = _ledgerSort == column;
          final text = Text(labels[i],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: body.copyWith(
                  fontWeight: FontWeight.w600,
                  color: active ? colors.primary : colors.onSurface));
          if (!sortable) return text;
          final label = labels[i];
          final state = active ? (_ledgerAscending ? '升序' : '降序') : '默认';
          return Tooltip(
              message: '排序',
              child: InkWell(
                  onTap: () => _sortLedger(column),
                  child: Semantics(
                      button: true,
                      label: '$label排序',
                      value: state,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(child: text),
                        const SizedBox(width: 4),
                        Icon(Icons.swap_vert,
                            size: 16,
                            color: active
                                ? colors.primary
                                : colors.onSurfaceVariant),
                      ]))));
        }

        return Scrollbar(
            controller: _ledgerHorizontal,
            thumbVisibility: true,
            scrollbarOrientation: ScrollbarOrientation.bottom,
            notificationPredicate: (n) =>
                n.depth == 0 && n.metrics.axis == Axis.horizontal,
            child: SingleChildScrollView(
                controller: _ledgerHorizontal,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                    width: total,
                    height: bounds.maxHeight,
                    child: Column(children: [
                      Container(
                          height: math.max(36, 28 * scale),
                          color: colors.surfaceContainerLow,
                          child: Row(children: [
                            for (var i = 0; i < columns.length; i++)
                              cell(
                                  i,
                                  ValueKey('base-ledger-heading-${columns[i]}'),
                                  heading(i)),
                          ])),
                      Expanded(
                          child: ListView.builder(
                              primary: false,
                              key: const ValueKey('base-batch-rows'),
                              padding: const EdgeInsets.only(bottom: 8),
                              itemCount: rows.length,
                              itemBuilder: (context, i) {
                                final r = rows[i];
                                final id = r.batch.id;
                                final cells = [
                                  value(r.product.code),
                                  _clippedBaseValue(
                                      r.batch.actualBatch,
                                      BatchCodeText(
                                          database: widget.database,
                                          productCode: r.product.code,
                                          dateBatch: r.batch.dateBatch,
                                          batch: r.batch.actualBatch,
                                          style: body),
                                      style: body),
                                  value(r.batch.dateBatch),
                                  value(r.batch.receivedAt == null
                                      ? '—'
                                      : desktopDate(r.batch.receivedAt!)),
                                  Text('${r.batch.initialBoxes}', style: body),
                                  Text('${r.currentBoxes}', style: body),
                                  Text('${r.totalPieces}', style: body),
                                  value(r.batch.location ?? '—'),
                                ];
                                return Material(
                                    color: _batch == id
                                        ? colors.primaryContainer
                                        : colors.surface,
                                    child: InkWell(
                                        key: ValueKey('base-batch-$id'),
                                        onTap: () => _choose(
                                            product: r.product.id, batch: id),
                                        child: SizedBox(
                                            height: math.max(42, 30 * scale),
                                            child: Row(children: [
                                              for (var j = 0;
                                                  j < columns.length;
                                                  j++)
                                                cell(
                                                    j,
                                                    ValueKey(
                                                        'base-ledger-${columns[j]}-$id'),
                                                    cells[j]),
                                            ]))));
                              })),
                    ]))));
      });

  Widget _split(Widget ledger, Widget editor) =>
      LayoutBuilder(builder: (context, bounds) {
        const gap = 12.0, minLedger = 252.0, minEditor = 340.0;
        final horizontal = bounds.maxWidth >= minLedger + minEditor + gap;
        final maximum = math.min(960.0, bounds.maxWidth - minLedger - gap);
        double visibleWidth() =>
            (widget.task.baseEditorWidth ?? _defaultEditorWidth)
                .clamp(minEditor, maximum);
        void resize(double dx) {
          final next = (visibleWidth() - dx).clamp(minEditor, maximum);
          if (next != visibleWidth()) {
            setState(() => widget.task.baseEditorWidth = next);
          }
        }

        final colors = Theme.of(context).colorScheme;
        return Flex(
            direction: horizontal ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: ledger),
              if (horizontal)
                Focus(
                    onFocusChange: (v) => setState(() => _splitterFocused = v),
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      final key = event.logicalKey;
                      if (key != LogicalKeyboardKey.arrowLeft &&
                          key != LogicalKeyboardKey.arrowRight) {
                        return KeyEventResult.ignored;
                      }
                      resize(key == LogicalKeyboardKey.arrowLeft ? -16 : 16);
                      unawaited(_persistEditorWidth());
                      return KeyEventResult.handled;
                    },
                    child: Tooltip(
                        message: '拖动或按左右方向键调整编辑区宽度',
                        child: MouseRegion(
                            cursor: SystemMouseCursors.resizeColumn,
                            child: GestureDetector(
                                key: const ValueKey('base-editor-splitter'),
                                behavior: HitTestBehavior.opaque,
                                onHorizontalDragUpdate: (d) =>
                                    resize(d.delta.dx),
                                onHorizontalDragEnd: (_) =>
                                    unawaited(_persistEditorWidth()),
                                onHorizontalDragCancel: () =>
                                    unawaited(_persistEditorWidth()),
                                child: SizedBox(
                                    width: gap,
                                    child: Center(
                                        child: Container(
                                            width: 3,
                                            height: 32,
                                            decoration: BoxDecoration(
                                                color: _splitterFocused
                                                    ? colors.primary
                                                    : colors.outlineVariant,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                        2)))))))))
              else
                const SizedBox(height: gap),
              SizedBox(
                  width: horizontal ? visibleWidth() : null,
                  height: horizontal
                      ? null
                      : math.max(0, (bounds.maxHeight - gap) * .58),
                  child: editor),
            ]);
      });

  @override
  Widget build(BuildContext context) => StreamBuilder<
          (List<Product>, List<InventoryDetailRow>)>(
      stream: _rows,
      builder: (context, s) {
        if (s.hasError) {
          return Center(
              child: TextButton(
                  onPressed: () => setState(_load),
                  child: const Text('入库详情读取失败，重试')));
        }
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final (products, all) = s.data!;
        _receiptYears = all
            .map((r) => r.batch.receivedAt?.year)
            .whereType<int>()
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
        // Keep a chosen year visible if a live stock/receipt edit empties it.
        if (_receivedYear != null &&
            _receivedYear! > 0 &&
            !_receiptYears.contains(_receivedYear)) {
          _receiptYears.add(_receivedYear!);
          _receiptYears.sort((a, b) => b.compareTo(a));
        }
        final selected = all.where((r) => r.batch.id == _batch).firstOrNull;
        final product = products.where((p) => p.id == _product).firstOrNull ??
            selected?.product;
        final rows = all
            .where((r) =>
                (_product == null || r.product.id == _product) &&
                [
                  r.product.code,
                  r.product.name,
                  r.batch.actualBatch,
                  r.batch.dateBatch,
                  r.batch.location ?? '',
                  r.batch.remark ?? ''
                ].join(' ').contains(_search))
            .where((r) =>
                _stockFilter == '全部' ||
                (_stockFilter == '有库存'
                    ? r.currentBoxes > 0
                    : r.currentBoxes == 0))
            .where((r) =>
                _receivedYear == null ||
                (_receivedYear == 0
                    ? r.batch.receivedAt == null
                    : r.batch.receivedAt?.year == _receivedYear))
            .toList();
        final catalog = products
            .where((p) => [p.code, p.name].join(' ').contains(_search))
            .toList();
        final entry = selected == null
            ? null
            : BaseInfoEntry(
                product: selected.product,
                batch: selected.batch,
                currentBoxes: selected.currentBoxes);
        return LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 1100;
          return Padding(
              key: const ValueKey('desktop-base-workspace'),
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (_notice != null)
                                    Text(_notice!,
                                        style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary)),
                                  Text('入库详情',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge),
                                  SizedBox(
                                      width: 280,
                                      child: TextFormField(
                                          initialValue: _search,
                                          key: const ValueKey('base-search'),
                                          decoration: const InputDecoration(
                                              labelText: '产品、批号、库位、备注',
                                              prefixIcon: Icon(Icons.search)),
                                          onChanged: (v) => setState(() {
                                                _search = v.trim();
                                                widget.task.baseQuery = _search;
                                              }))),
                                  IconButton(
                                      tooltip: '刷新资料',
                                      onPressed: () => setState(_load),
                                      icon: const Icon(Icons.refresh)),
                                ]))),
                    const SizedBox(height: 12),
                    Wrap(spacing: 12, runSpacing: 8, children: [
                      _metric(
                          context,
                          '筛选实物件数',
                          rows
                              .fold<int>(0, (n, r) => n + r.totalPieces)
                              .toString(),
                          '含占用和冻结'),
                      _metric(
                          context, '批号数量', rows.length.toString(), '当前产品与筛选范围'),
                      _metric(
                          context,
                          '冻结箱数',
                          rows
                              .fold<int>(0, (n, r) => n + r.frozenBoxes)
                              .toString(),
                          ''),
                    ]),
                    const SizedBox(height: 12),
                    if (_error != null)
                      Padding(
                          padding: const EdgeInsets.all(8),
                          child: Semantics(
                              liveRegion: true,
                              child: Text(_error!,
                                  style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .error)))),
                    if (!wide) ...[
                      _catalog(catalog, product, wide: false),
                      const SizedBox(height: 12),
                    ],
                    Expanded(
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                          if (wide) ...[
                            _catalog(catalog, product, wide: true),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                              child: _split(
                            _ledger(rows, selected, product),
                            _batch != null && entry == null
                                ? const Card(
                                    child: Center(
                                        child: Text('选中批号已不存在，请刷新后重新选择')))
                                : DesktopBaseEditor(
                                    key: ValueKey(
                                        'base-editor-${_batch ?? 'new'}-$_revision'),
                                    database: widget.database,
                                    task: widget.task,
                                    entry: entry,
                                    product: product,
                                    productTs: all.any((r) =>
                                        r.product.id == product?.id &&
                                        r.batch.tsRequired),
                                    onSaved: _saved,
                                    onCancel: () {
                                      widget.task.drafts.remove(
                                          'base-editor-${_batch ?? 'new'}');
                                      setState(() => _revision++);
                                    }),
                          )),
                        ])),
                  ]));
        });
      });
}

// Reveal only text that is actually clipped, not a duplicate of visible cells.
Widget _clippedBaseValue(String text, Widget child,
        {TextStyle? style, int maxLines = 1}) =>
    LayoutBuilder(builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(
            text: text, style: DefaultTextStyle.of(context).style.merge(style)),
        maxLines: maxLines,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final clipped = painter.didExceedMaxLines;
      painter.dispose();
      return clipped ? Tooltip(message: text, child: child) : child;
    });
