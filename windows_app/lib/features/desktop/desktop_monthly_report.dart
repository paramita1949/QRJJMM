import 'dart:async';
import 'dart:convert';
import 'package:flutter/gestures.dart';
import 'dart:math' as math;
import 'package:drift/drift.dart' hide Column, Table;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_dates.dart';
import 'desktop_preferences.dart';

class _MonthlyOrderHover extends StatefulWidget {
  const _MonthlyOrderHover({required this.sources, required this.child});
  final List<MonthlyOrderSource> sources;
  final Widget child;
  @override
  State<_MonthlyOrderHover> createState() => _MonthlyOrderHoverState();
}

class _MonthlyOrderHoverState extends State<_MonthlyOrderHover> {
  OverlayEntry? entry;
  Offset position = Offset.zero;
  void hide() {
    entry?.remove();
    entry?.dispose();
    entry = null;
  }

  void show(PointerEvent event) {
    if (widget.sources.isEmpty) return;
    final overlay = Overlay.of(context);
    final box = overlay.context.findRenderObject()! as RenderBox;
    position = box.globalToLocal(event.position);
    if (entry == null) {
      entry = OverlayEntry(
          builder: (context) => LayoutBuilder(builder: (context, bounds) {
                const heading = '订单号 · 商家 · 箱数 · 件数';
                final labels = widget.sources
                    .map((source) =>
                        ('${source.waybill.isEmpty ? "无订单号" : source.waybill} · '
                                '${source.merchant.isEmpty ? "未填写商家" : source.merchant} · '
                                '${source.quantity.text}')
                            .replaceAll(RegExp(r'[\r\n]+'), ' '))
                    .toList();
                final style = Theme.of(context).textTheme.bodyMedium;
                final headingStyle =
                    style?.copyWith(fontWeight: FontWeight.w600);
                final painter = TextPainter(
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 1,
                );
                double measure(String text, TextStyle? textStyle) {
                  painter.text = TextSpan(text: text, style: textStyle);
                  painter.layout();
                  return painter.width;
                }

                final contentWidth = labels.fold(measure(heading, headingStyle),
                    (width, label) => math.max(width, measure(label, style)));
                painter.dispose();
                final width = math.min(contentWidth.ceilToDouble() + 26,
                    math.max(0.0, bounds.maxWidth - 16));
                final maxHeight = math.min(320.0, bounds.maxHeight - 16);
                final left = (position.dx + 16)
                    .clamp(8.0, math.max(8.0, bounds.maxWidth - width - 8));
                final top = (position.dy + 16).clamp(
                    8.0, math.max(8.0, bounds.maxHeight - maxHeight - 8));
                return Stack(children: [
                  Positioned(
                      left: left.toDouble(),
                      top: top.toDouble(),
                      width: width,
                      child: IgnorePointer(
                          child: Material(
                              key: const ValueKey('monthly-order-hover'),
                              elevation: 6,
                              borderRadius: BorderRadius.circular(8),
                              child: ConstrainedBox(
                                  constraints:
                                      BoxConstraints(maxHeight: maxHeight),
                                  child: SingleChildScrollView(
                                      child: Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(heading,
                                                    style: headingStyle,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis),
                                                for (final label in labels)
                                                  Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                              top: 4),
                                                      child: Text(label,
                                                          style: style,
                                                          maxLines: 1,
                                                          softWrap: false,
                                                          overflow: TextOverflow
                                                              .ellipsis)),
                                              ])))))))
                ]);
              }));
      overlay.insert(entry!);
    }
    entry!.markNeedsBuild();
  }

  @override
  void didUpdateWidget(_MonthlyOrderHover oldWidget) {
    super.didUpdateWidget(oldWidget);
    hide();
  }

  @override
  void dispose() {
    hide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
      onEnter: show, onHover: show, onExit: (_) => hide(), child: widget.child);
}

class MonthlyQuantity {
  const MonthlyQuantity(this.boxes, this.pieces);
  static const zero = MonthlyQuantity(0, 0);
  final int boxes, pieces;
  MonthlyQuantity operator +(MonthlyQuantity other) =>
      MonthlyQuantity(boxes + other.boxes, pieces + other.pieces);
  String get text => '$boxes 箱 / $pieces 件';
  String get cell => '$boxes 箱\n$pieces 件';
}

class MonthlyOrderSource {
  const MonthlyOrderSource(
      this.orderId, this.date, this.waybill, this.merchant, this.quantity,
      {this.boxesByBoard = const {}});
  final int? orderId;
  final DateTime date;
  final String waybill, merchant;
  final MonthlyQuantity quantity;
  final Map<int, int> boxesByBoard;
  String get boardText {
    var boards = 0, loose = 0;
    if (boxesByBoard.isEmpty) return '${quantity.boxes}箱';
    for (final entry in boxesByBoard.entries) {
      if (entry.key <= 0) {
        loose += entry.value;
      } else {
        boards += entry.value ~/ entry.key;
        loose += entry.value % entry.key;
      }
    }
    return boards == 0
        ? '$loose箱'
        : loose == 0
            ? '$boards板'
            : '$boards板+$loose箱';
  }
}

class MonthlyBatchRow {
  MonthlyBatchRow(
      this.batchId, this.code, this.name, this.batch, this.dateBatch);
  final int batchId;
  final String code, name, batch, dateBatch;
  final Map<int, MonthlyQuantity> days = {};
  final List<MonthlyOrderSource> sources = [];
  MonthlyQuantity get total =>
      days.values.fold(MonthlyQuantity.zero, (a, b) => a + b);
}

