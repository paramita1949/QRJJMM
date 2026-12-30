import 'dart:convert';
import 'package:qrscan_windows/data/location_photos.dart';

import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:drift/drift.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'desktop_dates.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';

enum DesktopOrderSort {
  unfinishedNewest('未完成优先 · 最新'),
  newest('创建时间 · 最新'),
  oldest('创建时间 · 最早'),
  modified('最近修改'),
  waybillDate('运单日期 · 最新');

  const DesktopOrderSort(this.label);
  final String label;
  String get sql => switch (this) {
        unfinishedNewest =>
          'CASE WHEN o.status = 2 THEN 1 ELSE 0 END ASC, o.created_at DESC, o.id DESC',
        newest => 'o.created_at DESC, o.id DESC',
        oldest => 'o.created_at ASC, o.id ASC',
        modified => 'COALESCE(o.updated_at,o.created_at) DESC, o.id DESC',
        waybillDate => 'o.order_date DESC, o.id DESC',
      };
}

enum DesktopOrderRule {
  all('全部商品条件'),
  partial('未拣齐'),
  ready('拣齐待确认'),
  empty('缺商品');

  const DesktopOrderRule(this.label);
  final String label;
}

class DesktopOverview {
  const DesktopOverview(
      {required this.inventoryPieces,
      required this.frozenBoxes,
      required this.todayOrders,
      required this.unfinishedOrders,
      this.periodOrders = 0,
      this.pendingOrders = 0,
      this.pickedOrders = 0,
      this.allPendingOrders = 0,
      this.allPickedOrders = 0,
      this.doneOrders = 0,
      this.inventoryChange = 0});
  final int periodOrders,
      pendingOrders,
      pickedOrders,
      allPendingOrders,
      allPickedOrders,
      doneOrders,
      inventoryChange;
  final int inventoryPieces;
  final int frozenBoxes;
  final int todayOrders;
  final int unfinishedOrders;
}

class DesktopChartPoint {
  const DesktopChartPoint(
      {required this.start,
      required this.end,
      required this.label,
      this.orders = 0,
      this.inbound = 0,
      this.outbound = 0});
  final DateTime start;
  final DateTime end;
  final String label;
  final int orders;
  final int inbound;
  final int outbound;
}

class DesktopPickingSource {
  const DesktopPickingSource(this.orderId, this.waybill, this.merchant,
      this.date, this.status, this.scannerGun, this.boxes,
      {this.boxesPerBoard, this.boxesPerLayer});
  final int orderId, boxes;
  final int? boxesPerBoard, boxesPerLayer;
  final String waybill, merchant;
  final DateTime date;
  final OrderStatus status;
  final String? scannerGun;
}

class DesktopPickingRow {
  const DesktopPickingRow(
      {required this.productCode,
      required this.productName,
      required this.batchId,
      required this.actualBatch,
      required this.dateBatch,
      required this.boxes,
      required this.pieces,
      required this.orderIds,
      this.sources = const [],
      this.location,
      this.locationPhotos = const [],
      this.boxesPerBoard = 1,
      this.boxesPerLayer,
      this.batchCodeVariants = const [],
      this.availableAfterReserveBoxes = 0,
      this.actualInventoryBoxes = 0,
      this.merchantNames = const []});
  final String productCode, productName, actualBatch, dateBatch;
  final int batchId,
      boxes,
      pieces,
      boxesPerBoard,
      availableAfterReserveBoxes,
      actualInventoryBoxes;
  final int? boxesPerLayer;
  final String? location;
  final List<String> locationPhotos;
  final List<int> orderIds;
  final List<DesktopPickingSource> sources;
  final List<String> batchCodeVariants, merchantNames;
  String get key => '$productCode|$actualBatch|$dateBatch';
}

class DesktopOrderBatchProgress {
  const DesktopOrderBatchProgress(
      this.id, this.batch, this.requiresTs, this.pickedLines, this.lines,
      {required this.productCode,
      this.dateBatch = '',
      this.boxes = 0,
      this.boxesPerBoard});
  final int id, pickedLines, lines;
  final int boxes;
  final int? boxesPerBoard;
  final String batch, productCode, dateBatch;
  final bool requiresTs;

  String get boardLabel {
    final size = boxesPerBoard;
    if (size == null || size <= 0 || boxes < size) return '';
    final rest = boxes % size;
    return '${boxes ~/ size}板${rest == 0 ? '' : '+$rest箱'}';
  }

