import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'dart:math' as math;
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'desktop_line_table.dart';
import 'desktop_order_components.dart';
import 'desktop_scanner_manager.dart';
import 'desktop_order_labels.dart';
import 'package:qrscan_windows/features/qr/desktop_scanner_view.dart';
import 'package:qrscan_windows/features/base_info/base_info_scan_parser.dart';
import 'desktop_dates.dart';
import 'desktop_workspaces.dart';
import 'desktop_header_editor.dart';
import 'desktop_item_editor.dart';
import 'desktop_feedback.dart';
import 'desktop_status_badge.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/orders/order_completion_service.dart';

String nativeOrderStatus(OrderStatus s) => switch (s) {
      OrderStatus.pending => '待拣货',
      OrderStatus.picked => '已拣货',
      OrderStatus.done => '已出库'
    };

/// Desktop-only object panel. No mobile Scaffold, pop route, or second database.
class DesktopOrderDetail extends StatefulWidget {
  const DesktopOrderDetail(
      {super.key,
      required this.database,
      required this.orderId,
      required this.onFinished,
      this.onOpenBatch,
      this.task,
      this.autoSelectFirstBatch = true});
  final DesktopTaskContext? task;
  final ValueChanged<int>? onOpenBatch;
  final AppDatabase database;
  final int orderId;
  final ValueChanged<bool> onFinished;

  /// Order workspaces keep the historical first-line convenience selection.
  /// Calendar drill-downs intentionally start with the stock panel closed.
  final bool autoSelectFirstBatch;
  @override
  State<DesktopOrderDetail> createState() => _DesktopOrderDetailState();
}

class _DesktopOrderDetailState extends State<DesktopOrderDetail> {
  late Future<(OrderDetail, List<InventoryDetailRow>)> _future;
  int? _batchId;
  bool _busy = false;
  bool _editingHeader = false;
  bool _addingItem = false;
  int? _editingItemId;
  String? _error;
  String? _notice;
  @override
  void initState() {
    super.initState();
    _future = _load();
    _editingHeader =
        widget.task?.drafts.containsKey('order-header-${widget.orderId}') ??
            false;
    final prefix = 'item-editor-${widget.orderId}-';
    final draft =
        widget.task?.drafts.keys.where((k) => k.startsWith(prefix)).firstOrNull;
    if (draft != null) {
      final suffix = draft.substring(prefix.length);
      _addingItem = suffix == 'new';
      _editingItemId = int.tryParse(suffix);
    }
  }

