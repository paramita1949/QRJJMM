// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

const layerTables = ['products', 'batches', 'stocktake_items'];
const businessTables = [
  'products',
  'batches',
  'orders',
  'order_items',
  'stock_movements',
  'stocktake_sessions',
  'stocktake_items',
];

String businessContent(sqlite.Database db) => jsonEncode({
      for (final table in businessTables)
        table: [
          for (final row in db.select('SELECT * FROM $table ORDER BY id'))
            Map<String, Object?>.from(row)..remove('boxes_per_layer'),
        ],
    });

Future<void> checkReopen(File file, String expected,
    {bool seeded = true}) async {
  final db = AppDatabase.forTesting(NativeDatabase(file));
  try {
    final data = DesktopData(db);
    final unpicked = await data.watchPickingSummary(picked: false).first;
    final picked = await data.watchPickingSummary(picked: true).first;
    if (seeded) {
      expect(unpicked.single.boxes, 7);
      expect(picked.single.boxes, 3);
    }
    for (final table in layerTables) {
      final columns = await db.customSelect('PRAGMA table_info($table)').get();
      expect(
          columns.map((row) => row.data['name']), contains('boxes_per_layer'));
    }
    expect(
        (await db.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        29);
    print(
        'REOPEN summaries=OK unpicked=${unpicked.length} picked=${picked.length} schema=29');
  } finally {
    await db.close();
  }
  final raw = sqlite.sqlite3.open(file.path);
  try {
    expect(businessContent(raw), expected);
    expect(raw.select('PRAGMA integrity_check').single.values.single, 'ok');
    print('PRESERVED businessRows=true integrity=ok');
  } finally {
    raw.close();
  }
}

void main() {
  for (final scenario in [
    (29, layerTables),
    (29, ['products']),
    (29, ['batches']),
    (29, ['stocktake_items']),
    (29, <String>[]),
    (28, layerTables),
  ]) {
    test('schema ${scenario.$1} repairs ${scenario.$2} without losing rows',
        () async {
      final folder = await Directory.systemTemp.createTemp('layer-repair-');
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/jiemei.sqlite');
      final db = AppDatabase.forTesting(NativeDatabase(file));
      try {
        final p = await db.into(db.products).insert(ProductsCompanion.insert(
            code: 'LAYER',
            name: '保留原始商品',
            piecesPerBox: 10,
            boxesPerBoard: 40,
            boxesPerLayer: const Value(8)));
        final b = await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: p,
            actualBatch: 'BATCH',
            dateBatch: '2026.6.4',
            initialBoxes: 100,
            boxesPerBoard: 40,
            boxesPerLayer: const Value(5)));
        for (final picked in [false, true]) {
          final o = await db.into(db.orders).insert(OrdersCompanion.insert(
              waybillNo: picked ? 'PICKED' : 'PENDING',
              merchantName: '原始商家',
              orderDate: DateTime(2026, 6, 4)));
          await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
              orderId: o,
              productId: p,
              batchId: b,
              boxes: picked ? 3 : 7,
              piecesPerBox: 10,
              boxesPerBoard: 40,
              isPicked: Value(picked)));
        }
      } finally {
        await db.close();
      }
      final raw = sqlite.sqlite3.open(file.path);
      late String expected;
      try {
        for (final table in scenario.$2) {
          raw.execute('ALTER TABLE $table DROP COLUMN boxes_per_layer');
        }
        raw.execute('PRAGMA user_version=${scenario.$1}');
        expected = businessContent(raw);
      } finally {
        raw.close();
      }
      await checkReopen(file, expected);
      await checkReopen(file, expected);
      final repaired = sqlite.sqlite3.open(file.path);
      try {
        for (final entry in {'products': 8, 'batches': 5}.entries) {
          expect(
              repaired
                  .select('SELECT boxes_per_layer FROM ${entry.key}')
                  .single['boxes_per_layer'],
              scenario.$2.contains(entry.key) ? null : entry.value);
        }
      } finally {
        repaired.close();
      }
    });
  }

  final sourcePath = Platform.environment['QRSCAN_LAYER_SOURCE'];
  if (sourcePath != null) {
    test('actual 465-order failure snapshot repairs on open and preserves data',
        () async {
      final source = File(sourcePath);
      final hash = sha256.convert(await source.readAsBytes()).toString();
      final folder = await Directory.systemTemp.createTemp('layer-actual-');
      addTearDown(() => folder.delete(recursive: true));
      final file = await source.copy('${folder.path}/jiemei.sqlite');
      final raw = sqlite.sqlite3.open(file.path);
      late String expected;
      try {
        expected = businessContent(raw);
        print(
            'ACTUAL orders=${raw.select('SELECT count(*) AS n FROM orders').single['n']}');
      } finally {
        raw.close();
      }
      await checkReopen(file, expected, seeded: false);
      await checkReopen(file, expected, seeded: false);
      expect(sha256.convert(await source.readAsBytes()).toString(), hash);
      print('ACTUAL sourceUnchanged=true reopenedTwice=true');
    });
  }
}