  double get fraction => lines == 0 ? 0 : pickedLines / lines;
}

class DesktopOrderRow {
  const DesktopOrderRow(
      {required this.id,
      required this.waybill,
      required this.merchant,
      required this.date,
      required this.status,
      required this.urgent,
      required this.boxes,
      required this.lines,
      this.scannerGun,
      this.batches = const [],
      DateTime? createdAt})
      : createdAt = createdAt ?? date;
  final int id;
  final String waybill;
  final String merchant;
  final DateTime date, createdAt;
  final OrderStatus status;
  final bool urgent;
  final int boxes;
  final int lines;
  final String? scannerGun;
  final List<DesktopOrderBatchProgress> batches;
}

/// Read-only queries. The shell never owns, closes, or replaces this database.
class DesktopData {
  DesktopData(this.database);
  final AppDatabase database;

  Future<DesktopOverview> overview(
      {DateTime? now, DateTimeRange? range}) async {
    final today = now ?? DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final row = await database.customSelect('''
      SELECT COALESCE(SUM(CASE WHEN order_date >= ? AND order_date < ?
        THEN 1 ELSE 0 END), 0) AS today,
        COALESCE(SUM(CASE WHEN status != ? THEN 1 ELSE 0 END), 0) AS unfinished,
        COALESCE(SUM(CASE WHEN status = ${OrderStatus.pending.index} THEN 1 ELSE 0 END), 0) AS all_pending,
        COALESCE(SUM(CASE WHEN status = ${OrderStatus.picked.index} THEN 1 ELSE 0 END), 0) AS all_picked
      FROM orders
    ''', variables: [
      Variable.withDateTime(start),
      Variable.withDateTime(DateTime(start.year, start.month, start.day + 1)),
      Variable.withInt(OrderStatus.done.index),
    ], readsFrom: {
      database.orders
    }).getSingle();
    final periodStart = range == null
        ? DateTime(today.year, today.month, today.day - 6)
        : desktopDay(range.start);
    final periodEnd = range == null
        ? DateTime(today.year, today.month, today.day + 1)
        : DateTime(range.end.year, range.end.month, range.end.day + 1);
    final period = await database.customSelect('''SELECT COUNT(*) AS total,
      COALESCE(SUM(CASE WHEN status=0 THEN 1 ELSE 0 END),0) AS pending,
      COALESCE(SUM(CASE WHEN status=1 THEN 1 ELSE 0 END),0) AS picked,
      COALESCE(SUM(CASE WHEN status=2 THEN 1 ELSE 0 END),0) AS done
      FROM orders WHERE created_at >= ? AND created_at < ?''', variables: [
      Variable.withDateTime(periodStart),
      Variable.withDateTime(periodEnd)
    ], readsFrom: {
      database.orders
    }).getSingle();
    final stock = StockDao(database);
    final atEnd = periodEnd.subtract(const Duration(seconds: 1));
    final atStart = periodStart.subtract(const Duration(seconds: 1));
    return DesktopOverview(
      inventoryPieces: await stock.totalInventoryPiecesAt(atEnd),
      frozenBoxes: await stock.totalFrozenBoxes(),
      todayOrders: row.read<int>('today'),
      unfinishedOrders: row.read<int>('unfinished'),
      periodOrders: period.read<int>('total'),
      pendingOrders: period.read<int>('pending'),
      pickedOrders: period.read<int>('picked'),
      allPendingOrders: row.read<int>('all_pending'),
      allPickedOrders: row.read<int>('all_picked'),
      doneOrders: period.read<int>('done'),
      inventoryChange: await stock.totalInventoryPiecesAt(atEnd) -
          await stock.totalInventoryPiecesAt(atStart),
    );
  }

