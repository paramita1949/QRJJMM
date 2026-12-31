import 'desktop_right_transition.dart';
import 'desktop_daily_report.dart';
import 'desktop_monthly_report.dart';
import 'desktop_daily_orders.dart';
import 'desktop_order_preview.dart';
import 'desktop_order_components.dart';
import 'desktop_picking_summary.dart';
import 'desktop_select.dart';
import 'desktop_status_badge.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_canvas.dart';
import 'desktop_order_detail.dart';
import 'desktop_data.dart';
import 'desktop_preferences.dart';
import 'desktop_workspaces.dart';
import 'desktop_dates.dart';
import 'desktop_operation_components.dart';
import 'desktop_outbound_ranking.dart';

String desktopOrderStatus(OrderStatus status) => switch (status) {
      OrderStatus.pending => '待拣货',
      OrderStatus.picked => '已拣货',
      OrderStatus.done => '已出库',
    };
Widget _loading() => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(child: CircularProgressIndicator()));
Widget _error(String text) =>
    Padding(padding: const EdgeInsets.all(20), child: Text(text));

class DesktopDashboard extends StatefulWidget {
  const DesktopDashboard(
      {super.key,
      required this.database,
      required this.workspace,
      required this.onOpenModule,
      required this.onNewOrder,
      this.legacyTheme,
      this.refreshToken = 0,
      this.onExpandModule,
      this.taskContext});
  final AppDatabase database;
  final DesktopWorkspace workspace;
  final DesktopTaskContext? taskContext;
  final ValueChanged<String> onOpenModule;
  final void Function(String module, String source)? onExpandModule;
  final VoidCallback onNewOrder;
  final int refreshToken;
  final ThemeData? legacyTheme;
  @override
  State<DesktopDashboard> createState() => _DesktopDashboardState();
}

class _DesktopDashboardState extends State<DesktopDashboard> {
  bool _dailyExpanded = false;
  final _dailyAnchor = GlobalKey();
  final _dashboardSurface = GlobalKey();
  Rect? _dailyAnchorRect;
  String? _dailyCode, _dailyBatch, _dailyDateBatch;
  int? _dailyOrder;
  int? _monthlyOrder;
  late Future<DesktopOverview> _overview;
  StreamSubscription<Object?>? _changes;
  int _liveRevision = 0;
  late DateTimeRange? _overviewRange;
  DateTimeRange? get _range => _overviewRange;
  void _reloadOverview() {
    widget.taskContext?.overviewDateRange = _range;
    _overview = DesktopData(widget.database).overview(range: _range);
    _liveRevision++;
  }

  void _watchOverview() {
    _changes?.cancel();
    _changes = widget.database
        .customSelect('SELECT COUNT(*) AS n FROM orders', readsFrom: {
          widget.database.orders,
          widget.database.orderItems,
          widget.database.stockMovements,
          widget.database.batches,
          widget.database.products
        })
        .watch()
        .listen((_) {
          if (mounted) setState(_reloadOverview);
        });
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final day = desktopDay(DateTime.now());
    _overviewRange = widget.taskContext?.overviewDateRange ??
        DateTimeRange(start: day, end: day);
    _reloadOverview();
    _watchOverview();
  }