  @override
  void didUpdateWidget(DesktopOrderDetail old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database || old.orderId != widget.orderId) {
      _batchId = null;
      _future = _load();
    }
  }

  Future<(OrderDetail, List<InventoryDetailRow>)> _load() async {
    final detail = await OrderDao(widget.database).orderDetail(widget.orderId),
        stock = StockDao(widget.database);
    final rows = <InventoryDetailRow>[];
    for (final line in detail.lines) {
      if (rows.any((r) => r.batch.id == line.batch.id)) continue;
      final reserved = await widget.database
          .customSelect('''SELECT COALESCE(SUM(i.boxes),0) AS n FROM order_items i
        JOIN orders o ON o.id=i.order_id WHERE i.batch_id=? AND o.status!=?''',
              variables: [
            Variable.withInt(line.batch.id),
            Variable.withInt(OrderStatus.done.index)
          ]).getSingle();
      rows.add(InventoryDetailRow(
          product: line.product,
          batch: line.batch,
          currentBoxes: await stock.currentBoxesForBatch(line.batch.id),
          frozenBoxes: line.batch.frozenBoxes,
          reservedBoxes: reserved.read<int>('n')));
    }
    return (detail, rows);
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _future = _load();
      });
    }
  }

  Future<void> _run(Future<void> Function() action,
      {bool refresh = true, String? success}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      widget.task?.businessSaving = true;
      _error = null;
      _notice = null;
    });
    try {
      await action();
      if (mounted && success != null) setState(() => _notice = success);
      if (mounted && refresh) _reload();
    } on InsufficientStockException {
      if (mounted) setState(() => _error = '库存不足，未能保存');
    } catch (_) {
      if (mounted) setState(() => _error = '操作失败，请重试');
    } finally {
      widget.task?.businessSaving = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) =>
              AlertDialog(title: Text(title), content: Text(body), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(action))
              ])) ??
      false;
  @override
  Widget build(BuildContext context) => FutureBuilder<
          (OrderDetail, List<InventoryDetailRow>)>(
      future: _future,
      builder: (context, s) {
        if (s.hasError) {
          return Center(
              child: TextButton.icon(
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh),
                  label: const Text('运单读取失败，点击重试')));
        }
        if (!s.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final (detail, stocks) = s.data!;
        // Preserve a valid manual selection; otherwise default to the first
        // visible order item (including after a selected item is removed).
        if (widget.autoSelectFirstBatch &&
            !detail.lines.any((line) => line.batch.id == _batchId)) {
          _batchId = detail.lines.firstOrNull?.batch.id;
        }
        if (_addingItem || _editingItemId != null) {
          final line = detail.lines
              .where((l) => l.item.id == _editingItemId)
              .firstOrNull;
          if (_addingItem || line != null) {
            return DesktopItemEditor(
                key: ValueKey(
                    'item-editor-${widget.orderId}-${_editingItemId?.toString() ?? 'new'}'),
                database: widget.database,
                detail: detail,
                line: line,
                task: widget.task,
                onOpenInventory: widget.onOpenBatch,
                onSaved: () {
                  setState(() {
                    _addingItem = false;
                    _editingItemId = null;
                  });
                  _reload();
                },
                onCancel: () => setState(() {
                      _addingItem = false;
                      _editingItemId = null;
                    }));
          }
        }
        final selected =
            stocks.where((r) => r.batch.id == _batchId).firstOrNull;
        return LayoutBuilder(builder: (context, c) {
          final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
          final available = math.max(1.0, c.maxWidth - 24);
          final sideWidth =
              math.min(360.0, math.min(320 * scale, available * .42));
          final tableWidth = desktopLineWidths(context, detail)
              .fold<double>(0, (sum, value) => sum + value);
          final desiredWidth =
              math.max(620 * scale, math.min(tableWidth + 2, 840 * scale));
          final primaryWidth = math.min(
              desiredWidth,
              math.max(
                  1.0, available - (selected == null ? 0 : sideWidth + 12)));
          // Text scaling and header drafts change the natural header height.
          // Short panels scroll the card instead of starving the table's
          // fixed header inside an Expanded with almost no remaining height.
          // Standard desktop text fits a shorter card: keep header and totals
          // visible, with scrolling owned by the item rows. Enlarged text
          // still needs the existing whole-card accessibility fallback.
          // Budget the actual card after the stock sidebar, not its parent.
          final scrollCard = primaryWidth < 500 ||
              c.maxHeight < (scale <= 1.1 ? 430 * scale : 520 * scale);
          final content = _content(detail,
              compactStock: null,
              tight: false,
              dense: c.maxHeight < 560,
              tableHeight: scrollCard ? math.max(240, c.maxHeight / 2) : null);
          return Padding(
              padding: const EdgeInsets.all(12),
              child: Stack(children: [
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(
                      width: primaryWidth,
                      child: scrollCard
                          ? SingleChildScrollView(
                              key: const ValueKey(
                                  'desktop-order-content-scroll'),
                              primary: false,
                              child: content)
                          : content),
                  if (selected != null) ...[
                    const SizedBox(width: 12),
                    SizedBox(
                        width: sideWidth,
                        child: SingleChildScrollView(
                            primary: false,
                            key: const ValueKey('desktop-stock-panel'),
                            child: Align(
                                alignment: Alignment.topCenter,
                                child: _stock(selected))))
                  ],
                ]),
                if (_editingHeader)
                  Align(
                      alignment: Alignment.topRight,
                      child: SizedBox(
                          width: math
                              .min(c.maxWidth - 24, 520 * scale)
                              .clamp(1.0, 560.0),
                          child: Material(
                              key: const ValueKey('desktop-order-editor-layer'),
                              elevation: 6,
                              color: Theme.of(context).colorScheme.surface,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outlineVariant)),
                              clipBehavior: Clip.antiAlias,
                              child: SingleChildScrollView(
                                  primary: false,
                                  child: DesktopOrderHeaderEditor(
                                      key: ValueKey(
                                          'desktop-order-header-${detail.order.id}'),
                                      database: widget.database,
                                      order: detail.order,
                                      task: widget.task,
                                      onSaved: () {
                                        setState(() => _editingHeader = false);
                                        _reload();
                                      },
                                      onCancel: () => setState(
                                          () => _editingHeader = false)))))),
              ]));
        });
      });
  Widget _headerEditButton() => IconButton(
      tooltip: '编辑订单',
      onPressed: _busy ? null : () => setState(() => _editingHeader = true),
      icon: const Icon(Icons.edit_outlined, size: 20));

  Future<void> _selectScanner(String selected) async {
    await _run(() async {
      final dao = OrderDao(widget.database);
      final current = (await dao.orderDetail(widget.orderId)).order;
      await dao.updateOrderBasic(
          orderId: current.id,
          waybillNo: current.waybillNo,
          merchantName: current.merchantName,
          orderDate: current.orderDate,
          scannerGun: selected.isEmpty ? null : selected);
    }, success: '扫码枪已保存');
  }

  Future<void> _scanLine() async {
    final value = await showDialog<String>(
        context: context,
        builder: (_) => const Dialog(
            child: SizedBox(
                width: 560,
                height: 480,
                child: DesktopScannerView(title: '扫码定位订单产品'))));
    if (!mounted || value == null) return;
    await _run(() async {
      final parsed = BaseInfoScanParser.extract(value);
      final detail =
          await OrderDao(widget.database).orderDetail(widget.orderId);
      final matches = detail.lines
          .where((l) =>
              parsed != null &&
              l.batch.actualBatch.toUpperCase() == parsed.batch &&
              (parsed.productCode == null ||
                  l.product.code.toUpperCase() ==
                      parsed.productCode!.toUpperCase()))
          .toList();
      if (matches.length != 1) {
        if (mounted) {
          setState(() => _error = matches.isEmpty
              ? '扫码内容未匹配当前订单产品，未修改拣货状态'
              : '批号对应多条明细，请按产品码及日期选择，未修改拣货状态');
        }
        return;
      }
      if (mounted) {
        setState(() {
          _batchId = matches.single.batch.id;
          _notice = '已定位产品 · 未修改拣货或出库状态';
        });
      }
    }, refresh: false);
  }

  Widget _content(OrderDetail d,
      {Widget? compactStock,
      bool dense = false,
      bool tight = false,
      double? tableHeight}) {
    final colors = Theme.of(context).colorScheme, o = d.order;
    final table = DesktopLineTable(
        database: widget.database,
        key: const ValueKey('desktop-line-table'),
        detail: d,
        selectedBatch: _batchId,
        busy: _busy,
        onSelect: (id) {
          setState(() => _batchId = id);
        },
        onPicked: (l, v) => _run(
            () => OrderDao(widget.database)
                .updateOrderItemPicked(itemId: l.item.id, isPicked: v),
            success: '拣货进度已更新 · 尚未扣减库存'),
        onEdit: _editLine);
    return Container(
        key: const ValueKey('desktop-order-primary-panel'),
        decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.outlineVariant)),
        child: Column(
            mainAxisSize:
                tableHeight == null ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: 16, vertical: dense ? 6 : 8),
                  child: LayoutBuilder(
                      builder: (context, bounds) => Row(
                              key:
                                  const ValueKey('desktop-order-header-inline'),
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                      Tooltip(
                                          message: o.merchantName,
                                          child: Text(o.merchantName,
                                              key: const ValueKey(
                                                  'desktop-merchant-title'),
                                              style: const TextStyle(
                                                  fontSize: 28,
                                                  fontWeight: FontWeight.w700),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis)),
                                      const SizedBox(height: 4),
                                      Wrap(
                                          spacing: 12,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(o.waybillNo,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                key: const ValueKey(
                                                    'desktop-order-waybill'),
                                                style: const TextStyle(
                                                    fontSize: 20,
                                                    fontWeight: FontWeight.w700,
                                                    fontFamily: 'Consolas')),
                                            Text(_date(o.orderDate),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall),
                                            DesktopStatusBadge(status: o.status)
                                          ])
                                    ])),
                                const SizedBox(width: 12),
                                ConstrainedBox(
                                    constraints: BoxConstraints(
                                        maxWidth:
                                            bounds.maxWidth < 500 ? 96 : 240),
                                    child: Wrap(children: [
                                      _headerEditButton(),
                                      IconButton(
                                          key: const ValueKey(
                                              'desktop-order-print'),
                                          tooltip: '打印标签',
                                          onPressed: _busy
                                              ? null
                                              : () => showDesktopOrderLabels(
                                                  context, d),
                                          icon: const Icon(Icons.print_outlined,
                                              size: 20)),
                                      IconButton(
                                          tooltip: '扫码定位产品',
                                          onPressed: _busy ? null : _scanLine,
                                          icon: const Icon(
                                              Icons.qr_code_scanner,
                                              size: 20)),
                                      IconButton(
                                          tooltip: '删除订单',
                                          onPressed: _busy
                                              ? null
                                              : () async {
                                                  if (await _confirm(
                                                          '删除订单',
                                                          '确认删除当前运单及其明细？相关出库流水将按原规则撤销。',
                                                          '删除') &&
                                                      mounted) {
                                                    await _run(() async {
                                                      await OrderDao(
                                                              widget.database)
                                                          .deleteOrder(
                                                              widget.orderId);
                                                      if (mounted) {
                                                        widget.onFinished(true);
                                                      }
                                                    }, refresh: false);
                                                  }
                                                },
                                          icon: const Icon(Icons.delete_outline,
                                              size: 18)),
                                      IconButton(
                                          tooltip: '刷新当前运单',
                                          onPressed: _busy ? null : _reload,
                                          icon: const Icon(Icons.refresh,
                                              size: 18)),
                                    ]))
                              ]))),
              const Divider(height: 1),
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                  child: Wrap(spacing: 16, runSpacing: 6, children: [
                    if (o.remark?.trim().isNotEmpty == true)
                      Text(o.remark!,
                          style: Theme.of(context).textTheme.bodySmall),
                    FilterChip(
                        key: const ValueKey('desktop-order-urgent'),
                        label: Text('今日出货',
                            style: TextStyle(
                                color: o.isUrgent ? Colors.red.shade700 : null,
                                fontWeight: FontWeight.w600)),
                        selected: o.isUrgent && o.status != OrderStatus.done,
                        showCheckmark: false,
                        onSelected: _busy || o.status == OrderStatus.done
                            ? null
                            : (value) => _run(() => OrderDao(widget.database)
                                .setUrgent(o.id, value))),
                    DesktopScannerDropdown(
                        key: const ValueKey('desktop-order-scanner'),
                        database: widget.database,
                        selected: o.scannerGun ?? '',
                        enabled: !_busy,
                        onChanged: _selectScanner),
                  ])),
              _orderFlow(d, tight: tight),
              if (compactStock != null) compactStock,
              if (_notice != null && !tight)
                Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: DesktopFeedback(
                        message: _notice!,
                        kind: DesktopFeedbackKind.success,
                        onDismiss: () => setState(() => _notice = null))),
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.all(16),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(_error!,
                            style: TextStyle(color: colors.error)))),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    const Expanded(
                        child: Text('商品明细',
                            style: TextStyle(fontWeight: FontWeight.w600))),
                    if (o.status != OrderStatus.done)
                      TextButton.icon(
                          onPressed: _busy ? null : () => _addLine(d),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('新增产品'))
                  ])),
              if (tableHeight == null)
                Expanded(child: table)
              else
                SizedBox(height: tableHeight, child: table),
              Padding(
                  padding: EdgeInsets.all(dense ? 4 : 16),
                  child: Container(
                      padding: EdgeInsets.all(dense ? 4 : 12),
                      color: colors.surfaceContainerLow,
                      child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 16,
                          runSpacing: 4,
                          children: [
                            const Text('合计'),
                            Text(
                                '${d.lines.fold<int>(0, (n, l) => n + l.item.boxes * l.item.piecesPerBox)} 件',
                                key: const ValueKey(
                                    'desktop-order-total-pieces'),
                                style: TextStyle(
                                    fontSize: 16,
                                    color: colors.onSurfaceVariant)),
                            Text(
                                '${d.lines.fold<int>(0, (n, l) => n + l.item.boxes)} 箱',
                                key:
                                    const ValueKey('desktop-order-total-boxes'),
                                style: TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.w800,
                                    color: colors.primary))
                          ]))),
            ]));
  }

  Widget _orderFlow(OrderDetail d, {bool tight = false}) {
    final status = d.order.status;
    final picked = d.lines.where((l) => l.item.isPicked).length;
    final total = d.lines.length;
    final actions = Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!tight && status == OrderStatus.pending)
            Tooltip(
                message: total == 0 || picked != total
                    ? '先在明细中勾选已拣商品'
                    : '确认已拣货，不扣库存',
                child: TextButton.icon(
                    key: const ValueKey('desktop-confirm-picked'),
                    onPressed: _busy || total == 0 || picked != total
                        ? null
                        : () async {
                            if (!await _confirm(
                                    '确认拣货完成？', '将此运单标记为已拣货，不扣减库存。', '确认拣货') ||
                                !mounted) {
                              return;
                            }
                            await _run(
                                () => OrderCompletionService(widget.database)
                                    .updateStatus(
                                        orderId: widget.orderId,
                                        target: OrderStatus.picked),
                                success: '拣货已确认 · 下一步核对库存并完成出库');
                          },
                    icon: const Icon(Icons.checklist, size: 18),
                    label: const Text('确认拣货'))),
          if (!tight && status != OrderStatus.done)
            OutlinedButton.icon(
                onPressed: _busy || d.lines.isEmpty
                    ? null
                    : () async {
                        if (await _confirm(
                                '确认完成', '完成后扣减对应批号库存，保留当前运单工作区。', '确认完成') &&
                            mounted) {
                          await _run(() async {
                            await OrderCompletionService(widget.database)
                                .complete(widget.orderId);
                            if (mounted) widget.onFinished(false);
                          }, success: '已出库');
                        }
                      },
                icon: const Icon(Icons.task_alt, size: 18),
                label: const Text('完成')),
          if (!tight && status == OrderStatus.done)
            TextButton.icon(
                key: const ValueKey('desktop-revert-outbound'),
                style: ButtonStyle(
                    foregroundColor: WidgetStateProperty.resolveWith((states) =>
                        states.contains(WidgetState.hovered) ||
                                states.contains(WidgetState.focused)
                            ? Theme.of(context).colorScheme.error
                            : null),
                    overlayColor: WidgetStateProperty.resolveWith((states) =>
                        states.contains(WidgetState.hovered) ||
                                states.contains(WidgetState.focused)
                            ? Theme.of(context)
                                .colorScheme
                                .error
                                .withValues(alpha: .1)
                            : null)),
                onPressed: _busy
                    ? null
                    : () async {
                        if (!await _confirm(
                                '撤销本次出库？',
                                '撤销此运单对应的订单出库流水，恢复库存并回到待拣货；其他库存流水不变。',
                                '撤销出库') ||
                            !mounted) {
                          return;
                        }
                        await _run(
                            () => OrderCompletionService(widget.database)
                                .updateStatus(
                                    orderId: widget.orderId,
                                    target: OrderStatus.pending),
                            success: '出库已撤销 · 对应库存已恢复，运单回到待拣货');
                      },
                icon: const Icon(Icons.undo, size: 18),
                label: const Text('撤销出库')),
        ]);
    return Padding(
        key: const ValueKey('desktop-order-flow'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Container(
            key: const ValueKey('desktop-order-flow-compact'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12)),
            child: LayoutBuilder(builder: (context, limits) {
              final progress = ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: d.lines.length <= 32
                      ? DesktopPickingProgress(detail: d)
                      : ConstrainedBox(
                          constraints: BoxConstraints(
                              maxHeight: 120 *
                                  (MediaQuery.textScalerOf(context).scale(16) /
                                      16)),
                          child: SingleChildScrollView(
                              primary: false,
                              child: DesktopPickingProgress(detail: d))));
              return limits.maxWidth >=
                      520 * (MediaQuery.textScalerOf(context).scale(16) / 16)
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                          Flexible(child: progress),
                          const SizedBox(width: 16),
                          actions
                        ])
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                          Align(
                              alignment: Alignment.centerLeft, child: progress),
                          const SizedBox(height: 4),
                          Align(
                              alignment: Alignment.centerRight, child: actions)
                        ]);
            })));
  }

  Widget _stock(InventoryDetailRow? r) => Card(
      margin: EdgeInsets.zero,
      child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.inventory_2_outlined,
                      size: 18, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 8),
                  const Expanded(
                      child: Text('选中批号库存',
                          style: TextStyle(fontWeight: FontWeight.w600))),
                  IconButton(
                      tooltip: '收起详情',
                      onPressed: () => setState(() => _batchId = null),
                      icon: const Icon(Icons.close, size: 18))
                ]),
                const SizedBox(height: 10),
                if (r == null)
                  const SizedBox.shrink()
                else ...[
                  Text(r.product.code,
                      key: const ValueKey('desktop-stock-product-code'),
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(r.product.name,
                      key: const ValueKey('desktop-stock-product-name'),
                      style: TextStyle(
                          fontSize: 12,
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 12),
                  const Text('批号', style: TextStyle(fontSize: 12)),
                  BatchCodeText(
                      database: widget.database,
                      productCode: r.product.code,
                      dateBatch: r.batch.dateBatch,
                      batch: r.batch.actualBatch,
                      key: const ValueKey('desktop-stock-batch'),
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  const Text('日期', style: TextStyle(fontSize: 12)),
                  Text(r.batch.dateBatch,
                      key: const ValueKey('desktop-stock-date'),
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  if (widget.onOpenBatch != null)
                    OutlinedButton.icon(
                        onPressed: () => widget.onOpenBatch!(r.batch.id),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('库存详情')),
                  _stockRow('总数', r.totalPieces.toString()),
                  _stockRow('实物箱数', r.currentBoxes.toString()),
                  _stockRow(
                      '库存点数',
                      BoardCalculator.format(
                          boxes: r.currentBoxes,
                          boxesPerBoard: r.batch.boxesPerBoard,
                          boxesPerLayer: r.batch.boxesPerLayer)),
                  _stockRow('占用 / 冻结', '${r.reservedBoxes} / ${r.frozenBoxes}'),
                  _stockRow('可用箱数', r.availableBoxes.toString()),
                  _stockRow('库位', r.batch.location ?? '未填写'),
                  LocationPhotos(
                      images: decodeLocationPhotos(r.batch.locationImages)),
                  const SizedBox(height: 12),
                  Text('成品备注：${r.batch.remark ?? '无'}'),
                ]
              ])));
  Widget _stockRow(String a, String b) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(child: Text(a, style: const TextStyle(fontSize: 12))),
        Flexible(
            child: Text(b, style: const TextStyle(fontWeight: FontWeight.w600)))
      ]));
  Future<void> _editLine(OrderDetailLine line) async {
    setState(() => _editingItemId = line.item.id);
  }

  Future<void> _addLine(OrderDetail detail) async {
    setState(() => _addingItem = true);
  }
}