  /// Explicit local calendar boundaries passed through Drift's DateTime
  /// variables avoid SQLite UTC strftime changing a local day/month.
  Future<List<DesktopChartPoint>> chart(
      {DateTime? now,
      bool monthly = false,
      int count = 7,
      DateTimeRange? range,
      bool createdDate = false}) async {
    if (count < 1 || count > 36) throw RangeError.range(count, 1, 36);
    final date = now ?? DateTime.now();
    final List<DesktopChartPoint> periods;
    if (range != null) {
      final start = desktopDay(range.start),
          end = DateTime(range.end.year, range.end.month, range.end.day + 1);
      final days = end.difference(start).inDays;
      if (days < 1) throw ArgumentError('Invalid date range');
      count = days.clamp(1, 36);
      periods = List.generate(count, (i) {
        final a = start.add(Duration(days: (i * days / count).floor()));
        final b = start.add(Duration(days: ((i + 1) * days / count).floor()));
        return DesktopChartPoint(
            start: a, end: b, label: '${a.month}/${a.day}');
      });
    } else {
      periods = List.generate(count, (index) {
        final offset = index - count + 1;
        final start = monthly
            ? DateTime(date.year, date.month + offset)
            : DateTime(date.year, date.month, date.day + offset);
        final end = monthly
            ? DateTime(start.year, start.month + 1)
            : DateTime(start.year, start.month, start.day + 1);
        return DesktopChartPoint(
            start: start,
            end: end,
            label: monthly
                ? '${start.year}-${start.month.toString().padLeft(2, '0')}'
                : '${start.month}/${start.day}');
      });
    }
    final placeholders = List.filled(count, '(?, ?, ?)').join(', ');
    final variables = <Variable>[];
    for (var index = 0; index < periods.length; index++) {
      variables.addAll([
        Variable.withInt(index),
        Variable.withDateTime(periods[index].start),
        Variable.withDateTime(periods[index].end)
      ]);
    }
    // Separate aggregates prevent multiplying order counts by movement rows.
    final rows = await database
        .customSelect(
            '''
      WITH periods(position, starts, ends) AS (VALUES $placeholders),
      order_counts AS (
        SELECT p.position, COUNT(o.id) AS orders
        FROM periods p LEFT JOIN orders o
          ON o.${createdDate ? 'created_at' : 'order_date'} >= p.starts AND o.${createdDate ? 'created_at' : 'order_date'} < p.ends
        GROUP BY p.position
      ), flows AS (
        SELECT p.position,
          COALESCE(SUM(CASE WHEN m.type IN
            (${StockMovementType.initial.index}, ${StockMovementType.inAdjust.index})
            THEN m.boxes ELSE 0 END), 0) AS inbound,
          COALESCE(SUM(CASE WHEN m.type IN
            (${StockMovementType.orderOut.index}, ${StockMovementType.transferOut.index},
             ${StockMovementType.lossOut.index})
            THEN m.boxes ELSE 0 END), 0) AS outbound
        FROM periods p LEFT JOIN stock_movements m
          ON m.movement_date >= p.starts AND m.movement_date < p.ends
        GROUP BY p.position
      )
      SELECT p.position, o.orders, f.inbound, f.outbound
      FROM periods p JOIN order_counts o ON o.position = p.position
        JOIN flows f ON f.position = p.position
      ORDER BY p.position
    ''',
            variables: variables,
            readsFrom: {database.orders, database.stockMovements})
        .get();
    return List.unmodifiable(rows.map((row) {
      final period = periods[row.read<int>('position')];
      return DesktopChartPoint(
          start: period.start,
          end: period.end,
          label: period.label,
          orders: row.read<int>('orders'),
          inbound: row.read<int>('inbound'),
          outbound: row.read<int>('outbound'));
    }));
  }

