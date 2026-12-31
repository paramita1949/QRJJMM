import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'desktop_dates.dart';
import 'desktop_workspaces.dart';
import 'desktop_order_detail.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'dart:math' as math;
import 'dart:convert';
import 'desktop_preferences.dart';

class DesktopOutboundRow {
  DesktopOutboundRow(
      this.orderId,
      this.batchId,
      this.date,
      this.waybill,
      this.merchant,
      this.product,
      this.productCode,
      this.actualBatch,
      this.dateBatch,
      this.boxes);
  final int? orderId;
  final int batchId, boxes;
  final DateTime date;
  final String waybill, merchant, product, productCode, actualBatch, dateBatch;
}

Future<List<DesktopOutboundRow>> desktopOutboundRows(
    AppDatabase db, DateTimeRange? range,
    {String search = ''}) async {
  final where = ['m.type = ?'];
  final vars = <Variable>[Variable.withInt(StockMovementType.orderOut.index)];
  if (range != null) {
    where.add('m.movement_date >= ? AND m.movement_date < ?');
    vars.addAll([
      Variable.withDateTime(desktopDay(range.start)),
      Variable.withDateTime(
          DateTime(range.end.year, range.end.month, range.end.day + 1))
    ]);
  }
  if (search.trim().isNotEmpty) {
    where.add(
        "(instr(COALESCE(o.waybill_no,''),?)>0 OR instr(COALESCE(o.merchant_name,''),?)>0 OR instr(p.name,?)>0 OR instr(p.code,?)>0 OR instr(b.actual_batch,?)>0 OR instr(b.date_batch,?)>0)");
    vars.addAll(List.generate(6, (_) => Variable.withString(search.trim())));
  }
  final rows = await db
      .customSelect(
          '''SELECT m.order_id,m.batch_id,m.movement_date,o.waybill_no,o.merchant_name,
    p.name,p.code,b.actual_batch,b.date_batch,SUM(m.boxes) AS boxes FROM stock_movements m
    JOIN batches b ON b.id=m.batch_id JOIN products p ON p.id=b.product_id LEFT JOIN orders o ON o.id=m.order_id
    WHERE ${where.join(' AND ')} GROUP BY m.order_id,m.batch_id,m.movement_date
    ORDER BY m.movement_date DESC,m.order_id DESC''',
          variables: vars,
          readsFrom: {db.stockMovements, db.orders, db.batches, db.products})
      .get();
  final grouped = <String, DesktopOutboundRow>{};
  for (final r in rows) {
    final orderId = r.readNullable<int>('order_id'),
        batchId = r.read<int>('batch_id'),
        date = r.read<DateTime>('movement_date');
    final key = '${orderId ?? 0}-$batchId-${desktopDate(date)}';
    final previous = grouped[key];
    grouped[key] = DesktopOutboundRow(
        orderId,
        batchId,
        date,
        r.readNullable<String>('waybill_no') ?? '运单已删除',
        r.readNullable<String>('merchant_name') ?? '',
        r.read<String>('name'),
        r.read<String>('code'),
        r.read<String>('actual_batch'),
        r.read<String>('date_batch'),
        r.read<int>('boxes') + (previous?.boxes ?? 0));
  }
  return grouped.values.toList();
}

class _DesktopOutboundTable extends StatefulWidget {
  const _DesktopOutboundTable(
      {required this.database,
      required this.rows,
      required this.selected,
      required this.onSelect,
      required this.onOpenBatch,
      required this.onOpenOrder,
      required this.onHover,
      required this.hoveredWaybill});
  final AppDatabase database;
  final List<DesktopOutboundRow> rows;
  final int? selected;
  final ValueChanged<int> onSelect, onOpenBatch;
  final ValueChanged<int>? onOpenOrder;
  final ValueChanged<String?> onHover;
  final ValueListenable<String?> hoveredWaybill;
  @override
  State<_DesktopOutboundTable> createState() => _DesktopOutboundTableState();
}

class _DesktopOutboundTableState extends State<_DesktopOutboundTable> {
  final _horizontal = ScrollController();
  static const _fields = [
    'date',
    'waybill',
    'merchant',
    'code',
    'batch',
    'dateBatch',
    'boxes',
    'actions'
  ];
  static const _labels = ['出库日期', '运单号', '商家', '产品码', '批号', '日期批号', '箱数', '操作'];
  @override
  void dispose() {
    _horizontal.dispose();
    super.dispose();
  }