  @override
  void didUpdateWidget(DesktopDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.taskContext?.overviewDateRange != null &&
        widget.taskContext!.overviewDateRange != _overviewRange) {
      _overviewRange = widget.taskContext!.overviewDateRange;
      _reloadOverview();
    }
    if (oldWidget.database != widget.database ||
        oldWidget.refreshToken != widget.refreshToken) {
      _reloadOverview();
      if (oldWidget.database != widget.database) _watchOverview();
    }
  }

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Wrap(
                key: const ValueKey('desktop-overview-dates'),
                spacing: 24,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // A saved date card is already the canvas date entry. Keep
                  // its layout, rather than adding a second toolbar control.
                  if (!widget.workspace.widgets.any(
                      (c) => c.type == 'date-range' || c.type == 'time-tools'))
                    DesktopDateControl(
                        allowAll: false,
                        value: _range,
                        label: '统计日期',
                        onChanged: (r) => setState(() {
                              _overviewRange = r;
                              widget.taskContext?.overviewDateRange = r;
                              _reloadOverview();
                            })),
                  TextButton.icon(
                      onPressed: widget.onNewOrder,
                      icon: const Icon(Icons.add),
                      label: const Text('新增订单')),
                  IconButton(
                      tooltip: '刷新概览',
                      onPressed: () => setState(_reloadOverview),
                      icon: const Icon(Icons.refresh))
                ])),
        Expanded(
            child: LayoutBuilder(
                builder: (context, bounds) =>
                    Stack(key: _dashboardSurface, children: [
                      Offstage(
                          offstage: _monthlyOrder != null,
                          child: DesktopCanvas(
                              compactCards: true,
                              contentRevision: (
                                widget.database,
                                widget.refreshToken,
                                _liveRevision,
                                _range,
                                widget.taskContext?.selectedOrderId
                              ),
                              workspace: widget.workspace,
                              componentHeaderCenters: {
                                'monthly-report': DesktopMonthlyStockSummary(
                                    database: widget.database),
                              },
                              componentTitles: {
                                'daily-report': _range!.start == _range!.end
                                    ? '出库日报'
                                    : '出库汇总',
                              },
                              componentBuilder: (config) {
                                if ([
                                  'order-workbench',
                                  'daily-report',
                                  'monthly-report',
                                  'merchant-ranking',
                                  'product-ranking',
                                  'order-trend',
                                  'month-total',
                                  'flow-trend'
                                ].contains(config.type)) {
                                  return _body(config);
                                }
                                return SingleChildScrollView(
                                    child: _body(config));
                              })),
                      if (_dailyExpanded) _positionDailyPanel(bounds),
                      if (_monthlyOrder != null)
                        Positioned.fill(
                            child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(children: [
                                  Align(
                                      alignment: Alignment.centerLeft,
                                      child: TextButton.icon(
                                          key: const ValueKey(
                                              'monthly-order-back'),
                                          onPressed: () => setState(
                                              () => _monthlyOrder = null),
                                          icon: const Icon(Icons.arrow_back),
                                          label: const Text('返回出库月报'))),
                                  Expanded(
                                      child: DesktopOrderDetail(
                                          database: widget.database,
                                          orderId: _monthlyOrder!,
                                          onFinished: (_) => setState(() {})))
                                ])))
                    ])))
      ]);

  void _measureDailyAnchor() {
    var anchor = _dailyAnchor.currentContext?.findRenderObject();
    _dailyAnchor.currentContext?.visitAncestorElements((element) {
      final key = element.widget.key;
      if (key is ValueKey<String> && key.value.startsWith('canvas-card-')) {
        anchor = element.findRenderObject();
        return false;
      }
      return true;
    });
    final surface = _dashboardSurface.currentContext?.findRenderObject();
    final box = anchor;
    if (box is RenderBox && surface is RenderBox && box.hasSize) {
      _dailyAnchorRect =
          box.localToGlobal(Offset.zero, ancestor: surface) & box.size;
    }
  }

  Widget _positionDailyPanel(BoxConstraints bounds) {
    final anchor = _dailyAnchorRect ?? const Rect.fromLTWH(16, 8, 320, 620);
    const gap = 8.0;
    final rightSpace = bounds.maxWidth - anchor.right - gap - 8;
    final leftSpace = anchor.left - gap - 8;
    // Stay next to the source card; only flip sides when the right cannot fit.
    final onRight = rightSpace >= 320 || leftSpace < 320;
    final space = onRight ? rightSpace : leftSpace;
    final width = math
        .min(480.0, math.max(320.0, space))
        .clamp(0.0, math.max(0.0, bounds.maxWidth - 16))
        .toDouble();
    final left = (onRight ? anchor.right + gap : anchor.left - width - gap)
        .clamp(8.0, math.max(8.0, bounds.maxWidth - width - 8))
        .toDouble();
    final top =
        anchor.top.clamp(8.0, math.max(8.0, bounds.maxHeight - 200)).toDouble();
    return Positioned(
        left: left,
        top: top,
        height: math.min(math.max(anchor.height, 480.0),
            math.max(0.0, bounds.maxHeight - top - 8)),
        width: width,
        child: _dailyView());
  }

  void _selectDaily(DesktopDailyReportRow row, bool batchOnly) {
    _measureDailyAnchor();
    setState(() {
      _dailyExpanded = true;
      _dailyOrder = null;
      _dailyCode = row.productCode;
      _dailyBatch = batchOnly ? row.actualBatch : null;
      _dailyDateBatch = batchOnly ? row.dateBatch : null;
    });
  }

  Widget _dailyView() => Material(
      key: const ValueKey('desktop-daily-right-panel'),
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Row(children: [
              Expanded(
                  child: Text(_dailyOrder == null ? '出库订单来源' : '订单详情',
                      style: Theme.of(context).textTheme.titleMedium)),
              if (_dailyOrder != null)
                IconButton(
                    tooltip: '返回订单来源',
                    onPressed: () => setState(() => _dailyOrder = null),
                    icon: const Icon(Icons.arrow_back, size: 18)),
              IconButton(
                  key: const ValueKey('desktop-daily-back'),
                  tooltip: '关闭日报详情',
                  onPressed: () => setState(() {
                        _dailyExpanded = false;
                        _dailyOrder = null;
                      }),
                  icon: const Icon(Icons.close, size: 18)),
            ]),
            const Divider(height: 16),
            Expanded(
                child: _dailyOrder != null
                    ? DesktopOrderDetail(
                        database: widget.database,
                        orderId: _dailyOrder!,
                        onFinished: (_) => setState(() {}))
                    : _dailyCode == null
                        ? DesktopDailyReport(
                            key:
                                const ValueKey('desktop-daily-expanded-report'),
                            database: widget.database,
                            date: _range!.end,
                            range: _range,
                            onDateChanged: (_) {},
                            onSelect: _selectDaily)
                        : DesktopDailyOrders(
                            database: widget.database,
                            range: _range!,
                            code: _dailyCode!,
                            batch: _dailyBatch,
                            dateBatch: _dailyDateBatch,
                            onAllBatches: () => setState(() {
                                  _dailyBatch = null;
                                  _dailyDateBatch = null;
                                }),
                            onOpenOrder: (id) =>
                                setState(() => _dailyOrder = id)))
          ])));

  void _open(String module, String source) {
    widget.workspace.selectedComponentId = source;
    if (widget.onExpandModule != null) {
      widget.onExpandModule!(module, source);
    } else {
      widget.onOpenModule(module);
    }
  }

  Widget _body(DesktopWidgetConfig config) {
    switch (config.type) {
      case 'summary': // Legacy card: inventory only, no mixed metrics.
      case 'inventory':
      case 'inventory-change':
      case 'pending-orders':
      case 'picked-orders':
      case 'new-orders':
      case 'done-orders':
        return FutureBuilder<DesktopOverview>(
            future: _overview,
            builder: (context, snapshot) {
              if (snapshot.hasError) return _error('统计读取失败，请刷新重试。');
              if (!snapshot.hasData ||
                  snapshot.connectionState == ConnectionState.waiting) {
                return _loading();
              }
              final data = snapshot.data!, type = config.type;
              final stock = type == 'inventory' || type == 'summary';
              final allDates =
                  type == 'pending-orders' || type == 'picked-orders';
              final value = switch (type) {
                'inventory-change' => data.inventoryChange,
                'pending-orders' => data.allPendingOrders,
                'picked-orders' => data.allPickedOrders,
                'new-orders' => data.periodOrders,
                'done-orders' => data.doneOrders,
                _ => data.inventoryPieces,
              };
              return Padding(
                  padding: const EdgeInsets.all(12),
                  child: InkWell(
                      onTap: () {
                        final task = widget.taskContext;
                        if (task != null) {
                          task.overviewDateRange = _range;
                          if (!stock && type != 'inventory-change') {
                            task.orderStatus = switch (type) {
                              'pending-orders' => 0,
                              'picked-orders' => 1,
                              'done-orders' => 2,
                              _ => null
                            };
                            task.orderCreatedDate = true;
                            task.orderQuery = '';
                            task.orderOffset = 0;
                            task.linkedOrderId = null;
                            task.linkedBatchId = null;
                            task.selectedOrderId = null;
                            task.orderView = 'orders';
                            if (allDates) {
                              task.urgentOnly = false;
                              task.exceptionOnly = false;
                              task.pickedOnly = false;
                              task.orderRule = 0;
                              task.orderSort = 0;
                            }
                          }
                        }
                        _open(
                            stock || type == 'inventory-change'
                                ? 'inventory'
                                : 'order-list',
                            config.id);
                      },
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                '$value ${stock || type == 'inventory-change' ? '件' : '单'}',
                                key: ValueKey(
                                    'desktop-overview-value-${config.type}'),
                                style: TextStyle(
                                    fontSize: 30,
                                    fontWeight: FontWeight.w700,
                                    color:
                                        Theme.of(context).colorScheme.primary)),
                          ])));
            });
      case 'order-workbench':
        return DesktopOrderPreview(
            database: widget.database,
            range: _range,
            onOpenOrder: (id) {
              widget.taskContext?.linkedOrderId = id;
              widget.taskContext?.selectedOrderId = id;
              _open('orders', config.id);
            },
            onOpen: () {
              final task = widget.taskContext;
              if (task != null) {
                task.orderCreatedDate = true;
                task.orderStatus = null;
                task.orderOffset = 0;
                task.linkedOrderId = null;
                task.linkedBatchId = null;
              }
              _open('order-list', config.id);
            });
      case 'daily-report':
        return DesktopDailyReport(
            key: _dailyAnchor,
            selectedIdentity: _dailyBatch == null
                ? ''
                : '$_dailyCode|$_dailyBatch|$_dailyDateBatch',
            onSelect: _selectDaily,
            onExpand: () {
              _measureDailyAnchor();
              setState(() => _dailyExpanded = true);
            },
            database: widget.database,
            date: _range!.end,
            range: _range,
            onDateChanged: (day) => setState(() {
                  _overviewRange = DateTimeRange(start: day, end: day);
                  widget.taskContext?.overviewDateRange = _overviewRange;
                  _reloadOverview();
                }));
      case 'monthly-report':
        return DesktopMonthlyReport(
            key: ValueKey(config.id),
            database: widget.database,
            preferenceStore: widget.workspace.store,
            preferenceKey: 'monthly-report-${config.id}',
            stockInHeader: true,
            initialMonth: _range!.end,
            onOpenOrder: (id) {
              widget.taskContext?.linkedOrderId = id;
              widget.taskContext?.selectedOrderId = id;
              setState(() => _monthlyOrder = id);
            });
      case 'shortcuts':
        return Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final entry in const {
                'orders': '订单信息',
                'inventory': '库存明细',
                'calendar': '出库日历',
                'delivery': '交货计划',
                'qr': 'QR 箱码',
                'base': '入库详情',
                'transfer': '备份与传输'
              }.entries)
                OutlinedButton(
                    onPressed: () => _open(entry.key, config.id),
                    child: Text(entry.value)),
            ]));
      case 'merchant-ranking':
      case 'product-ranking':
        return DesktopOutboundRanking(
            key: ValueKey(config.id),
            merchantsFirst: config.type == 'merchant-ranking',
            database: widget.database,
            range: _range!,
            revision: _liveRevision,
            store: widget.workspace.store,
            preferenceKey:
                'ranking-${widget.workspace.preset.name}-${Uri.encodeComponent(config.id)}',
            retry: () => setState(_reloadOverview));
      case 'order-status':
      case 'stock-ranking':
        return DesktopOperationalComponent(
            key: ValueKey(
                '${config.id}-${widget.refreshToken}-$_liveRevision-$_range'),
            database: widget.database,
            type: config.type,
            range: _range,
            onOpenOrders: () => _open('orders', config.id),
            onOpenInventory: () => _open('inventory', config.id));
      case 'time-tools':
        return DesktopDateControl(
            allowAll: false,
            showInputs: false,
            compact: widget.workspace.geometry(config).height < 540,
            value: _range,
            label: '统计日期',
            onChanged: (range) => setState(() {
                  _overviewRange = range;
                  widget.taskContext?.overviewDateRange = range;
                  _reloadOverview();
                }));
      case 'date-range':
        return DesktopDatePanel(
          showInputs: false,
          compact: widget.workspace.geometry(config).height < 540,
          allowAll: false,
          value: _range,
          title: '日期范围',
          onApply: (range) {
            setState(() {
              widget.taskContext?.overviewDateRange = range;
              _overviewRange = range;
              _reloadOverview();
            });
          },
        );
      case 'order-trend':
      case 'month-total':
      case 'flow-trend':
        return _DesktopChart(
            key: ValueKey(
                '${config.id}-${widget.refreshToken}-$_liveRevision-$_range'),
            database: widget.database,
            config: config,
            range: _range);
      default:
        final module = desktopComponentModules[config.type];
        if (module != null) {
          return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(desktopComponentIcon(config.type), size: 20),
                      const SizedBox(width: 8),
                      Flexible(
                          child: Text(config.title,
                              style: Theme.of(context).textTheme.titleMedium))
                    ]),
                    const SizedBox(height: 12),
                    const Text('在当前工作台展开操作，返回后保留组件布局。'),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                        key: ValueKey('desktop-component-open-${config.type}'),
                        onPressed: () => _open(module, config.id),
                        icon: const Icon(Icons.open_in_full, size: 18),
                        label: const Text('展开功能')),
                  ]));
        }
        return _error('此组件由其他版本创建，已保留配置。自定义布局中可移除或替换。');
    }
  }
}