Stream<List<MonthlyBatchRow>> watchDesktopMonthlyReport(
    AppDatabase db, DateTime month) {
  return db
      .customSelect('''
    WITH item_specs AS (
      SELECT order_id, batch_id, MIN(pieces_per_box) AS pieces_per_box,
        MIN(boxes_per_board) AS boxes_per_board
      FROM order_items GROUP BY order_id, batch_id
    )
    SELECT m.batch_id, m.order_id, m.movement_date,
      p.code, p.name, b.actual_batch, b.date_batch,
      o.waybill_no, o.merchant_name,
      COALESCE(NULLIF(i.boxes_per_board, 0), NULLIF(b.boxes_per_board, 0),
        NULLIF(p.boxes_per_board, 0), 0) AS boxes_per_board,
      SUM(m.boxes) AS boxes,
      SUM(m.boxes * COALESCE(i.pieces_per_box, p.pieces_per_box)) AS pieces
    FROM stock_movements m
    JOIN batches b ON b.id = m.batch_id
    JOIN products p ON p.id = b.product_id
    LEFT JOIN orders o ON o.id = m.order_id
    LEFT JOIN item_specs i ON i.order_id = m.order_id AND i.batch_id = m.batch_id
    WHERE m.type = ? AND m.movement_date >= ? AND m.movement_date < ?
    GROUP BY m.batch_id, m.order_id, m.movement_date
    ORDER BY p.code, b.actual_batch, b.date_batch, m.batch_id, m.movement_date, m.order_id
  ''', variables: [
        Variable.withInt(StockMovementType.orderOut.index),
        Variable.withDateTime(DateTime(month.year, month.month)),
        Variable.withDateTime(DateTime(month.year, month.month + 1))
      ], readsFrom: {
        db.stockMovements,
        db.batches,
        db.products,
        db.orders,
        db.orderItems
      })
      .watch()
      .map((records) {
        final batches = <int, MonthlyBatchRow>{};
        final identities = <(String, String, String), MonthlyBatchRow>{};
        final sources = <(int, int, int?), MonthlyOrderSource>{};
        for (final record in records) {
          final id = record.read<int>('batch_id');
          final identity = (
            record.read<String>('code'),
            record.read<String>('actual_batch'),
            record.read<String>('date_batch')
          );
          final row = identities.putIfAbsent(
              identity,
              () => MonthlyBatchRow(
                  id,
                  record.read<String>('code'),
                  record.read<String>('name'),
                  record.read<String>('actual_batch'),
                  record.read<String>('date_batch')));
          batches[id] = row;
          final date = desktopDay(record.read<DateTime>('movement_date'));
          final orderId = record.readNullable<int>('order_id');
          final quantity = MonthlyQuantity(
              record.read<int>('boxes'), record.read<int>('pieces'));
          row.days[date.day] =
              (row.days[date.day] ?? MonthlyQuantity.zero) + quantity;
          final key = (row.batchId, date.day, orderId);
          final boardSize = record.read<int>('boxes_per_board');
          final byBoard = Map<int, int>.of(sources[key]?.boxesByBoard ?? {});
          byBoard[boardSize] = (byBoard[boardSize] ?? 0) + quantity.boxes;
          sources[key] = MonthlyOrderSource(
              orderId,
              date,
              record.readNullable<String>('waybill_no') ?? '订单来源已缺失',
              record.readNullable<String>('merchant_name') ?? '未记录商家',
              (sources[key]?.quantity ?? MonthlyQuantity.zero) + quantity,
              boxesByBoard: byBoard);
        }
        for (final entry in sources.entries) {
          batches[entry.key.$1]!.sources.add(entry.value);
        }
        for (final row in identities.values) {
          row.sources.sort((a, b) {
            final dateOrder = a.date.compareTo(b.date);
            return dateOrder != 0
                ? dateOrder
                : (a.orderId ?? 0).compareTo(b.orderId ?? 0);
          });
        }
        return identities.values.toList();
      });
}

/// Remember date columns rather than pixels, preserving dates when resizing.
class _MonthlyScrollGroup {
  final controllers = <ScrollController>{};
  final positions = <String, Map<String, double>>{};
  String month = '';
  bool updating = false;
  VoidCallback? onSettled;
  Map<String, double> get current => positions.putIfAbsent(month, () => {});
  double column(String id) => current[id] ?? current['global'] ?? 0;
  void remember(String id, ScrollController controller, double width) {
    if (!updating && controller.hasClients) {
      current[id] = controller.offset / width;
    }
  }

  void update(ScrollController source, double width, {bool force = false}) {
    if (updating || !source.hasClients) return;
    final offset = source.offset;
    if (!force && (offset / width - (current['global'] ?? 0)).abs() < .0001) {
      return;
    }
    current
      ..clear()
      ..['global'] = offset / width;
    updating = true;
    for (final controller in controllers) {
      if (controller != source &&
          controller.hasClients &&
          (controller.offset - offset).abs() > .01) {
        controller.jumpTo(offset.clamp(0, controller.position.maxScrollExtent));
      }
    }
    updating = false;
  }
}

class _MonthlyWheelPhysics extends ClampingScrollPhysics {
  const _MonthlyWheelPhysics({super.parent});
  @override
  _MonthlyWheelPhysics applyTo(ScrollPhysics? ancestor) =>
      _MonthlyWheelPhysics(parent: buildParent(ancestor));
  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      !HardwareKeyboard.instance.isControlPressed &&
      super.shouldAcceptUserOffset(position);
}