  List<String> _values(DesktopOutboundRow r) => [
        desktopDate(r.date),
        r.waybill,
        r.merchant,
        r.productCode,
        r.actualBatch,
        r.dateBatch,
        '${r.boxes}',
        ''
      ];
  String _group(DesktopOutboundRow r) => r.orderId == null
      ? 'missing-${r.batchId}-${desktopDate(r.date)}'
      : r.waybill;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final style = theme.textTheme.bodyMedium!,
        heading = style.copyWith(fontWeight: FontWeight.w600);
    final codeStyle = style.copyWith(
        fontFamily: 'Consolas', fontSize: 16, fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    Size measure(String value, TextStyle textStyle) {
      final painter = TextPainter(
          text: TextSpan(text: value, style: textStyle),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1)
        ..layout();
      final size = painter.size;
      painter.dispose();
      return size;
    }

    final values = widget.rows.map(_values).toList();
    final widths = <double>[];
    const minimums = [104.0, 120.0, 140.0, 100.0, 112.0, 104.0, 64.0, 128.0];
    for (var column = 0; column < _fields.length; column++) {
      var width = math.max(
          minimums[column], measure(_labels[column], heading).width + 24);
      for (final row in values) {
        var content = measure(
                    row[column],
                    column == 3 || column == 4 || column == 5
                        ? codeStyle.copyWith(fontWeight: FontWeight.w700)
                        : style)
                .width +
            24;
        if (column == 2) content = math.min(content, 220 * scaler.scale(1));
        width = math.max(width, content);
      }
      widths.add(width.ceilToDouble());
    }
    final rowHeight = math.max(
        48.0,
        math.max(measure('国Ag', style).height,
                measure('国Ag', codeStyle).height) +
            16);
    final days = <String, List<(DesktopOutboundRow, int)>>{};
    for (var i = 0; i < widget.rows.length; i++) {
      (days[desktopDate(widget.rows[i].date)] ??= []).add((widget.rows[i], i));
    }
    final items = <(String?, DesktopOutboundRow?, int, int)>[];
    for (final day in days.entries) {
      if (days.length > 1) {
        items.add((
          day.key,
          null,
          -1,
          day.value.fold<int>(0, (n, r) => n + r.$1.boxes)
        ));
      }
      for (final row in day.value) {
        items.add((null, row.$1, row.$2, 0));
      }
    }
    return LayoutBuilder(builder: (context, constraints) {
      final baseWidth = widths.fold<double>(0, (n, w) => n + w);
      if (baseWidth < constraints.maxWidth) {
        final extra = ((constraints.maxWidth - baseWidth) / widths.length)
            .clamp(0.0, 32.0);
        for (var i = 0; i < widths.length; i++) {
          widths[i] += extra;
        }
      }
      final tableWidth = widths.fold<double>(0, (n, w) => n + w);
      Widget cell(int column, Widget child, {int? index}) => Container(
          key: ValueKey(index == null
              ? 'calendar-header-${_fields[column]}'
              : 'calendar-cell-${_fields[column]}-$index'),
          width: widths[column],
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
              border: Border(
                  right: BorderSide(
                      color: colors.outlineVariant.withValues(alpha: .6),
                      width: .5))),
          child: child);
      Widget textCell(int column, String value) => Tooltip(
          message: value,
          child: Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: column == 3 || column == 5 ? codeStyle : style));
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
            child: Scrollbar(
                controller: _horizontal,
                thumbVisibility: true,
                notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
                child: SingleChildScrollView(
                    key: const PageStorageKey('calendar-horizontal-scroll'),
                    controller: _horizontal,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                        key: const ValueKey('calendar-table'),
                        width: tableWidth,
                        height: constraints.maxHeight,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                  height: rowHeight,
                                  color: colors.surfaceContainerLow,
                                  child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (var i = 0; i < _fields.length; i++)
                                          cell(
                                              i,
                                              Text(_labels[i],
                                                  maxLines: 1,
                                                  style: heading,
                                                  textAlign: TextAlign.center))
                                      ])),
                              Expanded(
                                  child: widget.rows.isEmpty
                                      ? const Center(
                                          child: Text('此时间范围没有出库，调整时间或搜索历史'))
                                      : ListView.builder(
                                          key: const PageStorageKey(
                                              'desktop-outbound-rows'),
                                          itemCount: items.length,
                                          itemBuilder: (context, index) {
                                            final (
                                              day,
                                              row,
                                              originalIndex,
                                              boxes
                                            ) = items[index];
                                            if (day != null) {
                                              return Container(
                                                  key: ValueKey(
                                                      'calendar-day-$day'),
                                                  color: colors
                                                      .surfaceContainerLow,
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 12,
                                                      vertical: 8),
                                                  child: Text(
                                                      '$day · 出库 $boxes 箱',
                                                      style: heading));
                                            }
                                            final r = row!,
                                                rowValues = _values(r),
                                                group = _group(r);
                                            final yellow = theme.brightness ==
                                                    Brightness.dark
                                                ? const Color(0xFF514321)
                                                : const Color(0xFFFFF4C2);
                                            final baseColor = widget.selected !=
                                                        null &&
                                                    widget.selected == r.orderId
                                                ? colors.primaryContainer
                                                : originalIndex.isEven
                                                    ? colors.surface
                                                    : colors
                                                        .surfaceContainerLowest;
                                            return _DesktopOutboundHoverRow(
                                                group: group,
                                                onHover: widget.onHover,
                                                hoveredWaybill:
                                                    widget.hoveredWaybill,
                                                baseColor: baseColor,
                                                hoverColor: yellow,
                                                surfaceKey: ValueKey(
                                                    'calendar-row-surface-$originalIndex'),
                                                child: InkWell(
                                                    key: ValueKey(
                                                        'desktop-outbound-${r.orderId}-$originalIndex'),
                                                    hoverColor:
                                                        Colors.transparent,
                                                    onTap: r.orderId == null
                                                        ? null
                                                        : () => widget.onSelect(
                                                            r.orderId!),
                                                    child: Container(
                                                        height: rowHeight,
                                                        decoration: BoxDecoration(
                                                            border: Border(
                                                                bottom: BorderSide(
                                                                    color: colors
                                                                        .outlineVariant,
                                                                    width:
                                                                        .5))),
                                                        child: Row(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .stretch,
                                                            children: [
                                                              for (var i = 0;
                                                                  i <
                                                                      _fields
                                                                          .length;
                                                                  i++)
                                                                if (i == 3)
                                                                  Tooltip(
                                                                      message: r
                                                                          .product,
                                                                      child: cell(
                                                                          i,
                                                                          Text(r.productCode,
                                                                              maxLines:
                                                                                  1,
                                                                              style:
                                                                                  codeStyle,
                                                                              textAlign: TextAlign
                                                                                  .center),
                                                                          index:
                                                                              originalIndex))
                                                                else
                                                                  cell(
                                                                      i,
                                                                      i == 7
                                                                          ? Row(
                                                                              mainAxisAlignment: MainAxisAlignment.center,
                                                                              children: [
                                                                                  IconButton(tooltip: '关联批号库存', onPressed: () => widget.onOpenBatch(r.batchId), icon: const Icon(Icons.inventory_2_outlined, size: 18)),
                                                                                  if (widget.onOpenOrder != null && r.orderId != null) IconButton(tooltip: '进入订单工作区', onPressed: () => widget.onOpenOrder!(r.orderId!), icon: const Icon(Icons.open_in_full, size: 18))
                                                                                ])
                                                                          : i == 4 && r.actualBatch.isNotEmpty
                                                                              ? BatchCodeText(database: widget.database, productCode: r.productCode, dateBatch: r.dateBatch, batch: r.actualBatch, style: codeStyle)
                                                                              : textCell(i, rowValues[i]),
                                                                      index: originalIndex)
                                                            ]))));
                                          }))
                            ]))))),
      ]);
    });
  }
}