String _date(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Future<int?> showDesktopOrderEditor(BuildContext context, AppDatabase db,
    {Order? order}) async {
  final number = TextEditingController(text: order?.waybillNo),
      merchant = TextEditingController(text: order?.merchantName),
      note = TextEditingController(text: order?.remark);
  var date = order?.orderDate ?? DateTime.now(), saving = false;
  String? error;
  final result = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
          builder: (context, local) => AlertDialog(
                  title: Text(order == null ? '新建运单' : '编辑订单信息'),
                  content: SizedBox(
                      width: 440,
                      child: SingleChildScrollView(
                          primary: false,
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextField(
                                    controller: number,
                                    autofocus: true,
                                    decoration: const InputDecoration(
                                        labelText: '运单号（手动）')),
                                const SizedBox(height: 12),
                                TextField(
                                    controller: merchant,
                                    decoration:
                                        const InputDecoration(labelText: '商家')),
                                const SizedBox(height: 12),
                                DesktopDateControl(
                                    value: DateTimeRange(
                                        start: desktopDay(date),
                                        end: desktopDay(date)),
                                    label: '运单日期',
                                    onChanged: (r) {
                                      if (r != null) {
                                        local(() => date = r.start);
                                      }
                                    }),
                                const SizedBox(height: 12),
                                TextField(
                                    controller: note,
                                    maxLines: 2,
                                    decoration:
                                        const InputDecoration(labelText: '备注')),
                                if (error != null)
                                  Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: Semantics(
                                          liveRegion: true,
                                          child: Text(error!,
                                              style: TextStyle(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .error)))),
                              ]))),
                  actions: [
                    TextButton(
                        onPressed: saving ? null : () => Navigator.pop(context),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: saving
                            ? null
                            : () async {
                                if (number.text.trim().isEmpty ||
                                    merchant.text.trim().isEmpty) {
                                  local(() => error = '请填写运单号和商家');
                                  return;
                                }
                                local(() => saving = true);
                                try {
                                  final id = await db.transaction(() async {
                                    final dao = OrderDao(db);
                                    if (order == null) {
                                      return dao.createOrder(
                                          waybillNo: number.text.trim(),
                                          merchantName: merchant.text.trim(),
                                          orderDate: date,
                                          remark: note.text.trim());
                                    }
                                    await dao.updateOrderBasic(
                                        orderId: order.id,
                                        waybillNo: number.text.trim(),
                                        merchantName: merchant.text.trim(),
                                        orderDate: date,
                                        scannerGun: order.scannerGun);
                                    await (db.update(db.orders)
                                          ..where((t) => t.id.equals(order.id)))
                                        .write(OrdersCompanion(
                                            remark: Value(note.text.trim())));
                                    return order.id;
                                  });
                                  if (context.mounted) {
                                    Navigator.pop(context, id);
                                  }
                                } catch (_) {
                                  if (context.mounted) {
                                    local(() {
                                      saving = false;
                                      error = '运单号可能已存在或保存失败，请核对后重试';
                                    });
                                  }
                                }
                              },
                        child: Text(saving ? '保存中…' : '保存'))
                  ])));
  await Future<void>.delayed(const Duration(milliseconds: 200));
  number.dispose();
  merchant.dispose();
  note.dispose();
  return result;
}