class _MonthlyColumnPhysics extends _MonthlyWheelPhysics {
  const _MonthlyColumnPhysics(this.width, {this.canSettle, super.parent});
  final double width;
  final bool Function()? canSettle;
  @override
  _MonthlyColumnPhysics applyTo(ScrollPhysics? ancestor) =>
      _MonthlyColumnPhysics(width,
          canSettle: canSettle, parent: buildParent(ancestor));
  @override
  Simulation? createBallisticSimulation(
      ScrollMetrics position, double velocity) {
    // Linked jumpTo calls goBallistic(0). Followers must not start a competing
    // snap animation and send their intermediate positions back to the driver.
    if (canSettle?.call() == false) return null;
    final tolerance = toleranceFor(position);
    var page = position.pixels / width;
    if (velocity > tolerance.velocity) page += .5;
    if (velocity < -tolerance.velocity) page -= .5;
    final target = (page.round() * width)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(spring, position.pixels, target, velocity,
        tolerance: tolerance);
  }
}

class _MonthlyDateStrip extends StatefulWidget {
  const _MonthlyDateStrip(
      {super.key,
      required this.group,
      required this.children,
      required this.width,
      required this.id,
      this.scrollbar = false,
      this.independent = false,
      this.borderedColumns = const {}});
  final _MonthlyScrollGroup group;
  final List<Widget> children;
  final double width;
  final String id;
  final bool scrollbar, independent;
  final Set<int> borderedColumns;
  @override
  State<_MonthlyDateStrip> createState() => _MonthlyDateStripState();
}

class _MonthlyDateStripState extends State<_MonthlyDateStrip> {
  late final ScrollController controller;
  Timer? settle;
  bool snapping = false;
  bool pointerHeld = false;
  @override
  void initState() {
    super.initState();
    controller = ScrollController(
        keepScrollOffset: false,
        initialScrollOffset: widget.group.column(widget.id) * widget.width);
    widget.group.controllers.add(controller);
    controller.addListener(remember);
  }

  void remember() {
    if (widget.group.updating) return;
    if (widget.independent) {
      widget.group.remember(widget.id, controller, widget.width);
    } else {
      widget.group.update(controller, widget.width);
    }
  }

  void snap() {
    if (!mounted ||
        !controller.hasClients ||
        widget.group.updating ||
        pointerHeld ||
        snapping) {
      return;
    }
    snapping = true;
    final target = ((controller.offset / widget.width).round() * widget.width)
        .clamp(0, controller.position.maxScrollExtent)
        .toDouble();
    if ((controller.offset - target).abs() > .01) controller.jumpTo(target);
    remember();
    snapping = false;
    widget.group.onSettled?.call();
  }

  @override
  void didUpdateWidget(_MonthlyDateStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.width != widget.width) {
      final column = widget.group.column(widget.id);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !controller.hasClients) return;
        controller.jumpTo((column * widget.width)
            .clamp(0, controller.position.maxScrollExtent));
        snap();
      });
    }
  }

  @override
  void dispose() {
    settle?.cancel();
    widget.group.controllers.remove(controller);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = LayoutBuilder(builder: (context, bounds) {
      final natural = widget.children.length * widget.width;
      final maximum =
          math.max(0, (natural - bounds.maxWidth) / widget.width).ceil() *
              widget.width;
      final tail = math.max(0.0, bounds.maxWidth + maximum - natural);
      return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth != 0 || widget.group.updating || snapping) {
              return false;
            }
            if (notification is ScrollStartNotification &&
                notification.dragDetails != null &&
                !widget.independent) {
              widget.group.update(controller, widget.width, force: true);
            }
            if (notification is ScrollUpdateNotification ||
                notification is ScrollEndNotification) {
              settle?.cancel();
              settle = Timer(const Duration(milliseconds: 120), () {
                if (controller.hasClients &&
                    !controller.position.isScrollingNotifier.value) {
                  snap();
                }
              });
            }
            return false;
          },
          child: SingleChildScrollView(
              controller: controller,
              physics: _MonthlyColumnPhysics(widget.width,
                  canSettle: () => !widget.group.updating && !pointerHeld),
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (var i = 0; i < widget.children.length; i++)
                  Container(
                      key: ValueKey('monthly-column-separator-$i'),
                      width: widget.width,
                      decoration: BoxDecoration(
                          border: widget.scrollbar ||
                                  (widget.independent &&
                                      !widget.borderedColumns.contains(i))
                              ? null
                              : Border(
                                  right: BorderSide(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outline
                                          .withValues(alpha: .22),
                                      width: 1))),
                      child:
                          Center(heightFactor: 1, child: widget.children[i])),
                if (tail > 0) SizedBox(width: tail),
              ])));
    });
    return Listener(
        onPointerDown: (_) {
          pointerHeld = true;
          settle?.cancel();
        },
        onPointerUp: (_) {
          pointerHeld = false;
          settle?.cancel();
          settle = Timer(const Duration(milliseconds: 120), snap);
        },
        onPointerCancel: (_) {
          pointerHeld = false;
          settle?.cancel();
          settle = Timer(const Duration(milliseconds: 120), snap);
        },
        child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false, dragDevices: {
              PointerDeviceKind.mouse,
              PointerDeviceKind.touch,
              PointerDeviceKind.trackpad,
              PointerDeviceKind.stylus
            }),
            child: widget.scrollbar
                ? Scrollbar(
                    controller: controller,
                    thumbVisibility: true,
                    trackVisibility: true,
                    thickness: 15,
                    radius: const Radius.circular(8),
                    interactive: true,
                    scrollbarOrientation: ScrollbarOrientation.bottom,
                    child: child)
                : child));
  }
}

/// Live stock is independent of the displayed historical month. Uses StockDao rules.
class DesktopMonthlyStockSummary extends StatefulWidget {
  const DesktopMonthlyStockSummary({super.key, required this.database});
  final AppDatabase database;
  @override
  State<DesktopMonthlyStockSummary> createState() =>
      _DesktopMonthlyStockSummaryState();
}

