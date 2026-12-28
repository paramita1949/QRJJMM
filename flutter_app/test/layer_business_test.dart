import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/data/daos/stock_dao.dart';
import 'package:qrscan_flutter/data/daos/stocktake_dao.dart';
import 'package:qrscan_flutter/features/orders/order_completion_service.dart';
import 'package:qrscan_flutter/shared/utils/board_calculator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('legacy empty batch with no movements can save layer spec', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = ProductDao(db);
    final p = await dao.createProduct(
        code: 'EMPTY', name: '旧空库存', boxesPerBoard: 40, piecesPerBox: 30);
    final b = await dao.createBatch(
        productId: p,
        actualBatch: 'EMPTY',
        dateBatch: '2029.9.7',
        initialBoxes: 1);
    await (db.update(db.batches)..where((t) => t.id.equals(b)))
        .write(const BatchesCompanion(initialBoxes: Value(0)));
    await dao.updateBaseInfoEntry(
        batchId: b,
        code: 'EMPTY',
        name: '旧空库存',
        actualBatch: 'EMPTY',
        dateBatch: '2029.9.7',
        currentBoxes: 0,
        boxesPerBoard: 40,
        piecesPerBox: 30,
        boxesPerLayer: const Value(8),
        tsRequired: false);
    final entry = await dao.getBaseInfoEntry(b);
    expect(entry!.currentBoxes, 0);
    expect(entry.batch.initialBoxes, 0);
    expect(entry.batch.boxesPerLayer, 8);
    expect(await db.select(db.stockMovements).get(), isEmpty);
  });
  test('editing zero-stock packaging preserves stock and rejects negatives',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = ProductDao(db);
    final p = await dao.createProduct(
        code: 'ZERO', name: '空库存规格', boxesPerBoard: 40, piecesPerBox: 30);
    final b = await dao.createBatch(
        productId: p,
        actualBatch: 'ZERO',
        dateBatch: '2029.9.7',
        initialBoxes: 100);
    await StockDao(db).addMovement(
        batchId: b,
        movementDate: DateTime(2026, 12, 26),
        type: StockMovementType.orderOut,
        boxes: 100);
    final movements = await db.select(db.stockMovements).get();
    Future<void> update(int current) => dao.updateBaseInfoEntry(
        batchId: b,
        code: 'ZERO',
        name: '空库存规格',
        actualBatch: 'ZERO',
        dateBatch: '2029.9.7',
        currentBoxes: current,
        boxesPerBoard: 40,
        piecesPerBox: 30,
        boxesPerLayer: const Value(8),
        tsRequired: false);
    await update(0);
    final entry = await dao.getBaseInfoEntry(b);
    expect(entry!.currentBoxes, 0);
    expect(entry.batch.initialBoxes, 100);
    expect(entry.batch.boxesPerLayer, 8);
    expect(await db.select(db.stockMovements).get(), movements);
    await expectLater(
        update(-1), throwsA(isA<InvalidProductQuantityException>()));
    await expectLater(
        dao.createBatch(
            productId: p,
            actualBatch: 'NEW',
            dateBatch: '2029.9.8',
            initialBoxes: 0),
        throwsA(isA<InvalidProductQuantityException>()));
  });
  for (final quantity in [56, 57]) {
    test(
        'persist layers, physical counting versus preparation and shipment $quantity',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final products = ProductDao(db);
      final productId = await products.createProduct(
          code: '72067',
          name: '点数测试',
          boxesPerBoard: 40,
          piecesPerBox: 12,
          boxesPerLayer: const Value(8));
      final batchId = await products.createBatch(
          productId: productId,
          actualBatch: 'LAYER-BATCH',
          boxesPerLayer: const Value(8),
          dateBatch: '2026.12.26',
          initialBoxes: 100);
      final orders = OrderDao(db);
      final orderId = await orders.createOrder(
          waybillNo: 'LAYER-$quantity',
          merchantName: '点数客户',
          orderDate: DateTime(2026, 12, 26));
      await orders.addOrderItem(
          orderId: orderId,
          productId: productId,
          batchId: batchId,
          boxes: quantity,
          boxesPerBoard: 40,
          piecesPerBox: 12);
      final before = (await StockDao(db).inventoryDetailRows()).single;
      expect(before.currentBoxes, 100);
      expect(before.availableBoxes, 100 - quantity);
      final inventory = BoardCalculator.formatQuantity(
          boxes: before.currentBoxes,
          boxesPerBoard: before.batch.boxesPerBoard,
          boxesPerLayer: before.batch.boxesPerLayer);
      final detail = await orders.orderDetail(orderId);
      final line = detail.lines.single;
      final picking = BoardCalculator.formatQuantity(
          boxes: line.item.boxes,
          boxesPerBoard: line.item.boxesPerBoard,
          boxesPerLayer: line.batch.boxesPerLayer);
      expect(inventory, '100箱＝2板＋20箱（2层+4箱）');
      expect(picking, quantity == 56 ? '56箱＝1板＋16箱（2层）' : '57箱＝1板＋17箱（2层+1箱）');
      final aggregate =
          (await orders.orderRestockAggregates(status: OrderStatus.pending))
              .single;
      expect(aggregate.boxesPerLayer, 8);
      expect(aggregate.totalBoxes, quantity);
      await OrderCompletionService(db)
          .updateStatus(orderId: orderId, target: OrderStatus.done);
      final after = (await StockDao(db).inventoryDetailRows()).single;
      expect(after.currentBoxes, 100 - quantity);
      final remaining = BoardCalculator.formatQuantity(
          boxes: after.currentBoxes, boxesPerBoard: 40, boxesPerLayer: 8);
      expect(remaining, quantity == 56 ? '44箱＝1板＋4箱' : '43箱＝1板＋3箱');
      final session =
          await StocktakeDao(db).createOrLoadSession(month: DateTime(2026, 12));
      expect(session.items.single.boxesPerLayer, 8);
      // ignore: avoid_print
      print('LAYER_BUSINESS=$inventory|PICKING=$picking|REMAINING=$remaining');
    });
  }
  test('layer validation and absent legacy callers preserve stored setting',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = ProductDao(db);
    final id = await dao.createProduct(
        code: '20379',
        name: '规格',
        boxesPerBoard: 80,
        piecesPerBox: 12,
        boxesPerLayer: const Value(13));
    await dao.createProduct(
        code: '20379', name: '规格更名', boxesPerBoard: 80, piecesPerBox: 12);
    expect((await db.select(db.products).get()).single.boxesPerLayer, 13);
    final batch = await dao.createBatch(
        productId: id,
        actualBatch: 'B',
        dateBatch: '2026.12.26',
        initialBoxes: 100);
    expect((await db.select(db.batches).get()).single.boxesPerLayer, isNull);
    await expectLater(
        dao.createProduct(
            code: 'BAD',
            name: '错误',
            boxesPerBoard: 40,
            piecesPerBox: 12,
            boxesPerLayer: const Value(41)),
        throwsA(isA<InvalidProductQuantityException>()));
    await dao.updateBaseInfoEntry(
        batchId: batch,
        code: '20379',
        name: '规格',
        actualBatch: 'B',
        dateBatch: '2026.12.26',
        currentBoxes: 100,
        boxesPerBoard: 80,
        piecesPerBox: 12,
        tsRequired: false,
        boxesPerLayer: const Value(null));
    expect((await db.select(db.products).get()).single.boxesPerLayer, 13);
    expect((await db.select(db.batches).get()).single.boxesPerLayer, isNull);
  });
  test('schema28 upgrades layer columns without changing legacy stock',
      () async {
    final dir = await Directory.systemTemp.createTemp('layer-schema-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/legacy.sqlite');
    final db = AppDatabase.forTesting(NativeDatabase(file));
    final p = await ProductDao(db).createProduct(
        code: 'OLD', name: '旧资料', boxesPerBoard: 40, piecesPerBox: 12);
    await ProductDao(db).createBatch(
        productId: p,
        actualBatch: 'OLD-B',
        dateBatch: '2026.12.26',
        initialBoxes: 100);
    for (final table in ['products', 'batches', 'stocktake_items']) {
      await db
          .customStatement('ALTER TABLE $table DROP COLUMN boxes_per_layer');
    }
    await db.customStatement('PRAGMA user_version = 28');
    await db.close();
    final reopened = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(reopened.close);
    expect(reopened.schemaVersion, 29);
    final rows = await StockDao(reopened).inventoryDetailRows();
    expect(rows.single.currentBoxes, 100);
    expect(rows.single.batch.boxesPerLayer, isNull);
    expect(rows.single.product.boxesPerLayer, isNull);
  });
}
