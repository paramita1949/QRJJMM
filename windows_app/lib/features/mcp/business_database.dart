part of 'jiemei_tools.dart';

// Only metadata from the active main database can become an identifier.
// All values, including dates and page boundaries, are bound parameters.
const _tableLabels = {
  'products': '商品及包装',
  'batches': '批次、入库日期及期初数量',
  'orders': '订单',
  'order_items': '订单明细及包装快照',
  'stock_movements': '出入库流水',
  'stocktake_sessions': '盘点单',
  'stocktake_items': '盘点明细',
  'stocktake_item_floor_stats': '盘点层数统计',
  'delivery_plan_records': '交货计划',
  'delivery_plan_items': '交货计划明细',
  'scanner_guns': '扫描设备',
  'qr_range_histories': '箱码范围历史',
  'qr_preview_histories': '箱码预览历史',
  'broken_box_codes': '破损箱码',
  'attendance_records': '考勤记录',
  'attendance_rules': '考勤规则',
  'patch_requests': '补卡申请',
  'geofence_daily_states': '每日围栏状态'
};
const _operators = {
  'eq': '=',
  'ne': '<>',
  'gt': '>',
  'gte': '>=',
  'lt': '<',
  'lte': '<=',
  'fromDay': '>=',
  'throughDay': '<'
};
const _filter = {
  'type': 'object',
  'additionalProperties': false,
  'required': ['column', 'op'],
  'properties': {
    'column': _text,
    'op': {
      'type': 'string',
      'maxLength': 16,
      'enum': [
        'eq',
        'ne',
        'gt',
        'gte',
        'lt',
        'lte',
        'contains',
        'isNull',
        'notNull',
        'fromDay',
        'throughDay'
      ]
    },
    'value': {
      'type': 'string',
      'maxLength': 512,
      'description':
          '按原字段传值；数字也用文本。fromDay、throughDay 仅用于 Unix 秒日期字段，传 YYYY-MM-DD。'
    }
  }
};
const _readFields = {
  ..._page,
  'table': _text,
  'columns': {'type': 'array', 'minItems': 1, 'maxItems': 40, 'items': _text},
  'filters': {'type': 'array', 'minItems': 1, 'maxItems': 12, 'items': _filter},
  'orderBy': _text,
  'direction': {
    'type': 'string',
    'maxLength': 4,
    'enum': ['asc', 'desc']
  },
  'cellOffset': {'type': 'integer', 'minimum': 0, 'maximum': 2147483647}
};
String _quoted(String name) => '"${name.replaceAll('"', '""')}"';

class _BusinessDatabase {
  const _BusinessDatabase(this.db);
  final AppDatabase db;

  Future<List<String>> _tables() async {
    final rows = await db.customSelect("""
    SELECT name FROM pragma_table_list
    WHERE schema='main' AND type='table' AND name NOT GLOB 'sqlite_*'
    ORDER BY name
   """).get();
    return [for (final r in rows) r.read<String>('name')];
  }

  Future<List<Json>> _columns(String table) async {
    final rows = await db.customSelect(
        'SELECT name,type,pk,"notnull" AS required FROM pragma_table_info(?, ?)',
        variables: [
          Variable.withString(table),
          Variable.withString('main')
        ]).get();
    return [for (final r in rows) r.data];
  }

  Future<Json> schema(String? table) async {
    final tables = await _tables();
    if (table != null && !tables.contains(table)) {
      throw const FormatException('资料表不存在');
    }
    final result = <Json>[];
    for (final name in table == null ? tables : [table]) {
      final keys = await db.customSelect(
          'SELECT "from" AS field,"table" AS target,"to" AS targetField FROM pragma_foreign_key_list(?, ?)',
          variables: [
            Variable.withString(name),
            Variable.withString('main')
          ]).get();
      result.add({
        'table': name,
        'label': _tableLabels[name] ?? name,
        'columns': await _columns(name),
        'foreignKeys': [for (final k in keys) k.data]
      });
    }
    return {
      'tables': result,
      'enums': {
        'orders.status': {
          for (final v in OrderStatus.values) '${v.index}': v.name
        },
        'stock_movements.type': {
          for (final v in StockMovementType.values) '${v.index}': v.name
        }
      },
      'dates':
          '日期时间整数为 Unix 秒；文本日期保持原样。orders.order_date 是订单日期，stock_movements.movement_date 是实际流水日期。batches.date_batch 是日期批号，received_at 是业务入库日期。',
      'joins':
          '以 orders.id = stock_movements.order_id 核实订单出库，按 batch_id 关联 batches.id；仅批号和箱数相同不是证据。'
    };
  }