class _DesktopOutboundHoverRow extends StatefulWidget {
  const _DesktopOutboundHoverRow({
    required this.group,
    required this.onHover,
    required this.hoveredWaybill,
    required this.baseColor,
    required this.hoverColor,
    required this.surfaceKey,
    required this.child,
  });

  final String group;
  final ValueChanged<String?> onHover;
  final ValueListenable<String?> hoveredWaybill;
  final Color baseColor;
  final Color hoverColor;
  final Key surfaceKey;
  final Widget child;

  @override
  State<_DesktopOutboundHoverRow> createState() =>
      _DesktopOutboundHoverRowState();
}

class _DesktopOutboundHoverRowState extends State<_DesktopOutboundHoverRow> {
  void _setHovered(bool value) {
    widget.onHover(value ? widget.group : null);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: ValueListenableBuilder<String?>(
          valueListenable: widget.hoveredWaybill,
          child: widget.child,
          builder: (context, hoveredWaybill, child) => Material(
              key: widget.surfaceKey,
              color: hoveredWaybill == widget.group
                  ? widget.hoverColor
                  : widget.baseColor,
              child: child)));
}

class DesktopOutboundCalendar extends StatefulWidget {
  const DesktopOutboundCalendar(
      {super.key,
      required this.database,
      required this.task,
      required this.onOpenOrder,
      required this.onOpenBatch,
      this.preferenceStore});
  final DesktopPreferenceStore? preferenceStore;
  final AppDatabase database;
  final DesktopTaskContext task;
  final ValueChanged<int> onOpenOrder, onOpenBatch;
  @override
  State<DesktopOutboundCalendar> createState() =>
      _DesktopOutboundCalendarState();
}