  (List<String>, List<Variable>) _scope(
      {String search = '',
      DesktopOrderRule rule = DesktopOrderRule.all,
      bool createdDate = false,
      OrderStatus? status,
      DateTimeRange? range,
      bool urgentOnly = false,
      bool exceptionOnly = false,
      bool pickedOnly = false,
      int? batchId,
      int? orderId}) {
    final conditions = <String>[];
    final variables = <Variable>[];
    if (orderId != null) {
      conditions.add('o.id = ?');
      variables.add(Variable.withInt(orderId));
    } else {
      if (search.trim().isNotEmpty) {
        conditions.add(
            "(instr(o.waybill_no, ?) > 0 OR instr(o.merchant_name, ?) > 0 OR instr(COALESCE(o.remark,''), ?) > 0 OR EXISTS (SELECT 1 FROM order_items si JOIN products p ON p.id=si.product_id JOIN batches b ON b.id=si.batch_id WHERE si.order_id=o.id AND (instr(p.name, ?) > 0 OR instr(p.code, ?) > 0 OR instr(b.actual_batch, ?) > 0 OR instr(b.date_batch, ?) > 0 OR instr(COALESCE(b.location,''), ?) > 0)))");
        variables.addAll(
            List.generate(8, (_) => Variable.withString(search.trim())));
      }
      if (status != null) {
        conditions.add('o.status = ?');
        variables.add(Variable.withInt(status.index));
      }
      if (range != null) {
        final field = createdDate ? 'o.created_at' : 'o.order_date';
        conditions.add('$field >= ? AND $field < ?');
        variables.addAll([
          Variable.withDateTime(desktopDay(range.start)),
          Variable.withDateTime(
              DateTime(range.end.year, range.end.month, range.end.day + 1))
        ]);
      }
      if (rule == DesktopOrderRule.partial) {
        conditions.add(
            'o.status=0 AND EXISTS (SELECT 1 FROM order_items r WHERE r.order_id=o.id AND r.is_picked=0)');
      }
      if (rule == DesktopOrderRule.ready) {
        conditions.add(
            'o.status=0 AND EXISTS (SELECT 1 FROM order_items r WHERE r.order_id=o.id) AND NOT EXISTS (SELECT 1 FROM order_items r WHERE r.order_id=o.id AND r.is_picked=0)');
      }
      if (rule == DesktopOrderRule.empty) {
        conditions.add(
            'NOT EXISTS (SELECT 1 FROM order_items r WHERE r.order_id=o.id)');
      }
      if (urgentOnly) conditions.add('o.is_urgent = 1 AND o.status != 2');
      if (exceptionOnly) {
        conditions.add(
            'EXISTS (SELECT 1 FROM order_items e WHERE e.order_id=o.id AND e.is_exception=1)');
      }
      if (pickedOnly) {
        conditions.add(
            'EXISTS (SELECT 1 FROM order_items e WHERE e.order_id=o.id AND e.is_picked=1)');
      }
      if (batchId != null) {
        conditions.add(
            'EXISTS (SELECT 1 FROM order_items e WHERE e.order_id=o.id AND e.batch_id=?)');
        variables.add(Variable.withInt(batchId));
      }
    }
    return (conditions, variables);
  }