/// C workbench: one real detail screen beside a virtualized, watched list.
class DesktopOrderWorkbench extends StatefulWidget {
  const DesktopOrderWorkbench(
      {super.key,
      required this.database,
      required this.onNewOrder,
      required this.onOpenOrderList,
      this.legacyTheme,
      this.initialSelectedOrderId,
      this.taskContext,
      this.onOpenBatch});
  final DesktopTaskContext? taskContext;
  final ValueChanged<int>? onOpenBatch;
  final int? initialSelectedOrderId;
  final AppDatabase database;
  final VoidCallback onNewOrder;
  final VoidCallback onOpenOrderList;
  final ThemeData? legacyTheme;
  @override
  State<DesktopOrderWorkbench> createState() => _DesktopOrderWorkbenchState();
}

class _DesktopOrderWorkbenchState extends State<DesktopOrderWorkbench> {
  final _search = TextEditingController();
  int _contextGeneration = 0;
  StreamSubscription<List<DesktopOrderRow>>? _subscription;
  Timer? _debounce;
  List<DesktopOrderRow> _rows = [];
  OrderStatus? _status;
  int? _selected;
  int _offset = 0, _generation = 0, _detailRevision = 0;
  bool _loading = true, _failed = false;
  String _view = 'unpicked-view';
  final _listScroll = ScrollController();
  StreamSubscription<List<DesktopPickingRow>>? _unpickedSubscription,
      _pickedSubscription;
  List<DesktopPickingRow> _unpickedRows = [], _pickedRows = [];
  bool _unpickedLoading = true,
      _pickedLoading = true,
      _summaryFailed = false,
      _externalSelection = false;
  int _summaryGeneration = 0;
  Set<String> _summaryMerchants = {};
  List<String> _merchantOptions = [];

