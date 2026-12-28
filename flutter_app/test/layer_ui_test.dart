import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/data/daos/stock_dao.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/features/orders/order_detail_screen.dart';
import 'package:qrscan_flutter/features/orders/order_completion_service.dart';
import 'package:qrscan_flutter/features/base_info/base_info_edit_screen.dart';
import 'package:qrscan_flutter/features/inventory/inventory_detail_screen.dart';

void main() {
  for (final done in [false, true]) {
    for (final width in [360.0, 600.0]) {
      for (final scale in [1.0, 1.5]) {
        testWidgets(
            'waybill quantity without duplicate conversion done=$done width=$width scale=$scale',
            (t) async {
          t.view.physicalSize = Size(width, 1400);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final fixtures = [
            (10, 70, null, null, '10箱'),
            (1, 70, null, null, '1箱'),
            (17, 40, 8, null, '17箱（2层+1箱）'),
            (57, 40, 8, null, '57箱＝1板＋17箱（2层+1箱）'),
            (80, 40, 8, null, '80箱＝2板'),
            (7, 40, 8, null, '7箱'),
            (57, 40, 8, 4, '57箱＝1板＋17箱（4层+1箱）'),
          ];
          for (final fixture in fixtures) {
            final db = AppDatabase.forTesting(NativeDatabase.memory());
            try {
              final products = ProductDao(db);
              final orders = OrderDao(db);
              final p = await products.createProduct(
                  code: '20148',
                  name: '明细数量',
                  boxesPerBoard: fixture.$2,
                  piecesPerBox: 30,
                  boxesPerLayer: Value(fixture.$3));
              final b = await products.createBatch(
                  productId: p,
                  actualBatch: 'FBLAFEX',
                  dateBatch: '2029.8.11',
                  initialBoxes: 100);
              // Layer specification is explicitly stored on each batch.
              await (db.update(db.batches)..where((v) => v.id.equals(b))).write(
                  BatchesCompanion(
                      boxesPerLayer: Value(fixture.$4 ?? fixture.$3)));
              final order = await orders.createOrder(
                  waybillNo: '1699762',
                  merchantName: '图源日用',
                  orderDate: DateTime(2026, 6, 4));
              await orders.addOrderItem(
                  orderId: order,
                  productId: p,
                  batchId: b,
                  boxes: fixture.$1,
                  boxesPerBoard: fixture.$2,
                  piecesPerBox: 30);
              if (done) {
                await OrderCompletionService(db)
                    .updateStatus(orderId: order, target: OrderStatus.done);
              }
              final beforeItems = await db.select(db.orderItems).get();
              final beforeBatch = await db.select(db.batches).get();
              final beforeMovements = await db.select(db.stockMovements).get();
              await t.pumpWidget(MaterialApp(
                builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!),
                home: OrderDetailScreen(orderId: order, database: db),
              ));
              await t.pumpAndSettle();
              expect(find.text(fixture.$5), findsOneWidget);
              expect(find.text('${fixture.$1}箱＝${fixture.$1}箱'), findsNothing);
              expect(t.takeException(), isNull);
              expect(await db.select(db.orderItems).get(), beforeItems);
              expect(await db.select(db.batches).get(), beforeBatch);
              expect(await db.select(db.stockMovements).get(), beforeMovements);
              await t.pumpWidget(const SizedBox.shrink());
              await t.pumpAndSettle();
            } finally {
              await db.close();
            }
          }
        });
      }
    }
  }
  for (final current in [0, 2]) {
    for (final width in [360.0, 600.0]) {
      testWidgets('save layer spec independently current=$current width=$width',
          (t) async {
        t.view.physicalSize = Size(width, 1200);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final dao = ProductDao(db);
        final product = await dao.createProduct(
            code: '72067', name: '规格独立', boxesPerBoard: 40, piecesPerBox: 30);
        final batch = await dao.createBatch(
            productId: product,
            actualBatch: 'SPEC',
            dateBatch: '2029.9.7',
            initialBoxes: 100);
        await StockDao(db).addMovement(
            batchId: batch,
            movementDate: DateTime(2026, 12, 26),
            type: StockMovementType.orderOut,
            boxes: 100 - current);
        final movements = await db.select(db.stockMovements).get();
        bool? saved;
        await t.pumpWidget(MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        child: const Text('编辑'),
                        onPressed: () async {
                          saved = await Navigator.of(context).push<bool>(
                              MaterialPageRoute(
                                  builder: (_) => BaseInfoEditScreen(
                                      database: db, editingBatchId: batch)));
                        })))));
        await t.tap(find.text('编辑'));
        await t.pumpAndSettle();
        final layer = find.descendant(
            of: find.byKey(const Key('boxesPerLayerField')),
            matching: find.byType(TextFormField));
        await t.ensureVisible(layer);
        await t.pumpAndSettle();
        await t.enterText(layer, '8');
        await t.pumpAndSettle();
        final save = find.byKey(const Key('saveBaseInfoButton'));
        await t.ensureVisible(save);
        await t.pumpAndSettle();
        await t.tap(save);
        await t.pumpAndSettle();
        expect(saved, isTrue);
        expect(find.text('请输入大于0的数字'), findsNothing);
        final after = await dao.getBaseInfoEntry(batch);
        expect(after!.currentBoxes, current);
        expect(after.batch.initialBoxes, 100);
        expect(after.batch.boxesPerLayer, 8);
        expect(after.product.boxesPerLayer, isNull);
        expect(await db.select(db.stockMovements).get(), movements);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      });
    }
  }
  for (final width in [360.0, 600.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets(
          'mobile layer configuration and physical stock width $width scale $scale',
          (t) async {
        t.view.physicalSize = Size(width, 1000);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final dao = ProductDao(db);
        final p = await dao.createProduct(
            code: '72067',
            name: '点数产品',
            boxesPerBoard: 40,
            piecesPerBox: 12,
            boxesPerLayer: const Value(8));
        final b = await dao.createBatch(
            productId: p,
            actualBatch: 'LAYER-B',
            boxesPerLayer: const Value(8),
            dateBatch: '2026.12.26',
            initialBoxes: 100);
        Widget app(Widget child) => MaterialApp(
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: child);
        await t.pumpWidget(
            app(BaseInfoEditScreen(database: db, editingBatchId: b)));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(
            find.byKey(const Key('boxesPerLayerField')), 150,
            scrollable: find.byType(Scrollable).first);
        await t.pumpAndSettle();
        final inputs = find.descendant(
            of: find.byKey(const Key('boxesPerLayerField')),
            matching: find.byType(TextFormField));
        expect(t.widget<TextFormField>(inputs).controller!.text, '8');
        expect(find.text('满板规格：40箱（5层）'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(app(InventoryDetailScreen(database: db)));
        await t.pumpAndSettle();
        await t.ensureVisible(find.byKey(const Key('inventory-group-72067')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('inventory-group-72067')));
        await t.pumpAndSettle();
        expect(find.text('现存数量 100箱＝2板＋20箱（2层+4箱）'), findsOneWidget);
        expect(t.takeException(), isNull);
        // ignore: avoid_print
        print(
            'LAYER_MOBILE_UI=width:$width|scale:$scale|physical-quantity:100|layer-config:8');
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await db.close();
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