  /// Mobile aggregation identity and stock calculations, adapted to a watched desktop query.
  /// Date filtering intentionally uses the waybill date, not creation-time sorting.
  Stream<List<DesktopPickingRow>> watchPickingSummary(
      {required bool picked,
      String search = '',
      DesktopOrderRule rule = DesktopOrderRule.all,
      bool createdDate = false,
      OrderStatus? status,
      DateTimeRange? range,
      bool urgentOnly = false,
      bool exceptionOnly = false,
      bool pickedOnly = false,
      int? batchId,
      int? orderId,
      bool unfinishedOnly = true,
      List<String> merchantNames = const []}) {
    final effectiveStatus = picked
        ? (unfinishedOnly ? null : status)
        : (status ?? OrderStatus.pending);
    final (conditions, variables) = _scope(
        search: search,
        rule: rule,
        createdDate: false,
        status: effectiveStatus,
        range: range,
        urgentOnly: urgentOnly,
        exceptionOnly: exceptionOnly,
        pickedOnly: pickedOnly,
        batchId: batchId,
        orderId: orderId);
    conditions.add('i.is_picked = ?');
    variables.add(Variable.withBool(picked));
    if (picked && unfinishedOnly) conditions.add('o.status != 2');
    if (!picked &&
        (status == OrderStatus.picked || status == OrderStatus.done)) {
      conditions.add('0=1');
    }
    if (batchId != null) {
      conditions.add('i.batch_id = ?');
      variables.add(Variable.withInt(batchId));
    }
    if (merchantNames.isNotEmpty) {
      conditions.add(
          'o.merchant_name IN (${List.filled(merchantNames.length, '?').join(',')})');
      variables.addAll(merchantNames.map(Variable.withString));
    }
    return database
        .customSelect(
            '''WITH sources AS (
        SELECT p.code,MAX(p.name) AS name,MIN(b.id) AS batch_id,b.actual_batch,b.date_batch,
          o.id AS order_id,o.waybill_no,o.merchant_name,o.order_date,o.status,o.scanner_gun,
          SUM(i.boxes) AS boxes,SUM(i.boxes*i.pieces_per_box) AS pieces,
          CASE WHEN MIN(b.boxes_per_board) = MAX(b.boxes_per_board)
            THEN MAX(b.boxes_per_board) END AS board_size,
          CASE WHEN COUNT(b.boxes_per_layer) = COUNT(*)
              AND MIN(b.boxes_per_layer) = MAX(b.boxes_per_layer)
            THEN MAX(b.boxes_per_layer) END AS layer_size
        FROM orders o JOIN order_items i ON i.order_id=o.id
        JOIN products p ON p.id=i.product_id JOIN batches b ON b.id=i.batch_id
        WHERE ${conditions.join(' AND ')}
        GROUP BY p.code,b.actual_batch,b.date_batch,o.id
      )
      SELECT code,MAX(name) AS name,MIN(batch_id) AS batch_id,actual_batch,date_batch,
        SUM(boxes) AS boxes,SUM(pieces) AS pieces,
        json_group_array(json_array(order_id,waybill_no,merchant_name,order_date,status,scanner_gun,boxes,board_size,layer_size)) AS sources
      FROM sources GROUP BY code,actual_batch,date_batch ORDER BY code,date_batch,actual_batch''',
            variables: variables,
            readsFrom: {
              database.orders,
              database.orderItems,
              database.products,
              database.batches,
              database.stockMovements
            })
        .watch()
        .asyncMap((rows) async {
      // Read each matching batch's photos once, using the quantity query scope.
      final photosByKey = <(String, String, String), Set<String>>{};
      if (rows.isNotEmpty) {
        final photoRows = await database.customSelect('''
          SELECT DISTINCT b.id,p.code,b.actual_batch,b.date_batch,b.location_images
          FROM orders o JOIN order_items i ON i.order_id=o.id
          JOIN products p ON p.id=i.product_id JOIN batches b ON b.id=i.batch_id
          WHERE ${conditions.join(' AND ')} AND b.location_images != '[]'
          ORDER BY b.id''', variables: variables).get();
        for (final photo in photoRows) {
          final key = (
            photo.read<String>('code'),
            photo.read<String>('actual_batch'),
            photo.read<String>('date_batch')
          );
          photosByKey.putIfAbsent(key, () => {}).addAll(
              decodeLocationPhotos(photo.read<String>('location_images')));
        }
      }
      final mobile = await OrderDao(database).orderRestockAggregates(
          status: picked ? status : (status ?? OrderStatus.pending),
          dateRange: range,
          unfinishedOnly: picked && unfinishedOnly,
          urgentOnly: urgentOnly,
          pickedOnly: picked,
          merchantNames: merchantNames);
      final byKey = {
        for (final r in mobile) (r.productCode, r.actualBatch, r.dateBatch): r
      };
      return rows.where((r) => r.read<String>('code').isNotEmpty).map((r) {
        final m = byKey[(
          r.read<String>('code'),
          r.read<String>('actual_batch'),
          r.read<String>('date_batch')
        )];
        final sources = (jsonDecode(r.read<String>('sources')) as List)
            .cast<List<dynamic>>()
            .map((v) => DesktopPickingSource(
                v[0] as int,
                v[1] as String,
                v[2] as String,
                DateTime.fromMillisecondsSinceEpoch((v[3] as int) * 1000),
                OrderStatus.values[v[4] as int],
                v[5] as String?,
                v[6] as int,
                boxesPerBoard: v[7] as int?,
                boxesPerLayer: v[8] as int?))
            .toList()
          ..sort((a, b) {
            final boxes = b.boxes.compareTo(a.boxes);
            if (boxes != 0) return boxes;
            final date = b.date.compareTo(a.date);
            return date != 0 ? date : b.orderId.compareTo(a.orderId);
          });
        return DesktopPickingRow(
            productCode: r.read<String>('code'),
            productName: r.read<String>('name'),
            batchId: m?.batchId ?? r.read<int>('batch_id'),
            actualBatch: r.read<String>('actual_batch'),
            dateBatch: r.read<String>('date_batch'),
            boxes: r.read<int>('boxes'),
            pieces: r.read<int>('pieces'),
            orderIds: sources.map((s) => s.orderId).toList(),
            sources: sources,
            location: m?.location,
            locationPhotos: photosByKey[(
                  r.read<String>('code'),
                  r.read<String>('actual_batch'),
                  r.read<String>('date_batch')
                )]
                    ?.toList() ??
                const [],
            boxesPerBoard: m?.boxesPerBoard ?? 1,
            boxesPerLayer: m?.boxesPerLayer,
            batchCodeVariants: m?.batchCodeVariants ?? const [],
            availableAfterReserveBoxes: m?.availableAfterReserveBoxes ?? 0,
            actualInventoryBoxes: m?.actualInventoryBoxes ?? 0,
            merchantNames: sources.map((s) => s.merchant).toSet().toList());
      }).toList();
    });
  }

