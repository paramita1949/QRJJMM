import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/data/daos/stock_dao.dart';
import 'package:qrscan_flutter/features/inventory/inventory_detail_screen.dart';
import 'package:qrscan_flutter/shared/utils/inventory_quantity_display.dart';

void main() {
  for (final width in [360.0, 600.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('initial inbound switches units width $width scale $scale',
          (tester) async {
        tester.view.physicalSize = Size(width, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final productId = await ProductDao(db).createProduct(
          code: '72067',
          name: '入库测试',
          boxesPerBoard: 40,
          piecesPerBox: 30,
        );
        final batchId = await ProductDao(db).createBatch(
          productId: productId,
          actualBatch: 'INBOUND-A',
          dateBatch: '2026.12.26',
          initialBoxes: 100,
        );
        final stock = StockDao(db);
        await stock.addMovement(
          batchId: batchId,
          movementDate: DateTime(2026, 12, 26),
          type: StockMovementType.orderOut,
          boxes: 20,
        );
        await stock.updateFrozenBoxes(batchId: batchId, frozenBoxes: 10);
        final before = await db.select(db.batches).getSingle();
        await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: InventoryDetailScreen(database: db),
        ));
        await tester.pumpAndSettle();
        await tester
            .ensureVisible(find.byKey(const Key('inventory-group-72067')));
        await tester.tap(find.byKey(const Key('inventory-group-72067')));
        await tester.pumpAndSettle();
        expect(find.text('入库数量 100箱'), findsOneWidget);
        expect(find.byIcon(Icons.swap_horiz_rounded), findsNothing);
        expect(find.text('总数 2400'), findsOneWidget);
        expect(find.text('可用 70箱'), findsOneWidget);
        expect(find.text('2,400 件'), findsOneWidget);
        final selector = find.byKey(const Key('inventoryInboundUnit'));
        for (final entry
            in {'件': '3000件', '板': '2板＋20箱', '箱': '100箱'}.entries) {
          await tester.ensureVisible(selector);
          await tester.pumpAndSettle();
          await tester.tap(
              find.descendant(of: selector, matching: find.text(entry.key)));
          await tester.pumpAndSettle();
          expect(find.text('入库数量 ${entry.value}'), findsOneWidget);
          expect(find.text('总数 2400'), findsOneWidget);
          expect(find.text('可用 70箱'), findsOneWidget);
          expect(find.text('2,400 件'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        for (final quantity in ['2板＋20箱', '3000件', '100箱']) {
          final inbound = find.textContaining('入库数量 ');
          await tester.ensureVisible(inbound);
          await tester.pumpAndSettle();
          await tester.tap(inbound);
          await tester.pumpAndSettle();
          expect(find.text('入库数量 $quantity'), findsOneWidget);
          expect(find.text('总数 2400'), findsOneWidget);
          expect(find.text('可用 70箱'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        expect(find.text('现存数量 80箱＝2板'), findsOneWidget);
        expect(find.textContaining('现存点数'), findsNothing);
        final heading = find.text('入库数量');
        await tester.ensureVisible(heading);
        await tester.pumpAndSettle();
        await tester.tap(heading);
        await tester.pumpAndSettle();
        expect(find.text('入库数量 2板＋20箱'), findsOneWidget);
        expect(await db.select(db.batches).getSingle(), before);
        expect(await db.select(db.stockMovements).get(), hasLength(1));
        // ignore: avoid_print
        print(
            'INBOUND: width=$width scale=$scale original=100箱/3000件/2板＋20箱 current=80箱 available=70箱 database=unchanged');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }
  }

  testWidgets('zero stock keeps original inbound and unit across filters',
      (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = ProductDao(db);
    final productId = await dao.createProduct(
        code: '19723', name: '已空批次', boxesPerBoard: 40, piecesPerBox: 30);
    final batchId = await dao.createBatch(
        productId: productId,
        actualBatch: 'EMPTY-A',
        dateBatch: '2029.1.8',
        initialBoxes: 80);
    await StockDao(db).addMovement(
        batchId: batchId,
        movementDate: DateTime(2026, 12, 26),
        type: StockMovementType.orderOut,
        boxes: 80);
    await tester
        .pumpWidget(MaterialApp(home: InventoryDetailScreen(database: db)));
    await tester.pumpAndSettle();
    final selector = find.byKey(const Key('inventoryInboundUnit'));
    await tester.tap(find.descendant(of: selector, matching: find.text('板')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('零库存'));
    await tester.pumpAndSettle();
    expect(find.text('入库数量 2板'), findsOneWidget);
    await tester.tap(find.descendant(of: selector, matching: find.text('件')));
    await tester.pumpAndSettle();
    expect(find.text('入库数量 2400件'), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('inventory-group-19723')));
    expect(find.text('入库数量 2400件'), findsOneWidget);
    expect(find.text('总数 0'), findsOneWidget);
    await tester.tap(find.text('零库存'));
    await tester.pumpAndSettle();
    for (final quantity in ['80箱', '2板', '2400件']) {
      final inbound = find.textContaining('入库数量 ');
      await tester.ensureVisible(inbound);
      await tester.pumpAndSettle();
      await tester.tap(inbound);
      await tester.pumpAndSettle();
      expect(find.text('入库数量 $quantity'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  test('inbound zero and partial boards are exact', () {
    for (final boxes in [0, 8, 40, 100]) {
      expect(
          formatInventoryQuantity(
              boxes: boxes,
              piecesPerBox: 30,
              boxesPerBoard: 40,
              unit: InventoryQuantityUnit.pieces),
          '${boxes * 30}件');
    }
    expect(
        formatInventoryQuantity(
            boxes: 8,
            piecesPerBox: 30,
            boxesPerBoard: 40,
            unit: InventoryQuantityUnit.boards),
        '8箱');
    expect(
        formatInventoryQuantity(
            boxes: 8,
            piecesPerBox: 0,
            boxesPerBoard: 40,
            unit: InventoryQuantityUnit.pieces),
        '8箱');
  });
}
