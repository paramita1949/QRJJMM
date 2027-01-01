part of 'jiemei_tools.dart';

DateTime _nextDay(DateTime date) =>
    DateTime(date.year, date.month, date.day + 1);

extension _Ledger on JiemeiTools {
  /// Rebuild physical stock only. Neither reservations nor freezes are versioned.
  Future<Json> _history(Json args, int offset, int limit) async {
    final date = _date(args['asOf']);
    final now = DateTime.now();
    if (date.isAfter(now)) throw const FormatException('请选择今天或此前的日期');
    final end = _nextDay(date);
    final byCreation = args['basis'] == 'created';
    final search = (args['search'] as String? ?? '').trim().toLowerCase();
    final records = await db.customSelect('''
      SELECT b.id, b.actual_batch, b.date_batch, b.initial_boxes, b.created_at,
        b.received_at,p.code,p.name,p.pieces_per_box,
        COALESCE(m.inbound,0) AS inbound,COALESCE(m.outbound,0) AS outbound,
        m.first_movement
      FROM batches b JOIN products p ON p.id=b.product_id
      LEFT JOIN (
        SELECT batch_id, MIN(movement_date) AS first_movement,
          SUM(CASE WHEN type IN (${StockMovementType.initial.index}, ${StockMovementType.inAdjust.index}) THEN boxes ELSE 0 END) AS inbound,
          SUM(CASE WHEN type IN (${StockMovementType.orderOut.index}, ${StockMovementType.transferOut.index}, ${StockMovementType.lossOut.index}) THEN boxes ELSE 0 END) AS outbound
        FROM stock_movements WHERE movement_date < ? GROUP BY batch_id
      ) m ON m.batch_id=b.id
      ORDER BY b.id
    ''', variables: [Variable.withDateTime(end)]).get();
    var boxes = 0,
        pieces = 0,
        count = 0,
        fallback = 0,
        unknown = 0,
        conflicts = 0,
        negative = 0;
    final rows = <Json>[];
    for (final r in records) {
      if (search.isNotEmpty &&
          !['code', 'actual_batch', 'date_batch']
              .any((k) => r.read<String>(k).toLowerCase().contains(search))) {
        continue;
      }
      final received = r.readNullable<DateTime>('received_at');
      final created = r.read<DateTime>('created_at');
      final first = r.readNullable<DateTime>('first_movement');
      final entry = byCreation ? created : (received ?? created);
      final inconsistent = first != null &&
          first.isBefore(DateTime(entry.year, entry.month, entry.day));
      if (inconsistent) conflicts++;
      if (!entry.isBefore(end)) {
        if (!byCreation && (received == null || inconsistent)) unknown++;
        continue;
      }
      if (!byCreation && received == null) fallback++;
      final initial = r.read<int>('initial_boxes'),
          inbound = r.read<int>('inbound'),
          outbound = r.read<int>('outbound');
      final balance = initial + inbound - outbound;
      if (balance < 0) negative++;
      boxes += balance;
      pieces += balance * r.read<int>('pieces_per_box');
      final index = count++;
      if (index < offset || rows.length >= limit) continue;
      rows.add({
        'batchId': r.read<int>('id'),
        'productCode': r.read<String>('code'),
        'productName': r.read<String>('name'),
        'actualBatch': r.read<String>('actual_batch'),
        'dateBatch': r.read<String>('date_batch'),
        'receivedAt': received == null ? null : dayText(received),
        'createdAt': dayText(created),
        'entryBasis': byCreation || received == null ? 'created' : 'received',
        'initialBoxes': initial,
        'inboundBoxes': inbound,
        'outboundBoxes': outbound,
        'currentBoxes': balance,
        'piecesPerBox': r.read<int>('pieces_per_box'),
        if (inconsistent) 'movementBeforeEntry': true
      });
    }
    return {
      'asOf': dayText(date),
      'basis': byCreation ? 'created' : 'received',
      'total': count,
      'offset': offset,
      'hasMore': offset + rows.length < count,
      'knownBoxes': boxes,
      'totalBoxes': unknown == 0 ? boxes : null,
      'knownPiecesAtCurrentPacking': pieces,
      'fallbackBatches': fallback,
      'unresolvedBatches': unknown,
      'movementDateConflicts': conflicts,
      'negativeBatches': negative,
      'note': '本地日末实存重建：期初箱数＋截至当天入库调整－全部出库。以现存批次、流水和当前包装重算，不是归档快照。'
          'received 优先业务入库日，缺失用建档日估算；建档晚且入库日未知或日期冲突导致排除时，knownBoxes 仅为已纳入小计。created 按桌面建档口径。历史冻结、占用、可用量未留快照。',
      'rows': rows
    };
  }

  Future<Json> _movements(
      Json args, DateTimeRange? range, int offset, int limit) async {
    final conditions = <String>[];
    final vars = <Variable<Object>>[];
    for (final pair
        in {'orderId': 'm.order_id', 'batchId': 'm.batch_id'}.entries) {
      if (args[pair.key] != null) {
        conditions.add('${pair.value} = ?');
        vars.add(Variable.withInt(args[pair.key]));
      }
    }
    if (args['type'] != null) {
      conditions.add('m.type = ?');
      vars.add(Variable.withInt(
          StockMovementType.values.byName(args['type']).index));
    }
    if (range != null) {
      conditions.add('m.movement_date >= ? AND m.movement_date < ?');
      vars.addAll([
        Variable.withDateTime(range.start),
        Variable.withDateTime(_nextDay(range.end))
      ]);
    }
    final where = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}';
    final records = await db.customSelect('''
      SELECT m.id,m.batch_id,m.order_id,m.type,m.boxes,m.movement_date,
        o.waybill_no,o.merchant_name,o.order_date,p.code,b.actual_batch,b.date_batch
      FROM stock_movements m LEFT JOIN orders o ON o.id=m.order_id
      LEFT JOIN batches b ON b.id=m.batch_id LEFT JOIN products p ON p.id=b.product_id
      $where ORDER BY m.movement_date,m.id LIMIT ? OFFSET ?
    ''', variables: [
      ...vars,
      Variable.withInt(limit + 1),
      Variable.withInt(offset)
    ]).get();
    return {
      'offset': offset,
      'hasMore': records.length > limit,
      'rows': [
        for (final r in records.take(limit))
          {
            'movementId': r.data['id'],
            'movementDate': dayText(r.read<DateTime>('movement_date')),
            'movementTime': r.read<DateTime>('movement_date').toIso8601String(),
            'type': StockMovementType.values[r.read<int>('type')].name,
            'boxes': r.data['boxes'],
            'orderId': r.data['order_id'],
            'waybillNo': r.data['waybill_no'],
            'merchantName': r.data['merchant_name'],
            'orderDate': r.data['order_date'] == null
                ? null
                : dayText(r.read<DateTime>('order_date')),
            'batchId': r.data['batch_id'],
            'productCode': r.data['code'],
            'actualBatch': r.data['actual_batch'],
            'dateBatch': r.data['date_batch']
          }
      ]
    };
  }
}