class _DesktopMonthlyStockSummaryState
    extends State<DesktopMonthlyStockSummary> {
  late Stream<QueryRow> stream;
  @override
  void initState() {
    super.initState();
    watch();
  }

  @override
  void didUpdateWidget(DesktopMonthlyStockSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.database != widget.database) watch();
  }

  void watch() {
    final db = widget.database;
    stream = db.customSelect('''
      WITH movements AS (
        SELECT batch_id, SUM(CASE WHEN type IN (${StockMovementType.initial.index}, ${StockMovementType.inAdjust.index})
          THEN boxes ELSE -boxes END) AS delta FROM stock_movements GROUP BY batch_id
      ), reserved AS (
        SELECT oi.batch_id, SUM(oi.boxes) AS boxes FROM order_items oi
        JOIN orders o ON o.id = oi.order_id WHERE o.status != ${OrderStatus.done.index} GROUP BY oi.batch_id
      ), stock AS (
        SELECT b.initial_boxes + COALESCE(m.delta, 0) AS physical,
          MAX(b.initial_boxes + COALESCE(m.delta, 0) - b.frozen_boxes - COALESCE(r.boxes, 0), 0) AS available,
          p.pieces_per_box FROM batches b JOIN products p ON p.id = b.product_id
          LEFT JOIN movements m ON m.batch_id = b.id LEFT JOIN reserved r ON r.batch_id = b.id
      )
      SELECT COALESCE(SUM(physical), 0) AS boxes, COALESCE(SUM(physical * pieces_per_box), 0) AS pieces,
        COALESCE(SUM(available), 0) AS available_boxes,
        COALESCE(SUM(available * pieces_per_box), 0) AS available_pieces FROM stock
    ''', readsFrom: {
      db.batches,
      db.products,
      db.stockMovements,
      db.orderItems,
      db.orders
    }).watchSingle();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<QueryRow>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Text('库存读取失败');
        final row = snapshot.data;
        if (row == null) return const Text('库存读取中…');
        return Wrap(
            alignment: WrapAlignment.center,
            spacing: 20,
            runSpacing: 4,
            children: [
              Text(
                  '实时库存 ${row.read<int>('boxes')} 箱 / ${row.read<int>('pieces')} 件',
                  key: const ValueKey('monthly-stock-current')),
              Text(
                  '可用库存 ${row.read<int>('available_boxes')} 箱 / ${row.read<int>('available_pieces')} 件',
                  key: const ValueKey('monthly-stock-available')),
            ]);
      });
}

class DesktopMonthlyReport extends StatefulWidget {
  const DesktopMonthlyReport(
      {super.key,
      required this.database,
      required this.initialMonth,
      required this.onOpenOrder,
      this.preferenceStore,
      this.preferenceKey = 'monthly-report',
      this.stockInHeader = false});
  final AppDatabase database;
  final DateTime initialMonth;
  final ValueChanged<int> onOpenOrder;
  final DesktopPreferenceStore? preferenceStore;
  final String preferenceKey;
  final bool stockInHeader;
  @override
  State<DesktopMonthlyReport> createState() => _DesktopMonthlyReportState();
}

class _DesktopMonthlyReportState extends State<DesktopMonthlyReport> {
  late DateTime month;
  late DateTime requestedMonth;
  StreamSubscription<List<MonthlyBatchRow>>? subscription;
  List<MonthlyBatchRow> rows = [];
  bool loading = true;
  Object? error;
  int request = 0;
  final group = _MonthlyScrollGroup();
  final expanded = <int, int?>{};
  final vertical = ScrollController();
  Future<void> writes = Future.value();
  String? preferenceError;
  String? queuedDocument;
  int? filteredDay;
  bool preferencesLoaded = false;
  double zoom = 1;
  double fitZoom = 1;
  @override
  void initState() {
    super.initState();
    month = DateTime(widget.initialMonth.year, widget.initialMonth.month);
    requestedMonth = month;
    group.month = month.toIso8601String();
    group.onSettled = savePosition;
    restorePosition();
  }

