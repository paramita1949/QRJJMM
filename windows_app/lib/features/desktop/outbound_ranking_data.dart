import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'package:qrscan_windows/data/app_database.dart';
import 'outbound_filters.dart';

typedef OutboundRank = ({String id, String name, num quantity});
typedef OutboundSource = ({
  DateTime date,
  String waybill,
  String batch,
  int boxes,
  int pieces
});

const _merchant = "COALESCE(trim(o.merchant_name), '')";
const _product = 'p.code';
const _day = "date(m.movement_date,'unixepoch','localtime')";
const _join = '''
    FROM stock_movements m
    JOIN batches b ON b.id = m.batch_id
    JOIN products p ON p.id = b.product_id
    LEFT JOIN orders o ON o.id = m.order_id
''';

// Count distinct orders/days at the displayed level, never by adding subtotals.
// Collapse duplicate item lines before joining the order-time unit snapshot.
Future<List<QueryRow>> _read(
    AppDatabase db, DateTimeRange? range, RankFilter filter,
    {required bool merchants, String? merchant, String? code, int? offset}) {
  final detail = offset != null;
  final key = merchants ? _merchant : _product;
  final other = merchants ? _product : _merchant;
  final metric = filter.metric;
  const pieces = 'SUM(m.boxes * COALESCE(s.pieces, p.pieces_per_box))';
  final specs = detail || metric == RankMetric.pieces;
  final amount = switch (metric) {
    RankMetric.boxes => 'SUM(m.boxes)',
    RankMetric.pieces => pieces,
    RankMetric.orders => 'COUNT(DISTINCT m.order_id)',
    RankMetric.days => 'COUNT(DISTINCT $_day)',
    RankMetric.coverage => "COUNT(DISTINCT NULLIF($other, ''))",
    RankMetric.average =>
      'ROUND(SUM(CASE WHEN m.order_id IS NOT NULL THEN m.boxes ELSE 0 END) * 1.0 / COUNT(DISTINCT m.order_id), 2)'
  };
  final conditions = ['m.type = ?'];
  final variables = <Variable>[
    Variable.withInt(StockMovementType.orderOut.index)
  ];
  if (range != null) {
    final start = range.start, end = range.end;
    conditions.add('m.movement_date >= ? AND m.movement_date < ?');
    variables.addAll([
      Variable.withDateTime(DateTime(start.year, start.month, start.day)),
      Variable.withDateTime(DateTime(end.year, end.month, end.day + 1))
    ]);
  }
  void include(String field, Set<String> values) {
    if (values.isEmpty) return;
    conditions.add('$field IN (SELECT value FROM json_each(?))');
    variables.add(Variable.withString(jsonEncode(values.toList())));
  }

  include(_merchant, filter.merchants);
  include(_product, filter.codes);
  include('b.actual_batch', filter.batches);
  if (merchant != null) {
    conditions.add('$_merchant = ?');
    variables.add(Variable.withString(merchant));
  }
  if (code != null) {
    conditions.add('p.code = ?');
    variables.add(Variable.withString(code));
  }
  if (!detail) {
    variables.add(Variable.withInt(filter.minimum));
  } else {
    variables.add(Variable.withInt(offset));
  }
  return db.customSelect('''
    ${specs ? 'WITH specs AS (SELECT order_id, batch_id, MIN(pieces_per_box) AS pieces FROM order_items GROUP BY order_id, batch_id)' : ''}
    SELECT ${detail ? 'm.movement_date, o.waybill_no, b.actual_batch, SUM(m.boxes) AS boxes, $pieces AS pieces' : "$key AS target, ${merchants ? "''" : 'p.name'} AS name, $amount AS quantity"}
    $_join
    ${specs ? 'LEFT JOIN specs s ON s.order_id = m.order_id AND s.batch_id = m.batch_id' : ''}
    WHERE ${conditions.join(' AND ')}
    ${detail ? 'GROUP BY m.order_id, m.batch_id, m.movement_date ORDER BY m.movement_date DESC, MAX(m.id) DESC LIMIT ${sourcePageSize + 1} OFFSET ?' : 'GROUP BY $key HAVING quantity >= ? ORDER BY quantity DESC, target'}
  ''', variables: variables).get();
}

Future<List<OutboundRank>> loadOutboundRanks(
        AppDatabase db, DateTimeRange? range,
        {required bool merchants,
        RankFilter filter = const RankFilter(),
        String? parent}) async =>
    [
      for (final row in await _read(db, range, filter,
          merchants: merchants,
          merchant: merchants ? null : parent,
          code: merchants ? parent : null))
        (
          id: row.read<String>('target'),
          name: row.read<String>('name'),
          quantity: row.data['quantity'] as num
        )
    ];

const sourcePageSize = 30;
Future<List<OutboundSource>> loadOutboundSources(
        AppDatabase db, DateTimeRange? range, String merchant, String code,
        {RankFilter filter = const RankFilter(), int offset = 0}) async =>
    [
      for (final row in await _read(db, range, filter,
          merchants: true, merchant: merchant, code: code, offset: offset))
        (
          date: row.read<DateTime>('movement_date'),
          waybill: row.readNullable<String>('waybill_no') ?? '订单来源已缺失',
          batch: row.read<String>('actual_batch'),
          boxes: row.read<int>('boxes'),
          pieces: row.read<int>('pieces')
        )
    ];

enum RankField {
  merchant('商家'),
  code('产品码'),
  batch('批号');

  const RankField(this.title);
  final String title;
}

Future<Map<String, String>> rankOptions(AppDatabase db, RankField field) async {
  final key = switch (field) {
    RankField.merchant => _merchant,
    RankField.code => _product,
    RankField.batch => 'b.actual_batch'
  };
  final rows = await db.customSelect('''
    SELECT DISTINCT $key AS value, ${field == RankField.code ? 'p.name' : "''"} AS label
    $_join WHERE m.type=? ORDER BY value
  ''', variables: [Variable.withInt(StockMovementType.orderOut.index)]).get();
  return {
    for (final row in rows) row.read<String>('value'): row.read<String>('label')
  };
}

Future<List<int>> rankYears(AppDatabase db) async {
  final rows = await db.customSelect("""
    SELECT DISTINCT CAST(strftime('%Y',movement_date,'unixepoch','localtime') AS INTEGER) AS year
    FROM stock_movements WHERE type=? ORDER BY year DESC
  """, variables: [Variable.withInt(StockMovementType.orderOut.index)]).get();
  return [for (final r in rows) r.read<int>('year')];
}