class _DesktopOutboundCalendarState extends State<DesktopOutboundCalendar> {
  late final _panelStore =
      widget.preferenceStore ?? FileDesktopPreferenceStore();
  Rect? _panelRect;
  bool _panelEdited = false;
  bool _panelSaveFailed = false;
  Future<void> _panelWrites = Future.value();

  Future<void> _restorePanel() async {
    try {
      final text = await _panelStore.read('calendar_panel');
      if (!mounted || _panelEdited || text == null) return;
      final data = jsonDecode(text);
      if (data is! Map<String, dynamic>) return;
      final values =
          ['left', 'top', 'width', 'height'].map((key) => data[key]).toList();
      if (values.any((value) => value is! num || !value.isFinite)) return;
      final numbers = values.cast<num>();
      if (numbers[2] <= 0 || numbers[3] <= 0) return;
      setState(() => _panelRect = Rect.fromLTWH(numbers[0].toDouble(),
          numbers[1].toDouble(), numbers[2].toDouble(), numbers[3].toDouble()));
    } catch (_) {
      // Missing or damaged layout preferences never block outbound operations.
    }
  }

  void _rememberPanel(Rect rect) {
    _panelEdited = true;
    _panelRect = rect;
    final document = jsonEncode({
      'left': rect.left,
      'top': rect.top,
      'width': rect.width,
      'height': rect.height
    });
    // Serialize completed gestures; never write on every pointer update.
    _panelWrites = _panelWrites.then((_) async {
      await _panelStore.write('calendar_panel', document);
      if (mounted && _panelSaveFailed) setState(() => _panelSaveFailed = false);
    }).catchError((Object error) {
      if (mounted) {
        setState(() => _panelSaveFailed = true);
      }
    });
  }

  late Future<(List<DesktopOutboundRow>, int)> _future;
  final _search = TextEditingController();
  bool _history = false;
  final ValueNotifier<String?> _hoverWaybill = ValueNotifier(null);
  DateTimeRange get _range =>
      widget.task.calendarDateRange ??
      DateTimeRange(
          start: desktopDay(DateTime.now()), end: desktopDay(DateTime.now()));
  @override
  void initState() {
    super.initState();
    _history = widget.task.calendarHistory;
    _search.text = widget.task.calendarQuery;
    _restorePanel();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _hoverWaybill.dispose();
    super.dispose();
  }

  void _load() {
    final range = _range;
    _future = () async {
      final rows = await desktopOutboundRows(
          widget.database, _history ? null : range,
          search: _search.text);
      if (!rows.any((r) => r.orderId == widget.task.calendarSelectedOrderId)) {
        widget.task.calendarSelectedOrderId = null;
      }
      final day = desktopDay(range.start);
      final pieces = await StockDao(widget.database).totalInventoryPiecesAt(
          DateTime(day.year, day.month, day.day, 23, 59, 59));
      return (rows, pieces);
    }();
  }