  Future<void> restorePosition() async {
    try {
      final raw = await widget.preferenceStore?.read(widget.preferenceKey);
      if (!mounted) return;
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final savedMonth = DateTime.tryParse(data['month'] as String? ?? '');
        if (savedMonth != null) {
          month = DateTime(savedMonth.year, savedMonth.month);
        }
        final positions = data['positions'];
        if (positions is Map) {
          for (final entry in positions.entries) {
            if (entry.key is! String || entry.value is! Map) continue;
            final values = <String, double>{};
            for (final item in (entry.value as Map).entries) {
              if (item.key is String && item.value is num) {
                final value = (item.value as num).toDouble();
                if (value.isFinite && value >= 0 && value <= 30) {
                  values[item.key] = value.roundToDouble();
                }
              }
            }
            group.positions[entry.key] = values;
          }
        }
      }
    } catch (_) {
      preferenceError = '日期位置读取失败';
    }
    if (!mounted) return;
    group.month = month.toIso8601String();
    setState(() {
      preferencesLoaded = true;
      loadMonth(month);
    });
  }

  void savePosition() {
    final store = widget.preferenceStore;
    if (store == null || !preferencesLoaded) return;
    final data = jsonEncode(
        {'month': month.toIso8601String(), 'positions': group.positions});
    if (data == queuedDocument) return;
    queuedDocument = data;
    // Serialize writes: the file store uses a shared temporary file per document.
    writes = writes.then((_) async {
      await store.write(widget.preferenceKey, data);
      if (mounted && preferenceError != null) {
        setState(() => preferenceError = null);
      }
    }).catchError((Object failure) {
      if (queuedDocument == data) queuedDocument = null;
      debugPrint('月报日期位置保存失败 [${widget.preferenceKey}]: $failure');
      if (mounted) setState(() => preferenceError = '日期位置保存失败');
    });
  }

  @override
  void didUpdateWidget(DesktopMonthlyReport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.database != widget.database) {
      rows = [];
      loadMonth(month);
    }
  }

  @override
  void dispose() {
    savePosition();
    group.onSettled = null;
    request++;
    subscription?.cancel();
    vertical.dispose();
    super.dispose();
  }

  void loadMonth(DateTime value) {
    final target = DateTime(value.year, value.month);
    requestedMonth = target;
    loading = true;
    error = null;
    final token = ++request;
    subscription?.cancel();
    subscription =
        watchDesktopMonthlyReport(widget.database, target).listen((data) {
      if (!mounted || token != request) return;
      setState(() {
        if (month != target) {
          expanded.clear();
          filteredDay = null;
          group.month = target.toIso8601String();
        }
        month = target;
        rows = data;
        loading = false;
        error = null;
      });
      savePosition();
    }, onError: (Object failure) {
      if (!mounted || token != request) return;
      setState(() {
        loading = false;
        error = failure;
      });
    });
  }

  void changeMonth(DateTime value) {
    final target = DateTime(value.year, value.month);
    if (target == requestedMonth && error == null) return;
    setState(() => loadMonth(target));
  }

  void toggle(int id, int? day) => setState(() {
        if (expanded.containsKey(id) && expanded[id] == day) {
          expanded.remove(id);
        } else {
          expanded[id] = day;
        }
      });
  void toggleDayFilter(int day) => setState(() {
        filteredDay = filteredDay == day ? null : day;
      });
  Future<void> pickMonth() async {
    var year = requestedMonth.year, selected = requestedMonth.month;
    final value = await showDialog<DateTime>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: const Text('选择出库月份'),
                    content: SizedBox(
                        width: 320,
                        child: Wrap(spacing: 16, children: [
                          DropdownButton<int>(
                              value: year,
                              items: [
                                for (var y = math.min(2000, year);
                                    y <=
                                        math.max(
                                            DateTime.now().year + 10, year);
                                    y++)
                                  DropdownMenuItem(
                                      value: y, child: Text('$y 年'))
                              ],
                              onChanged: (value) {
                                if (value != null) update(() => year = value);
                              }),
                          DropdownButton<int>(
                              value: selected,
                              items: [
                                for (var m = 1; m <= 12; m++)
                                  DropdownMenuItem(
                                      value: m, child: Text('$m 月'))
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  update(() => selected = value);
                                }
                              })
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () =>
                              Navigator.pop(context, DateTime(year, selected)),
                          child: const Text('应用'))
                    ])));
    if (value != null && mounted) changeMonth(value);
  }

  @override
  Widget build(BuildContext context) {
    if (!preferencesLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final total = rows.fold(MonthlyQuantity.zero, (a, b) => a + b.total);
    return LayoutBuilder(builder: (context, bounds) {
      return Column(key: const ValueKey('desktop-monthly-report'), children: [
        if (!widget.stockInHeader ||
            bounds.maxWidth <
                900 * MediaQuery.textScalerOf(context).scale(14) / 14)
          Padding(
              padding: const EdgeInsets.all(8),
              child: DesktopMonthlyStockSummary(database: widget.database)),
        Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
                spacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                      key: const ValueKey('monthly-previous'),
                      tooltip: '上个月',
                      onPressed: () => changeMonth(DateTime(
                          requestedMonth.year, requestedMonth.month - 1)),
                      icon: const Icon(Icons.chevron_left)),
                  TextButton(
                      key: const ValueKey('monthly-month'),
                      onPressed: pickMonth,
                      child: Text('${month.year}年 ${month.month}月')),
                  IconButton(
                      key: const ValueKey('monthly-next'),
                      tooltip: '下个月',
                      onPressed: () => changeMonth(DateTime(
                          requestedMonth.year, requestedMonth.month + 1)),
                      icon: const Icon(Icons.chevron_right)),
                  TextButton(
                      key: const ValueKey('monthly-fit'),
                      onPressed: () => setState(() => zoom = fitZoom),
                      child: const Text('显示全月')),
                  TextButton(
                      key: const ValueKey('monthly-zoom'),
                      onPressed: () => setState(() => zoom = 1),
                      child: Text('${(zoom * 100).round()}%')),
                  Tooltip(
                      message: total.text,
                      child: Text('${total.boxes} 箱',
                          key: const ValueKey('monthly-total'),
                          style: Theme.of(context).textTheme.titleMedium)),
                  if (filteredDay != null)
                    InputChip(
                        key: const ValueKey('monthly-day-filter'),
                        label: Text(
                            '仅看 ${month.month}.$filteredDay · ${rows.where((r) => (r.days[filteredDay]?.boxes ?? 0) != 0 || (r.days[filteredDay]?.pieces ?? 0) != 0).length} 个批号'),
                        deleteButtonTooltipMessage: '恢复全部批号',
                        onDeleted: () => setState(() => filteredDay = null)),
                ])),
        SizedBox(
            height: 3, child: loading ? const LinearProgressIndicator() : null),
        if (preferenceError != null) Text(preferenceError!),
        if (error != null)
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    const Text('月报读取失败'),
                    TextButton(
                        onPressed: () => changeMonth(requestedMonth),
                        child: const Text('重试')),
                  ])),
        Expanded(
            child: Stack(children: [
          Positioned.fill(
              child: AbsorbPointer(
                  absorbing: loading,
                  child: LayoutBuilder(builder: (context, bounds) {
                    final textScale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    final days = DateTime(month.year, month.month + 1, 0).day;
                    fitZoom = math.min(
                        1.0,
                        bounds.maxWidth /
                            ((264 + 128 + 112 * days) * textScale));
                    final currentZoom = zoom.clamp(math.min(.15, fitZoom), 1.5);
                    return Listener(
                        onPointerSignal: (event) {
                          if (event is PointerScrollEvent &&
                              HardwareKeyboard.instance.isControlPressed) {
                            GestureBinding.instance.pointerSignalResolver
                                .register(event, (_) {
                              setState(() => zoom = (currentZoom *
                                      (event.scrollDelta.dy > 0 ? .9 : 1 / .9))
                                  .clamp(math.min(.15, fitZoom), 1.5));
                            });
                          }
                        },
                        child: ClipRect(
                            child: OverflowBox(
                                alignment: Alignment.topLeft,
                                minWidth: bounds.maxWidth / currentZoom,
                                maxWidth: bounds.maxWidth / currentZoom,
                                minHeight: bounds.maxHeight / currentZoom,
                                maxHeight: bounds.maxHeight / currentZoom,
                                child: Transform.scale(
                                    key: const ValueKey('monthly-table-scale'),
                                    scale: currentZoom.toDouble(),
                                    alignment: Alignment.topLeft,
                                    child: table(
                                        context,
                                        BoxConstraints.tight(Size(
                                            bounds.maxWidth / currentZoom,
                                            bounds.maxHeight / currentZoom)),
                                        rows)))));
                  }))),
          if (loading)
            Positioned(
                right: 12,
                bottom: 12,
                child: IgnorePointer(
                    child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8)),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Text(
                          '正在读取 ${requestedMonth.year}年 ${requestedMonth.month}月')),
                ))),
        ])),
      ]);
    });
  }

  Widget table(
      BuildContext context, BoxConstraints bounds, List<MonthlyBatchRow> rows) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final compact = bounds.maxWidth < 520 * scale;
    final identityWidth = 264 * scale, dayWidth = 112 * scale;
    final totalWidth =
        compact ? math.min(128 * scale, bounds.maxWidth * .32) : 128 * scale;
    final height = 52 * scale;
    final rowHeight = 64 * scale;
    final dateHeight = 40 * scale;
    final visibleRows = filteredDay == null
        ? rows
        : rows
            .where((row) =>
                (row.days[filteredDay]?.boxes ?? 0) != 0 ||
                (row.days[filteredDay]?.pieces ?? 0) != 0)
            .toList();
    final count = DateTime(month.year, month.month + 1, 0).day;
    final totals = <int, MonthlyQuantity>{};
    for (final row in rows) {
      for (final day in row.days.entries) {
        totals[day.key] = (totals[day.key] ?? MonthlyQuantity.zero) + day.value;
      }
    }
    Widget strip(List<Widget> children,
        {String id = 'global',
        bool scrollbar = false,
        bool independent = false,
        bool packed = false,
        Set<int> borderedColumns = const {}}) {
      if (packed) {
        // Keep temporary compressed dates separate from saved calendar offsets.
        return ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false, dragDevices: {
              PointerDeviceKind.mouse,
              PointerDeviceKind.touch,
              PointerDeviceKind.trackpad,
              PointerDeviceKind.stylus
            }),
            child: SingleChildScrollView(
                key: ValueKey('monthly-packed-strip-$id'),
                scrollDirection: Axis.horizontal,
                primary: false,
                child: Row(children: [
                  for (final child in children)
                    Container(
                        width: dayWidth,
                        decoration: BoxDecoration(
                            border: Border(
                                right: BorderSide(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outline
                                        .withValues(alpha: .22)))),
                        child: child)
                ])));
      }
      return _MonthlyDateStrip(
          key: ValueKey('${group.month}-$id-${scrollbar ? 'bar' : 'strip'}'),
          group: group,
          id: id,
          width: dayWidth,
          scrollbar: scrollbar,
          independent: independent,
          borderedColumns: borderedColumns,
          children: children);
    }

    Widget split(Widget identity, Widget dates, Widget total) => compact
        ? Column(children: [
            Row(children: [
              Expanded(child: identity),
              Container(
                  width: totalWidth,
                  decoration: BoxDecoration(
                      border: Border(
                          left: BorderSide(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outline
                                  .withValues(alpha: .22),
                              width: 1))),
                  child: total)
            ]),
            dates
          ])
        : Row(children: [
            Container(
                width: identityWidth,
                decoration: BoxDecoration(
                    border: Border(
                        right: BorderSide(
                            color: Theme.of(context)
                                .colorScheme
                                .outline
                                .withValues(alpha: .22),
                            width: 1))),
                child: identity),
            Expanded(child: dates),
            Container(
                width: totalWidth,
                decoration: BoxDecoration(
                    border: Border(
                        left: BorderSide(
                            color: Theme.of(context)
                                .colorScheme
                                .outline
                                .withValues(alpha: .22),
                            width: 1))),
                child: total)
          ]);
    Widget quantity(MonthlyQuantity value,
        {bool emptyDash = false, bool hoverDetails = true, Key? key}) {
      final empty = emptyDash && value.boxes == 0 && value.pieces == 0;
      final label = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(empty ? '' : '${value.boxes} 箱',
              key: key, textAlign: TextAlign.center));
      return hoverDetails && !empty
          ? Tooltip(message: value.text, child: label)
          : label;
    }

    Widget identityColumns(Widget code, Widget batch, {Widget? arrow}) =>
        Row(children: [
          Expanded(
              flex: 5,
              child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(children: [
                    arrow ?? const SizedBox(width: 18),
                    const SizedBox(width: 6),
                    Expanded(child: code)
                  ]))),
          Expanded(
              flex: 7,
              child: Padding(padding: const EdgeInsets.all(8), child: batch)),
        ]);
    // The date strip reserves one logical pixel for the column separator.
    final headerHeight = dayWidth - 1 - height;
    final result = Column(children: [
      split(
          Column(children: [
            ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: SizedBox(
                    height: headerHeight,
                    child: identityColumns(
                        const Text('产品码'), const Text('批号 / 日期')))),
            SizedBox(height: height, child: const Center(child: Text('每日合计'))),
          ]),
          strip([
            for (var day = 1; day <= count; day++)
              Semantics(
                  selected: filteredDay == day,
                  child: Material(
                      color: filteredDay == day
                          ? Theme.of(context).colorScheme.primaryContainer
                          : Colors.transparent,
                      child: InkWell(
                          key: ValueKey('monthly-day-filter-$day'),
                          onTap: (totals[day]?.boxes ?? 0) == 0 &&
                                  (totals[day]?.pieces ?? 0) == 0
                              ? null
                              : () => toggleDayFilter(day),
                          child: Column(children: [
                            Ink(
                                color: filteredDay == day
                                    ? Colors.transparent
                                    : Theme.of(context)
                                        .colorScheme
                                        .surfaceContainerLow,
                                height: headerHeight,
                                width: double.infinity,
                                child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text('${month.month}.$day',
                                          key: ValueKey('monthly-day-$day'),
                                          textAlign: TextAlign.center),
                                      Text(
                                          '星期${'一二三四五六日'[DateTime(month.year, month.month, day).weekday - 1]}',
                                          key: ValueKey('monthly-weekday-$day'),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall),
                                    ])),
                            SizedBox(
                                height: height,
                                child: Center(
                                    child: quantity(
                                        totals[day] ?? MonthlyQuantity.zero,
                                        emptyDash: true,
                                        key: ValueKey(
                                            'monthly-day-total-$day')))),
                          ])))),
          ]),
          Column(children: [
            ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: SizedBox(
                    height: headerHeight,
                    width: double.infinity,
                    child: const Center(
                        child: Text('月合计\n箱', textAlign: TextAlign.center)))),
            SizedBox(
                height: height,
                child: Center(
                    child: quantity(rows.fold(
                        MonthlyQuantity.zero, (a, b) => a + b.total)))),
          ])),
      Divider(
          key: const ValueKey('monthly-summary-divider'),
          height: 1,
          thickness: 1,
          color: Theme.of(context).colorScheme.outline.withValues(alpha: .35)),
      Expanded(
          child: visibleRows.isEmpty
              ? Center(child: Text(loading ? '' : '本月无出库记录'))
              : ListView.builder(
                  physics: const _MonthlyWheelPhysics(),
                  controller: vertical,
                  itemCount: visibleRows.length,
                  itemBuilder: (context, index) {
                    final row = visibleRows[index];
                    final id = row.batchId.toString();
                    final open = expanded.containsKey(row.batchId),
                        day = expanded[row.batchId];
                    final identity = InkWell(
                        key: ValueKey('monthly-identity-$id'),
                        onTap: () => toggle(row.batchId, null),
                        child: SizedBox(
                            height: rowHeight,
                            child: identityColumns(
                                Tooltip(
                                    message: row.name, child: Text(row.code)),
                                Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(row.batch,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      Text(row.dateBatch, maxLines: 1)
                                    ]),
                                arrow: Icon(
                                    open
                                        ? Icons.expand_less
                                        : Icons.expand_more,
                                    size: 18))));
                    return Column(key: ValueKey('monthly-row-$id'), children: [
                      Material(
                          color: open
                              ? Theme.of(context).colorScheme.primaryContainer
                              : Colors.transparent,
                          child: split(
                              identity,
                              strip(
                                  [
                                    for (var d = 1; d <= count; d++)
                                      if (!(open && day == null) ||
                                          (row.days[d]?.boxes ?? 0) != 0 ||
                                          (row.days[d]?.pieces ?? 0) != 0)
                                        InkWell(
                                            key:
                                                ValueKey('monthly-cell-$id-$d'),
                                            onTap: (row.days[d]?.boxes ?? 0) ==
                                                        0 &&
                                                    (row.days[d]?.pieces ??
                                                            0) ==
                                                        0
                                                ? null
                                                : () => toggle(row.batchId, d),
                                            child: (row.days[d]?.boxes ?? 0) ==
                                                        0 &&
                                                    (row.days[d]?.pieces ??
                                                            0) ==
                                                        0
                                                ? SizedBox(height: rowHeight)
                                                : Column(children: [
                                                    Container(
                                                        key: ValueKey(
                                                            'monthly-date-highlight-$id-$d'),
                                                        height: dateHeight,
                                                        width: double.infinity,
                                                        color: const Color(
                                                            0xfffff3b0),
                                                        child: Column(
                                                            mainAxisAlignment:
                                                                MainAxisAlignment
                                                                    .center,
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Text(
                                                                  '${month.month}.$d',
                                                                  key: ValueKey(
                                                                      'monthly-row-date-$id-$d'),
                                                                  style: Theme.of(
                                                                          context)
                                                                      .textTheme
                                                                      .bodySmall
                                                                      ?.copyWith(
                                                                          color:
                                                                              Colors.black87)),
                                                              Text(
                                                                  '星期${'一二三四五六日'[DateTime(month.year, month.month, d).weekday - 1]}',
                                                                  style: Theme.of(
                                                                          context)
                                                                      .textTheme
                                                                      .bodySmall
                                                                      ?.copyWith(
                                                                          color:
                                                                              Colors.black87)),
                                                            ])),
                                                    _MonthlyOrderHover(
                                                        sources: row.sources
                                                            .where((s) =>
                                                                s.date.day == d)
                                                            .toList(),
                                                        child: Container(
                                                            key: ValueKey(
                                                                'monthly-filled-$id-$d'),
                                                            width:
                                                                double.infinity,
                                                            height: rowHeight -
                                                                dateHeight,
                                                            decoration: BoxDecoration(
                                                                color: (row.days[d]?.boxes ?? 0) == 0 && (row.days[d]?.pieces ?? 0) == 0
                                                                    ? null
                                                                    : const Color(
                                                                        0xfffff3b0)),
                                                            child: Center(
                                                                child: DefaultTextStyle.merge(
                                                                    style: TextStyle(
                                                                        fontWeight: (row.days[d]?.boxes ?? 0) == 0 && (row.days[d]?.pieces ?? 0) == 0 ? FontWeight.normal : FontWeight.w600,
                                                                        color: row.days.containsKey(d) ? Colors.black87 : Theme.of(context).colorScheme.onSurface),
                                                                    child: quantity(row.days[d] ?? MonthlyQuantity.zero, emptyDash: true, hoverDetails: false)))))
                                                  ]))
                                  ],
                                  id: id,
                                  independent: true,
                                  packed: open && day == null,
                                  borderedColumns: {
                                    for (var d = 1; d <= count; d++)
                                      if ((row.days[d]?.boxes ?? 0) != 0 ||
                                          (row.days[d]?.pieces ?? 0) != 0)
                                        d - 1
                                  }),
                              InkWell(
                                  key: ValueKey('monthly-row-total-$id'),
                                  onTap: () => toggle(row.batchId, null),
                                  child: SizedBox(
                                      height: rowHeight,
                                      child: Center(
                                          child: quantity(row.total)))))),
                      if (open) details(row, day, bounds.maxWidth),
                      Divider(
                          height: 1,
                          thickness: 1,
                          color: Theme.of(context)
                              .colorScheme
                              .outline
                              .withValues(alpha: .22)),
                    ]);
                  })),
      split(
          const SizedBox.shrink(),
          strip([for (var d = 1; d <= count; d++) const SizedBox(height: 24)],
              scrollbar: true),
          const SizedBox.shrink()),
    ]);
    final minimumHeight = (compact ? 440 : 300) * scale;
    if (bounds.maxHeight < minimumHeight) {
      return SingleChildScrollView(
          child: SizedBox(height: minimumHeight, child: result));
    }
    return result;
  }

  Widget details(MonthlyBatchRow row, int? day, double width) {
    final sources = row.sources
        .where((source) => day == null || source.date.day == day)
        .toList();
    final total = sources.fold(MonthlyQuantity.zero, (a, b) => a + b.quantity);
    return Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
            width: math.min(width, 720),
            child: Padding(
                key: ValueKey('monthly-details-${row.batchId}'),
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '${row.code} ${row.name} · ${row.batch} / ${row.dateBatch}',
                          style: Theme.of(context).textTheme.titleSmall),
                      Wrap(
                          spacing: 16,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(day == null
                                ? '当月订单来源'
                                : '${month.month}.$day 订单来源'),
                            Text(total.text),
                            if (day != null)
                              TextButton(
                                  onPressed: () => setState(
                                      () => expanded[row.batchId] = null),
                                  child: const Text('查看整月')),
                            TextButton(
                                onPressed: () => setState(
                                    () => expanded.remove(row.batchId)),
                                child: const Text('收起')),
                          ]),
                      if (sources.isEmpty)
                        const Padding(
                            padding: EdgeInsets.all(8), child: Text('当日无出库记录')),
                      LayoutBuilder(builder: (context, bounds) {
                        final scale =
                            MediaQuery.textScalerOf(context).scale(14) / 14;
                        Widget cell(String text, {bool header = false}) =>
                            Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 10),
                                child: Text(text,
                                    style: header
                                        ? const TextStyle(
                                            fontWeight: FontWeight.w600)
                                        : null));
                        return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SizedBox(
                                width: math.max(bounds.maxWidth, 620 * scale),
                                child: Table(
                                    defaultVerticalAlignment:
                                        TableCellVerticalAlignment.middle,
                                    columnWidths: const {
                                      0: FlexColumnWidth(1.1),
                                      1: FlexColumnWidth(1.8),
                                      2: FlexColumnWidth(1.5),
                                      3: FlexColumnWidth(1.8)
                                    },
                                    children: [
                                      TableRow(
                                          key: ValueKey(
                                              'monthly-source-header-${row.batchId}'),
                                          decoration: BoxDecoration(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .surfaceContainerLow),
                                          children: [
                                            for (final title in [
                                              '日期',
                                              '客户',
                                              '订单号',
                                              '出库数量',
                                              '板数'
                                            ])
                                              cell(title, header: true)
                                          ]),
                                      for (final source in sources)
                                        TableRow(children: [
                                          for (final text in [
                                            desktopDate(source.date),
                                            source.merchant,
                                            source.waybill,
                                            source.quantity.text,
                                            source.boardText
                                          ])
                                            InkWell(
                                                onTap: source.orderId == null ||
                                                        source.waybill ==
                                                            '订单来源已缺失'
                                                    ? null
                                                    : () => widget.onOpenOrder(
                                                        source.orderId!),
                                                child: cell(text))
                                        ])
                                    ])));
                      }),
                    ]))));
  }
}