  Stream<List<DesktopOrderRow>> watchOrders(
      {String search = '',
      DesktopOrderSort sort = DesktopOrderSort.unfinishedNewest,
      DesktopOrderRule rule = DesktopOrderRule.all,
      bool createdDate = false,
      OrderStatus? status,
      int offset = 0,
      int limit = 50,
      DateTimeRange? range,
      bool urgentOnly = false,
      bool exceptionOnly = false,
      bool pickedOnly = false,
      int? batchId,
      int? orderId}) {
    final (conditions, variables) = _scope(
        search: search,
        rule: rule,
        createdDate: createdDate,
        status: status,
        range: range,
        urgentOnly: urgentOnly,
        exceptionOnly: exceptionOnly,
        pickedOnly: pickedOnly,
        batchId: batchId,
        orderId: orderId);
    variables.addAll([Variable.withInt(limit), Variable.withInt(offset)]);
    return database
        .customSelect(
            '''
      SELECT o.id, o.waybill_no, o.merchant_name, o.order_date, o.created_at, o.status,
        o.is_urgent, o.scanner_gun, COUNT(i.id) AS lines, COALESCE(SUM(i.boxes), 0) AS boxes,
        (SELECT json_group_array(json_array(batch_id, actual_batch, ts_required, picked, lines, product_code, batch_boxes, board_size, date_batch))
         FROM (
           SELECT item.batch_id, batch.actual_batch, batch.ts_required, batch.date_batch, product.code AS product_code,
             COUNT(CASE WHEN item.is_picked = 1 THEN 1 END) AS picked,
             COUNT(*) AS lines, SUM(item.boxes) AS batch_boxes,
             CASE WHEN MIN(item.boxes_per_board) = MAX(item.boxes_per_board)
               AND MIN(item.boxes_per_board) > 0 THEN MIN(item.boxes_per_board) END AS board_size
           FROM order_items item JOIN batches batch ON batch.id = item.batch_id
           JOIN products product ON product.id = item.product_id
           WHERE item.order_id = o.id
           GROUP BY item.batch_id
           ORDER BY MIN(item.id)
         )) AS batch_progress
      FROM orders o LEFT JOIN order_items i ON i.order_id = o.id
      ${conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}'}
      GROUP BY o.id
      ORDER BY CASE WHEN o.is_urgent = 1 AND o.status != 2 THEN 0 ELSE 1 END ASC, ${sort.sql}
      LIMIT ? OFFSET ?
    ''',
            variables: variables,
            readsFrom: {
              database.orders,
              database.orderItems,
              database.products,
              database.batches
            })
        .watch()
        .map((rows) => rows
            .map((row) => DesktopOrderRow(
                  id: row.read<int>('id'),
                  waybill: row.read<String>('waybill_no'),
                  merchant: row.read<String>('merchant_name'),
                  date: row.read<DateTime>('order_date'),
                  createdAt: row.read<DateTime>('created_at'),
                  status: OrderStatus.values[row.read<int>('status')],
                  urgent: row.read<bool>('is_urgent') &&
                      row.read<int>('status') != OrderStatus.done.index,
                  boxes: row.read<int>('boxes'),
                  lines: row.read<int>('lines'),
                  scannerGun: row.readNullable<String>('scanner_gun'),
                  batches:
                      (jsonDecode(row.read<String>('batch_progress')) as List)
                          .cast<List<dynamic>>()
                          .map((v) => DesktopOrderBatchProgress(
                              v[0] as int,
                              v[1] as String,
                              v[2] == 1,
                              v[3] as int,
                              v[4] as int,
                              productCode: v[5] as String,
                              boxes: v[6] as int,
                              boxesPerBoard: v[7] as int?,
                              dateBatch: v[8] as String))
                          .toList(growable: false),
                ))
            .toList(growable: false));
  }
}