  void _change(DateTimeRange? r) {
    setState(() {
      widget.task.calendarDateRange = r ??
          DateTimeRange(
              start: desktopDay(DateTime.now()),
              end: desktopDay(DateTime.now()));
      _load();
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 1100;
        final colors = Theme.of(context).colorScheme;
        return Padding(
            padding: const EdgeInsets.all(16),
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (wide) ...[
                SizedBox(
                    width: 320,
                    child: Card(
                        key: const ValueKey('desktop-calendar-time'),
                        margin: EdgeInsets.zero,
                        child: SingleChildScrollView(
                            child: DesktopDatePanel(
                                value: _range,
                                title: '出库时间 · 按流水日期',
                                showDayNavigation: true,
                                allowAll: false,
                                showInputs: false,
                                onApply: _change)))),
                const SizedBox(width: 16)
              ],
              Expanded(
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
                                  Text('出库日历',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge),
                                  if (_panelSaveFailed)
                                    Text('关联面板位置保存失败，请重新移动后重试',
                                        style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error)),
                                  if (!wide)
                                    DesktopDateControl(
                                        key: const ValueKey(
                                            'desktop-calendar-time'),
                                        value: _range,
                                        label: '出库日期',
                                        showDayNavigation: true,
                                        allowAll: false,
                                        showInputs: false,
                                        onChanged: _change),
                                  SizedBox(
                                      width: 280,
                                      child: TextField(
                                          key: const ValueKey(
                                              'desktop-calendar-search'),
                                          controller: _search,
                                          decoration: const InputDecoration(
                                              labelText: '运单／商家／产品／批号',
                                              prefixIcon: Icon(Icons.search)),
                                          onChanged: (v) => setState(() {
                                                widget.task.calendarQuery = v;
                                                _load();
                                              }))),
                                  FilterChip(
                                      label: const Text('搜索全部历史'),
                                      showCheckmark: false,
                                      selectedColor: colors.primary,
                                      backgroundColor:
                                          colors.surfaceContainerLow,
                                      labelStyle: TextStyle(
                                          color: _history
                                              ? colors.onPrimary
                                              : colors.onSurface,
                                          fontWeight: FontWeight.w600),
                                      side: BorderSide(
                                          color: _history
                                              ? colors.primary
                                              : colors.outlineVariant),
                                      selected: _history,
                                      onSelected: (v) => setState(() {
                                            _history = v;
                                            widget.task.calendarHistory = v;
                                            _load();
                                          })),
                                  IconButton(
                                      tooltip: '刷新出库',
                                      onPressed: () => setState(_load),
                                      icon: const Icon(Icons.refresh)),
                                ]))),
                    const SizedBox(height: 12),
                    Expanded(
                        child: FutureBuilder<(List<DesktopOutboundRow>, int)>(
                            future: _future,
                            builder: (context, s) {
                              if (s.hasError) {
                                return Center(
                                    child: TextButton(
                                        onPressed: () => setState(_load),
                                        child: const Text('出库读取失败，点击重试')));
                              }
                              if (!s.hasData) {
                                return const Center(
                                    child: CircularProgressIndicator());
                              }
                              final (rows, pieces) = s.data!;
                              final selected =
                                  widget.task.calendarSelectedOrderId;
                              final list = Card(
                                  margin: EdgeInsets.zero,
                                  child: Column(children: [
                                    Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Row(children: [
                                          Expanded(
                                              child: Text(
                                                  "${_history ? '全部历史' : desktopRangeText(_range)} · 出库 ${rows.fold<int>(0, (n, r) => n + r.boxes)} 箱")),
                                          Flexible(
                                              child: Align(
                                                  alignment:
                                                      Alignment.centerRight,
                                                  child: ValueListenableBuilder<
                                                          String?>(
                                                      valueListenable:
                                                          _hoverWaybill,
                                                      builder: (context,
                                                          hoveredWaybill, _) {
                                                        final group = rows
                                                            .where((r) => hoveredWaybill !=
                                                                    null
                                                                ? r.waybill ==
                                                                    hoveredWaybill
                                                                : selected !=
                                                                        null &&
                                                                    r.orderId ==
                                                                        selected)
                                                            .toList();
                                                        return Text(
                                                            group.isEmpty
                                                                ? ''
                                                                : '运单 ${group.first.waybill} · ${group.length} 行 · 合计 ${group.fold<int>(0, (n, row) => n + row.boxes)} 箱',
                                                            key: const ValueKey(
                                                                'calendar-order-summary'),
                                                            style: Theme.of(
                                                                    context)
                                                                .textTheme
                                                                .labelLarge);
                                                      }))),
                                          const SizedBox(width: 12),
                                          IconButton(
                                              tooltip: '复制出库日报',
                                              onPressed: () async {
                                                final lines = [
                                                  '出库日期\t运单号\t商家\t产品码\t品名\t批号\t日期批号\t箱数',
                                                  ...rows.map((r) =>
                                                      '${desktopDate(r.date)}\t${r.waybill}\t${r.merchant}\t${r.productCode}\t${r.product}\t${r.actualBatch}\t${r.dateBatch}\t${r.boxes}')
                                                ];
                                                await Clipboard.setData(
                                                    ClipboardData(
                                                        text:
                                                            lines.join('\n')));
                                                if (context.mounted) {
                                                  DesktopNotice.of(context)
                                                      .showSnackBar(
                                                          const SnackBar(
                                                              content: Text(
                                                                  '出库日报已复制')));
                                                }
                                              },
                                              icon: const Icon(Icons.copy))
                                        ])),
                                    Expanded(
                                        child: _DesktopOutboundTable(
                                            database: widget.database,
                                            rows: rows,
                                            selected: selected,
                                            onHover: (value) =>
                                                _hoverWaybill.value = value,
                                            hoveredWaybill: _hoverWaybill,
                                            onSelect: (id) => setState(() =>
                                                widget.task
                                                        .calendarSelectedOrderId =
                                                    id),
                                            onOpenBatch: widget.onOpenBatch,
                                            onOpenOrder: wide
                                                ? null
                                                : widget.onOpenOrder)),
                                    Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Text(
                                            '实物快照 ${desktopDate(_range.start)} 日末：$pieces 件',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall)),
                                  ]));
                              return Stack(fit: StackFit.expand, children: [
                                list,
                                if (selected != null)
                                  _CalendarFloatingPanel(
                                      savedRect: _panelRect,
                                      onChanged: _rememberPanel,
                                      onClose: () => setState(() => widget
                                          .task.calendarSelectedOrderId = null),
                                      onOpen: () =>
                                          widget.onOpenOrder(selected),
                                      child: DesktopOrderDetail(
                                          database: widget.database,
                                          task: widget.task,
                                          orderId: selected,
                                          onOpenBatch: widget.onOpenBatch,
                                          autoSelectFirstBatch: false,
                                          onFinished: (_) => setState(_load))),
                              ]);
                            })),
                  ])),
            ]));
      });
}