  DesktopOrderSort _sort = DesktopOrderSort.unfinishedNewest;
  DesktopOrderRule _rule = DesktopOrderRule.all;
  bool _createdDate = true,
      _urgentOnly = false,
      _exceptionOnly = false,
      _pickedOnly = false;
  DateTimeRange? _range;
  @override
  void initState() {
    super.initState();
    final task = widget.taskContext;
    _contextGeneration = task?.databaseGeneration ?? 0;
    _view = task?.orderView ?? 'unpicked-view';
    if (_view == 'restock') _view = 'unpicked-view';
    _sort = DesktopOrderSort.values[task?.orderSort ?? 0];
    _rule = DesktopOrderRule.values[task?.orderRule ?? 0];
    _createdDate = task?.orderCreatedDate ?? false;
    _range = task?.linkedBatchId != null ? null : task?.dateRange;
    _urgentOnly = task?.urgentOnly ?? false;
    _exceptionOnly = task?.exceptionOnly ?? false;
    _pickedOnly = task?.pickedOnly ?? false;
    _search.text = task?.orderQuery ?? '';
    _status = task?.orderStatus == null
        ? null
        : OrderStatus.values[task!.orderStatus!];
    _offset = task?.orderOffset ?? 0;
    _selected = widget.initialSelectedOrderId ?? task?.selectedOrderId;
    if (_view == 'orders' &&
        _selected == null &&
        task?.linkedOrderId == null &&
        task?.orderStatus == null) {
      _view = 'unpicked-view';
    }
    if (widget.initialSelectedOrderId != null || task?.linkedOrderId != null) {
      _view = 'orders';
    }
    _watch();
  }

