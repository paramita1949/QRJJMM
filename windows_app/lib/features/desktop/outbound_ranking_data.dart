import 'package:drift/drift.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'package:qrscan_windows/data/app_database.dart';

typedef OutboundPair = ({
  String merchant,
  String code,
  String name,
  int boxes,
  int pieces
});
typedef OutboundSource = ({
  DateTime date,
  String waybill,
  String batch,
  int boxes,
  int pieces
});

// Use the monthly report's order-time specification. Joining raw order items
// would count a movement twice for legacy orders with repeated batch lines.
Future<List<QueryRow>> _read(AppDatabase db, DateTimeRange range,
    {String? merchant, String? code}) {
  final detail = merchant != null && code != null;
  final end = range.end;
  return db.customSelect('''
    WITH specs AS (
      SELECT order_id, batch_id, MIN(pieces_per_box) AS pieces
      FROM order_items GROUP BY order_id, batch_id
    )
    SELECT COALESCE(trim(o.merchant_name), '') AS merchant,
      p.code, p.name,
      ${detail ? 'm.movement_date, o.waybill_no, b.actual_batch,' : ''}
      SUM(m.boxes) AS boxes,
      SUM(m.boxes * COALESCE(s.pieces, p.pieces_per_box)) AS pieces
    FROM stock_movements m
    JOIN batches b ON b.id = m.batch_id
    JOIN products p ON p.id = b.product_id
    LEFT JOIN orders o ON o.id = m.order_id
    LEFT JOIN specs s ON s.order_id = m.order_id AND s.batch_id = m.batch_id
    WHERE m.type = ? AND m.movement_date >= ? AND m.movement_date < ?
    ${detail ? "AND COALESCE(trim(o.merchant_name), '') = ? AND p.code = ? GROUP BY m.order_id, m.batch_id, m.movement_date ORDER BY m.movement_date DESC, m.id DESC" : 'GROUP BY merchant, p.code'}
  ''', variables: [
    Variable.withInt(StockMovementType.orderOut.index),
    Variable.withDateTime(
        DateTime(range.start.year, range.start.month, range.start.day)),
    Variable.withDateTime(DateTime(end.year, end.month, end.day + 1)),
    if (detail) ...[Variable.withString(merchant), Variable.withString(code)],
  ]).get();
}

Future<List<OutboundPair>> loadOutboundPairs(
        AppDatabase db, DateTimeRange range) async =>
    [
      for (final row in await _read(db, range))
        (
          merchant: row.read<String>('merchant'),
          code: row.read<String>('code'),
          name: row.read<String>('name'),
          boxes: row.read<int>('boxes'),
          pieces: row.read<int>('pieces')
        )
    ];

Future<List<OutboundSource>> loadOutboundSources(AppDatabase db,
        DateTimeRange range, String merchant, String code) async =>
    [
      for (final row in await _read(db, range, merchant: merchant, code: code))
        (
          date: row.read<DateTime>('movement_date'),
          waybill: row.readNullable<String>('waybill_no') ?? '订单来源已缺失',
          batch: row.read<String>('actual_batch'),
          boxes: row.read<int>('boxes'),
          pieces: row.read<int>('pieces')
        )
    ];

typedef OutboundRank = ({String id, String name, int quantity});

List<OutboundRank> rankOutbound(List<OutboundPair> pairs,
    {required bool merchants, required bool pieces, String? parent}) {
  final totals = <String, OutboundRank>{};
  for (final p in pairs) {
    if (parent != null && (merchants ? p.code : p.merchant) != parent) continue;
    final id = merchants ? p.merchant : p.code;
    totals[id] = (
      id: id,
      name: merchants ? '' : p.name,
      quantity: (totals[id]?.quantity ?? 0) + (pieces ? p.pieces : p.boxes)
    );
  }
  return totals.values.toList()
    ..sort((a, b) {
      final order = b.quantity.compareTo(a.quantity);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
}