/// A movable, resizable layer; it never participates in the table's width budget.
class _CalendarFloatingPanel extends StatefulWidget {
  const _CalendarFloatingPanel(
      {required this.child,
      required this.onClose,
      required this.onOpen,
      required this.savedRect,
      required this.onChanged});
  final Rect? savedRect;
  final ValueChanged<Rect> onChanged;
  final Widget child;
  final VoidCallback onClose, onOpen;
  @override
  State<_CalendarFloatingPanel> createState() => _CalendarFloatingPanelState();
}

class _CalendarFloatingPanelState extends State<_CalendarFloatingPanel> {
  Rect? rect;
  Rect? origin;
  Offset? pointer;
  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, bounds) {
        final maxWidth = math.max(1.0, bounds.maxWidth - 24),
            maxHeight = math.max(1.0, bounds.maxHeight - 24);
        final minWidth = math.min(560.0, maxWidth);
        final initialWidth = math.min(820.0, maxWidth);
        var current = rect ??
            widget.savedRect ??
            Rect.fromLTWH(bounds.maxWidth - initialWidth - 12, 12, initialWidth,
                maxHeight);
        Rect fit(Rect value) {
          final w = value.width.clamp(minWidth, maxWidth),
              h = value.height
                  .clamp(math.min(240.0, maxHeight), maxHeight)
                  .toDouble();
          return Rect.fromLTWH(value.left.clamp(12, bounds.maxWidth - w - 12),
              value.top.clamp(12, bounds.maxHeight - h - 12), w, h);
        }

        current = fit(current);
        void begin(DragStartDetails d) {
          origin = current;
          pointer = d.globalPosition;
        }

        // End can arrive before the final pointer update has rebuilt the panel.
        void remember() => widget.onChanged(fit(rect ?? current));

        void update(DragUpdateDetails d, String mode) {
          final base = origin!, delta = d.globalPosition - pointer!;
          Rect next;
          if (mode == 'move') {
            next = base.shift(delta);
          } else if (mode == 'left') {
            final left =
                (base.left + delta.dx).clamp(12.0, base.right - minWidth);
            next = Rect.fromLTRB(left, base.top, base.right, base.bottom);
          } else {
            final right = (base.right + delta.dx)
                .clamp(base.left + minWidth, bounds.maxWidth - 12);
            next = Rect.fromLTRB(base.left, base.top, right, base.bottom);
          }
          setState(() => rect = next);
        }

        Widget handle(String side) => Positioned(
            top: 46,
            bottom: 0,
            left: side == 'left' ? 0 : null,
            right: side == 'right' ? 0 : null,
            width: 10,
            child: MouseRegion(
                cursor: SystemMouseCursors.resizeLeftRight,
                child: GestureDetector(
                    key: ValueKey('calendar-panel-resize-$side'),
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onPanStart: begin,
                    onPanUpdate: (d) => update(d, side),
                    onPanEnd: (_) => remember(),
                    onPanCancel: remember,
                    child: Center(
                        child: Container(
                            width: 3,
                            height: 32,
                            decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                                borderRadius: BorderRadius.circular(2)))))));
        return Stack(children: [
          Positioned.fromRect(
              rect: current,
              child: Material(
                  key: const ValueKey('calendar-floating-panel'),
                  elevation: 6,
                  shadowColor: Colors.black26,
                  color: Theme.of(context).colorScheme.surface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant)),
                  child: Focus(
                      autofocus: true,
                      onKeyEvent: (node, event) {
                        if (event is KeyDownEvent &&
                            event.logicalKey == LogicalKeyboardKey.escape) {
                          widget.onClose();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Stack(children: [
                        Column(children: [
                          GestureDetector(
                              key: const ValueKey('calendar-panel-drag'),
                              behavior: HitTestBehavior.opaque,
                              dragStartBehavior: DragStartBehavior.down,
                              onPanStart: begin,
                              onPanUpdate: (d) => update(d, 'move'),
                              onPanEnd: (_) => remember(),
                              onPanCancel: remember,
                              child: MouseRegion(
                                  cursor: SystemMouseCursors.move,
                                  child: Container(
                                      height: 48,
                                      padding: const EdgeInsets.only(
                                          left: 16, right: 8),
                                      decoration: BoxDecoration(
                                          border: Border(
                                              bottom: BorderSide(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .outlineVariant))),
                                      child: Row(children: [
                                        const Icon(Icons.receipt_long_outlined,
                                            size: 18),
                                        const SizedBox(width: 10),
                                        const Expanded(
                                            child: Text('关联运单',
                                                style: TextStyle(
                                                    fontWeight:
                                                        FontWeight.w600))),
                                        IconButton(
                                            tooltip: '展开或收窄关联面板',
                                            onPressed: () {
                                              final target = current.width <
                                                      maxWidth - 1
                                                  ? maxWidth
                                                  : math.min(820.0, maxWidth);
                                              setState(() => rect =
                                                  Rect.fromLTWH(
                                                      (current.right - target)
                                                          .clamp(
                                                              12,
                                                              bounds.maxWidth -
                                                                  target -
                                                                  12),
                                                      current.top,
                                                      target,
                                                      current.height));
                                              widget.onChanged(rect!);
                                            },
                                            icon: const Icon(
                                                Icons.swap_horiz_rounded,
                                                size: 18)),
                                        IconButton(
                                            tooltip: '进入订单工作区',
                                            onPressed: widget.onOpen,
                                            icon: const Icon(Icons.open_in_full,
                                                size: 18)),
                                        IconButton(
                                            tooltip: '关闭关联详情',
                                            onPressed: widget.onClose,
                                            icon: const Icon(Icons.close,
                                                size: 18))
                                      ])))),
                          Expanded(
                              child: LayoutBuilder(
                                  builder: (context, area) =>
                                      SingleChildScrollView(
                                          key:
                                              const ValueKey(
                                                  'calendar-panel-scroll'),
                                          child: SizedBox(
                                              height: math.max(
                                                  area.maxHeight,
                                                  MediaQuery.textScalerOf(
                                                          context)
                                                      .scale(660)),
                                              child: widget.child)))),
                        ]),
                        handle('left'),
                        handle('right')
                      ]))))
        ]);
      });
}