  @override
  void didUpdateWidget(DesktopOrderWorkbench oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.database != widget.database) {
      _selected = null;
      _offset = 0;
      _detailRevision++;
      _watch();
    }
  }

  @override
  void dispose() {
    _rememberContext();
    _generation++;
    _debounce?.cancel();
    _subscription?.cancel();
    _unpickedSubscription?.cancel();
    _pickedSubscription?.cancel();
    _summaryGeneration++;
    _listScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _rememberContext() {
    final task = widget.taskContext;
    if (task == null || task.databaseGeneration != _contextGeneration) return;
    task.orderView = _view;
    task.orderSort = _sort.index;
    task.orderRule = _rule.index;
    task.orderCreatedDate = _createdDate;
    if (task.linkedOrderId == null && task.linkedBatchId == null) {
      task.dateRange = _range;
    }
    task.urgentOnly = _urgentOnly;
    task.exceptionOnly = _exceptionOnly;
    task.pickedOnly = _pickedOnly;
    task.orderQuery = _search.text;
    task.orderStatus = _status?.index;
    task.orderOffset = _offset;
    task.selectedOrderId = _selected;
  }

  void _watch() {
    _rememberContext();
    _watchSummaries();
    final generation = ++_generation;
    _subscription?.cancel();
    _loading = true;
    _failed = false;
    _subscription = DesktopData(widget.database)
        .watchOrders(
            search: _search.text,
            sort: _sort,
            rule: _rule,
            createdDate: _createdDate,
            status: _status,
            offset: _offset,
            range: _range,
            urgentOnly: _urgentOnly,
            exceptionOnly: _exceptionOnly,
            pickedOnly: _pickedOnly,
            batchId: widget.taskContext?.linkedBatchId,
            orderId: widget.taskContext?.linkedOrderId)
        .listen((rows) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _rows = rows;
        _loading = false;
        if (!_externalSelection &&
            _selected != null &&
            !rows.any((row) => row.id == _selected)) {
          _selected = rows.firstOrNull?.id;
        }
        if (_selected == null && _view == 'orders') {
          _selected = rows.firstOrNull?.id;
        }
        _rememberContext();
      });
    }, onError: (Object error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, viewport) =>
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Row(children: [
                  const Expanded(
                      child: Text('订单信息',
                          key: ValueKey('desktop-order-heading'),
                          style: TextStyle(
                              fontSize: 26, fontWeight: FontWeight.w700))),
                  IconButton(
                      tooltip: '刷新订单与详情',
                      icon: const Icon(Icons.refresh, size: 20),
                      onPressed: () => setState(() {
                            _detailRevision++;
                            _watch();
                          })),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                      onPressed: widget.onNewOrder,
                      icon: const Icon(Icons.add, size: 20),
                      label: const Text('新建订单')),
                ])),
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: _queryStrip(viewport.maxWidth)),
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final entry in [
                        ('今日出货', _urgentOnly),
                        ('异常', _exceptionOnly),
                        ('含已拣商品', _pickedOnly)
                      ])
                        FilterChip(
                            label: Text(entry.$1),
                            selected: entry.$2,
                            onSelected: (v) => setState(() {
                                  if (entry.$1 == '今日出货') {
                                    _urgentOnly = v;
                                  } else if (entry.$1 == '异常') {
                                    _exceptionOnly = v;
                                  } else {
                                    _pickedOnly = v;
                                  }
                                  _offset = 0;
                                  _watch();
                                })),
                      SizedBox(
                          width: 160,
                          child: DesktopSelect<DesktopOrderRule>(
                              value: _rule,
                              label: '商品条件',
                              options: {
                                for (final r in DesktopOrderRule.values)
                                  r: r.label
                              },
                              onChanged: (r) => setState(() {
                                    _rule = r;
                                    _offset = 0;
                                    _watch();
                                  }))),
                      if (_activeFilterCount > 0)
                        TextButton(
                            onPressed: _clearQuery, child: const Text('清空筛选')),
                    ])),
            Expanded(
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                    child: _datedWorkArea())),
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                child: Row(children: [
                  Text('第 ${_offset ~/ 50 + 1} 页',
                      style: Theme.of(context).textTheme.bodySmall),
                  const Spacer(),
                  IconButton(
                      tooltip: '上一页',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: _offset == 0 || _loading
                          ? null
                          : () => setState(() {
                                _offset -= 50;
                                _watch();
                              })),
                  IconButton(
                      tooltip: '下一页',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: _rows.length < 50 || _loading
                          ? null
                          : () => setState(() {
                                _offset += 50;
                                _watch();
                              }))
                ])),
          ]));

  Widget _datedWorkArea() => LayoutBuilder(builder: (context, bounds) {
        final calendar = Card(
            key: const ValueKey('desktop-order-date-panel'),
            margin: EdgeInsets.zero,
            child: SingleChildScrollView(
                child: DesktopDatePanel(
                    value: _range,
                    title: '订单日期',
                    showInputs: false,
                    showDayNavigation: true,
                    createdDate: _createdDate,
                    onDateBasisChanged: (v) => setState(() {
                          _createdDate = v;
                          _offset = 0;
                          _watch();
                        }),
                    onApply: (r) => setState(() {
                          _range = r;
                          _offset = 0;
                          _watch();
                        }))));
        if (bounds.maxWidth >= 1180) {
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: _workArea()),
            const SizedBox(width: 12),
            SizedBox(width: 320, child: calendar),
          ]);
        }
        return SingleChildScrollView(
            child: SizedBox(
                height: math.max(bounds.maxHeight, 1020),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                          width: math.min(320, bounds.maxWidth),
                          height: 480,
                          child: calendar),
                      const SizedBox(height: 12),
                      Expanded(child: _workArea()),
                    ])));
      });

  Widget _queryStrip(double width) => Container(
      key: const ValueKey('desktop-order-query-strip'),
      child: Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
                width: width >= 1100
                    ? math.min(440, width - 620)
                    : math.max(220, math.min(340, width - 40)),
                child: TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                        hintText: '搜索商家、运单号、产品号、批号',
                        prefixIcon: Icon(Icons.search, size: 20),
                        isDense: true),
                    onChanged: (_) {
                      _offset = 0;
                      _rememberContext();
                      _debounce?.cancel();
                      _debounce = Timer(const Duration(milliseconds: 200), () {
                        if (mounted) setState(_watch);
                      });
                    })),
            SegmentedButton<int>(
                key: const ValueKey('desktop-order-status-segments'),
                showSelectedIcon: false,
                style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    padding: WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 12, vertical: 10))),
                segments: const [
                  ButtonSegment(value: -1, label: Text('全部')),
                  ButtonSegment(value: 0, label: Text('待拣货')),
                  ButtonSegment(value: 1, label: Text('已拣货')),
                  ButtonSegment(value: 2, label: Text('已出库'))
                ],
                selected: {_status?.index ?? -1},
                onSelectionChanged: (s) => setState(() {
                      _status =
                          s.first == -1 ? null : OrderStatus.values[s.first];
                      _offset = 0;
                      _watch();
                    })),
            if (widget.taskContext?.linkedOrderId != null ||
                widget.taskContext?.linkedBatchId != null)
              InputChip(
                  key: const ValueKey('desktop-order-scope'),
                  label: Text(widget.taskContext?.linkedOrderId != null
                      ? '当前运单'
                      : '同批号运单'),
                  deleteButtonTooltipMessage: '取消关联筛选',
                  onDeleted: () => setState(() {
                        widget.taskContext?.linkedOrderId = null;
                        widget.taskContext?.linkedBatchId = null;
                        _offset = 0;
                        _watch();
                      })),
          ]));

  Widget _workArea() {
    final colors = Theme.of(context).colorScheme;
    final list = Container(
        decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(8)),
        child: Column(children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(children: [
                Text('${_rows.length} 单',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                Expanded(
                    child: DesktopSelect<DesktopOrderSort>(
                        key: const ValueKey('desktop-list-sort'),
                        value: _sort,
                        label: '订单排序',
                        options: {
                          for (final v in DesktopOrderSort.values) v: v.label
                        },
                        onChanged: (v) => setState(() {
                              _sort = v;
                              _offset = 0;
                              _watch();
                            })))
              ])),
          const Divider(height: 1),
          Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _failed
                      ? _error('订单读取失败，请刷新重试')
                      : _rows.isEmpty
                          ? const Center(child: Text('没有符合条件的订单'))
                          : _list()),
        ]));
    final selected = _selected;
    final orderDetail = selected == null
        ? const Center(child: Text('选择左侧订单查看详情'))
        : DesktopOrderDetail(
            key: ValueKey('native-detail-$_selected-$_detailRevision'),
            database: widget.database,
            onOpenBatch: widget.onOpenBatch,
            task: widget.taskContext,
            orderId: selected,
            onFinished: (deleted) => _onOrderFinished(selected, deleted));
    final right = Material(
        key: const ValueKey('desktop-right-workspace'),
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: DesktopOrderViewTabs(
                  key: const ValueKey('desktop-order-view-tabs'),
                  value: _view,
                  unpickedBoxes:
                      _unpickedRows.fold<int>(0, (n, r) => n + r.boxes),
                  pickedBoxes: _pickedRows.fold<int>(0, (n, r) => n + r.boxes),
                  hasOrder: selected != null,
                  onChanged: (v) => setState(() {
                        _view = v;
                        _rememberContext();
                      }))),
          const Divider(height: 1),
          Expanded(
              child: DesktopRightTransition(
                  mode: _view,
                  child: IndexedStack(
                      index: _view == 'unpicked-view'
                          ? 0
                          : _view == 'picked-view'
                              ? 1
                              : 2,
                      children: [
                        DesktopPickingSummary(
                            key: const ValueKey('right-unpicked'),
                            picked: false,
                            rows: _unpickedRows,
                            loading: _unpickedLoading,
                            failed: _summaryFailed,
                            merchantOptions: _merchantOptions,
                            selectedMerchants: _summaryMerchants,
                            onMerchantsChanged: (v) => setState(() {
                                  _summaryMerchants = v;
                                  _watchSummaries();
                                }),
                            onOpenOrder: _openOrderFromSummary,
                            onOpenBatch: widget.onOpenBatch),
                        DesktopPickingSummary(
                            key: const ValueKey('right-picked'),
                            picked: true,
                            rows: _pickedRows,
                            loading: _pickedLoading,
                            failed: _summaryFailed,
                            onOpenOrder: _openOrderFromSummary,
                            onOpenBatch: widget.onOpenBatch),
                        orderDetail
                      ])))
        ]));
    return LayoutBuilder(builder: (context, c) {
      final content = Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: SizedBox(
                  key: const ValueKey('desktop-right-content'),
                  width: double.infinity,
                  height: double.infinity,
                  child: right)));
      if (c.maxWidth < 580) {
        return Column(children: [
          SizedBox(height: 150, child: list),
          const SizedBox(height: 12),
          Expanded(child: content)
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: c.maxWidth >= 1250 ? 328 : 300, child: list),
        const SizedBox(width: 16),
        Expanded(child: content)
      ]);
    });
  }

  int get _activeFilterCount =>
      (_status == null ? 0 : 1) +
      (_range == null ? 0 : 1) +
      (_urgentOnly ? 1 : 0) +
      (_exceptionOnly ? 1 : 0) +
      (_pickedOnly ? 1 : 0) +
      (_rule == DesktopOrderRule.all ? 0 : 1);
  void _clearQuery() => setState(() {
        _status = null;
        _range = null;
        _rule = DesktopOrderRule.all;
        _urgentOnly = _exceptionOnly = _pickedOnly = false;
        _search.clear();
        _offset = 0;
        _watch();
      });

  void _watchSummaries() {
    final generation = ++_summaryGeneration;
    _unpickedSubscription?.cancel();
    _pickedSubscription?.cancel();
    _unpickedLoading = _pickedLoading = true;
    _summaryFailed = false;
    Stream<List<DesktopPickingRow>> query(bool picked) =>
        DesktopData(widget.database).watchPickingSummary(
            picked: picked,
            search: _search.text,
            rule: _rule,
            status: _status,
            range: _range,
            urgentOnly: _urgentOnly,
            exceptionOnly: _exceptionOnly,
            pickedOnly: _pickedOnly,
            batchId: widget.taskContext?.linkedBatchId,
            orderId: widget.taskContext?.linkedOrderId,
            unfinishedOnly:
                picked && _range == null && _status != OrderStatus.done,
            merchantNames: picked ? const [] : _summaryMerchants.toList());
    void failed(Object e) {
      if (mounted && generation == _summaryGeneration) {
        setState(() {
          _summaryFailed = true;
          _unpickedLoading = _pickedLoading = false;
        });
      }
    }

    _unpickedSubscription = query(false).listen((rows) {
      if (!mounted || generation != _summaryGeneration) return;
      setState(() {
        _unpickedRows = rows;
        _unpickedLoading = false;
        final options = rows.expand((r) => r.merchantNames).toSet();
        if (_summaryMerchants.isNotEmpty) options.addAll(_merchantOptions);
        _merchantOptions = options.toList()..sort();
      });
    }, onError: failed);
    _pickedSubscription = query(true).listen((rows) {
      if (mounted && generation == _summaryGeneration) {
        setState(() {
          _pickedRows = rows;
          _pickedLoading = false;
        });
      }
    }, onError: failed);
  }

  void _openOrderFromSummary(int id) => setState(() {
        _view = 'orders';
        _selected = id;
        _externalSelection = true;
        _detailRevision++;
        _rememberContext();
      });

  void _onOrderFinished(int orderId, bool deleted) {
    // A watched deletion may already have selected the next row. Do not
    // accidentally clear that new selection when the old callback completes.
    if (!mounted || _selected != orderId) {
      return;
    }
    setState(() {
      if (deleted) {
        _externalSelection = false;
        _selected = _rows.where((row) => row.id != orderId).firstOrNull?.id;
      }
      _detailRevision++;
    });
  }

  Widget _list() => ListView.builder(
      key: const ValueKey('desktop-order-list'),
      controller: _listScroll,
      padding: const EdgeInsets.all(8),
      itemCount: _rows.length,
      itemBuilder: (context, i) {
        final row = _rows[i],
            selected = row.id == _selected,
            colors = Theme.of(context).colorScheme;
        return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
                color: selected ? colors.primaryContainer : colors.surface,
                shape: RoundedRectangleBorder(
                    side: BorderSide(
                        color: row.urgent
                            ? colors.error
                            : selected
                                ? colors.primary
                                : colors.outlineVariant,
                        width: row.urgent
                            ? 2
                            : selected
                                ? 1.5
                                : 1),
                    borderRadius: BorderRadius.circular(6)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                    key: ValueKey('desktop-order-${row.id}'),
                    onTap: () => setState(() {
                          _selected = row.id;
                          _externalSelection = false;
                          _view = 'orders';
                          _rememberContext();
                        }),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(children: [
                                Expanded(
                                    child: Text(row.merchant,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700))),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(row.waybill,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontFamily: 'Consolas',
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600))),
                                if (row.urgent)
                                  Text('今日出货',
                                      style: TextStyle(
                                          color: Colors.red.shade700,
                                          fontWeight: FontWeight.w600)),
                              ]),
                              const SizedBox(height: 4),
                              Text('创建 ${_createdText(row.createdAt)}',
                                  style: TextStyle(
                                      fontSize: 14,
                                      color: colors.onSurfaceVariant)),
                              const SizedBox(height: 5),
                              Row(children: [
                                DesktopStatusBadge(status: row.status),
                                if (row.scannerGun?.trim().isNotEmpty ==
                                    true) ...[
                                  const SizedBox(width: 8),
                                  Expanded(
                                      child: Tooltip(
                                          message: '扫码枪 ${row.scannerGun}',
                                          child: Text(row.scannerGun!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelMedium))),
                                ] else
                                  const Spacer(),
                                DecoratedBox(
                                    decoration: BoxDecoration(
                                        color: colors.primaryContainer,
                                        borderRadius: BorderRadius.circular(5)),
                                    child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        child: Text('${row.boxes} 箱',
                                            style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                                color: colors
                                                    .onPrimaryContainer))))
                              ]),
                              const SizedBox(height: 4),
                              DesktopOrderBatchTrack(
                                  orderId: row.id,
                                  key: const ValueKey(
                                      'desktop-card-picking-progress'),
                                  batches: row.batches),
                            ])))));
      });
  String _createdText(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class _DesktopChart extends StatefulWidget {
  const _DesktopChart(
      {super.key, required this.database, required this.config, this.range});
  final AppDatabase database;
  final DesktopWidgetConfig config;
  final DateTimeRange? range;
  @override
  State<_DesktopChart> createState() => _DesktopChartState();
}

class _DesktopChartState extends State<_DesktopChart> {
  late Future<List<DesktopChartPoint>> _future;
  bool get _flow => widget.config.type == 'flow-trend';
  bool get _monthly =>
      widget.config.type == 'month-total' || widget.config.period == 'month';
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_DesktopChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.database != widget.database ||
        oldWidget.config.period != widget.config.period) {
      _load();
    }
  }

  void _load() => _future = DesktopData(widget.database).chart(
      monthly: _monthly,
      count: _monthly ? 6 : 7,
      range: widget.range,
      createdDate: !_flow);
  @override
  Widget build(BuildContext context) => FutureBuilder<List<DesktopChartPoint>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _error('统计读取失败，请刷新重试。');
        if (!snapshot.hasData) return _loading();
        final points = snapshot.data!;
        final first = points.map((x) => _flow ? x.inbound : x.orders).toList();
        final second = _flow ? points.map((x) => x.outbound).toList() : <int>[];
        final sum = first.fold<int>(0, (n, v) => n + v),
            out = second.fold<int>(0, (n, v) => n + v);
        return Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text(
                            _flow
                                ? '入库 / 出库（箱）'
                                : _monthly
                                    ? (widget.range == null
                                        ? '最近 6 个月 · 订单量'
                                        : '${desktopRangeText(widget.range)} · 订单量')
                                    : (widget.range == null
                                        ? '最近 7 天 · 订单量'
                                        : '${desktopRangeText(widget.range)} · 订单量'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall)),
                    IconButton(
                        tooltip: '统计明细',
                        onPressed: () => showDialog<void>(
                            context: context,
                            builder: (c) => AlertDialog(
                                    title: const Text('统计明细'),
                                    content: SizedBox(
                                        width: 480,
                                        height: 320,
                                        child: ListView(children: [
                                          Text(_flow
                                              ? '按库存流水日期；入库含初始/调整，出库含订单/调拨/损耗。'
                                              : '按订单日期统计订单数；没有数据的日期显示 0。'),
                                          const SizedBox(height: 12),
                                          for (final p in points)
                                            ListTile(
                                                dense: true,
                                                title: Text(p.label),
                                                trailing: Text(_flow
                                                    ? '入 ${p.inbound} / 出 ${p.outbound} 箱'
                                                    : '${p.orders} 单'))
                                        ])),
                                    actions: [
                                      TextButton(
                                          onPressed: () => Navigator.pop(c),
                                          child: const Text('关闭'))
                                    ])),
                        icon: const Icon(Icons.info_outline, size: 18))
                  ]),
                  Wrap(spacing: 16, children: [
                    Text(_flow ? '入库 $sum 箱' : '合计 $sum 单',
                        style: Theme.of(context).textTheme.titleMedium),
                    if (_flow) Text('出库 $out 箱'),
                    Text('峰值 ${first.fold<int>(0, math.max)}',
                        style: Theme.of(context).textTheme.bodySmall)
                  ]),
                  const SizedBox(height: 8),
                  Expanded(
                      child: Semantics(
                          label: '数量趋势图，详细数值可从查看数据按钮读取',
                          child: CustomPaint(
                              painter: _ChartPainter(
                                  first,
                                  second,
                                  Theme.of(context).colorScheme.primary,
                                  Theme.of(context).colorScheme.tertiary,
                                  Theme.of(context)
                                      .colorScheme
                                      .outlineVariant)))),
                  const SizedBox(height: 4),
                  if (points.isNotEmpty)
                    Row(children: [
                      Expanded(
                          child: Text(points.first.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall)),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(points.last.label,
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall))
                    ]),
                ]));
      });
}

class _ChartPainter extends CustomPainter {
  _ChartPainter(
      this.first, this.second, this.primary, this.secondary, this.grid);
  final List<int> first, second;
  final Color primary, secondary, grid;
  @override
  void paint(Canvas canvas, Size size) {
    final maximum = math.max(1, [...first, ...second].fold<int>(0, math.max));
    const top = 12.0;
    final height = size.height - 24;
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = top + height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    void series(List<int> values, Color color) {
      if (values.isEmpty) return;
      final paint = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (var i = 0; i < values.length; i++) {
        final x = 8 + (size.width - 16) * i / math.max(1, values.length - 1);
        final y = top + height * (1 - values[i] / maximum);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
        canvas.drawCircle(Offset(x, y), 3, Paint()..color = color);
      }
      canvas.drawPath(path, paint);
    }

    series(first, primary);
    series(second, secondary);
  }

  @override
  bool shouldRepaint(_ChartPainter oldDelegate) => true;
}