  Future<Json> query(Json args, int offset, int limit) async {
    final String table = args['table'];
    if (!(await _tables()).contains(table)) {
      throw const FormatException('请选择 database.schema 列出的表');
    }
    final columns = await _columns(table);
    final names = [for (final c in columns) c['name'] as String];
    String field(String name) {
      if (!names.contains(name)) {
        throw const FormatException('字段不存在，请核对 database.schema');
      }
      return _quoted(name);
    }

    final selected = (args['columns'] as List?)?.cast<String>() ?? names;
    if (selected.toSet().length != selected.length) {
      throw const FormatException('请勿重复选择字段');
    }
    final filters = <String>[];
    final vars = <Variable<Object>>[];
    for (final Json f in args['filters'] ?? const []) {
      final column = field(f['column']);
      final String op = f['op'];
      final String? value = f['value'];
      if (op == 'isNull' || op == 'notNull') {
        if (value != null) throw const FormatException('空值筛选无需 value');
        filters.add('$column IS ${op == 'notNull' ? 'NOT ' : ''}NULL');
        continue;
      }
      if (value == null) throw const FormatException('筛选缺少 value');
      if (op == 'contains') {
        filters.add('instr($column,?)>0');
        vars.add(Variable.withString(value));
        continue;
      }
      filters.add('$column ${_operators[op]!} ?');
      if (op == 'fromDay' || op == 'throughDay') {
        final day = _date(value);
        vars.add(Variable.withDateTime(op == 'fromDay' ? day : _nextDay(day)));
      } else {
        vars.add(Variable.withString(value));
      }
    }
    final pk = [
      for (final c in columns)
        if (c['pk'] != 0) field(c['name'])
    ];
    final order = {
      if (args['orderBy'] != null) field(args['orderBy']),
      if (pk.isEmpty) 'rowid' else ...pk
    }
        .map((key) => '$key ${args['direction'] == 'desc' ? 'DESC' : 'ASC'}')
        .join(',');
    final where = filters.isEmpty ? '' : 'WHERE ${filters.join(' AND ')}';
    final int start = args['cellOffset'] ?? 0;
    // Avoid bringing whole photo archives into memory for ordinary row queries.
    final size = selected.length == 1 ? 16384 : 1024;
    final projection = selected.map((key) {
      final col = field(key);
      return "CASE WHEN typeof($col) IN ('text','blob') THEN substr($col,${start + 1},${size + 1}) ELSE $col END AS $col";
    }).join(',');
    final pageSize = min(limit, max(1, 262144 ~/ (size * selected.length)));
    final records = await db.customSelect(
        'SELECT $projection FROM main.${_quoted(table)} $where ORDER BY $order LIMIT ? OFFSET ?',
        variables: [
          ...vars,
          Variable.withInt(pageSize + 1),
          Variable.withInt(offset)
        ]).get();
    final rows = <Json>[], chunks = <Json>[];
    for (final r in records.take(pageSize)) {
      final row = <String, dynamic>{};
      for (final key in selected) {
        final value = r.data[key];
        final binary = value is List<int>;
        final chars = value is String ? value.runes : null;
        final more =
            binary ? value.length > size : chars != null && chars.length > size;
        if (binary || more) {
          chunks.add({
            'row': rows.length,
            'column': key,
            'encoding': binary ? 'base64' : 'text',
            if (more) 'nextCellOffset': start + size
          });
        }
        row[key] = binary
            ? base64Encode(value.take(size).toList())
            : more
                ? String.fromCharCodes(chars!.take(size))
                : value;
      }
      rows.add(row);
    }
    return {
      'table': table,
      'offset': offset,
      'hasMore': records.length > rows.length,
      'nextOffset': offset + rows.length,
      'rows': rows,
      if (chunks.isNotEmpty) 'chunks': chunks
    };
  }
}
