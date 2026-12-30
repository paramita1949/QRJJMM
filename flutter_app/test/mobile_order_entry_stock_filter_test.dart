// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/features/orders/order_edit_screen.dart';

Future<int> product(AppDatabase db, String code, {int? boxes}) async {
  final id = await db.into(db.products).insert(ProductsCompanion.insert(
      code: code, name: '产品$code', boxesPerBoard: 40, piecesPerBox: 30));
  if (boxes != null) {
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: id,
        actualBatch: 'B$code',
        dateBatch: '2029.9.25',
        initialBoxes: boxes,
        boxesPerBoard: 40));
  }
  return id;
}

Finder productField() => find.byType(DropdownButtonFormField<int>).first;
DropdownButton<int> productButton(WidgetTester t) =>
    t.widget<DropdownButton<int>>(find
        .descendant(
            of: productField(), matching: find.byType(DropdownButton<int>))
        .first);
Future<void> mount(WidgetTester t, AppDatabase db) async {
  await t.binding.setSurfaceSize(const Size(390, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(home: OrderEditScreen(database: db)));
  await t.pumpAndSettle();
}

void main() {
  test('order entry only products with a positive available batch', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      final empty = await product(db, 'EMPTY');
      final zero = await product(db, 'ZERO', boxes: 0);
      final sold = await product(db, 'SOLD', boxes: 10);
      final mixed = await product(db, 'MIXED', boxes: 0);
      final positive = await product(db, 'POSITIVE', boxes: 20);
      final batch = (await ProductDao(db).batchesForProduct(sold)).single;
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch.id,
          movementDate: DateTime.now(),
          type: StockMovementType.orderOut,
          boxes: 10));
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: mixed,
          actualBatch: 'HAS',
          dateBatch: '2029.9.26',
          initialBoxes: 5,
          boxesPerBoard: 40));
      final options = await ProductDao(db).productsForOrderEntry();
      expect(options.map((o) => o.product.id), [positive, mixed]);
      expect(options.map((o) => o.currentBoxes), [20, 5]);
      expect(await ProductDao(db).allProducts(), hasLength(5));
      expect(options.any((o) => [empty, zero, sold].contains(o.product.id)),
          isFalse);
      print(
          'PRODUCT_STOCK visible POSITIVE20 MIXED5; hidden empty/zero/sold; records kept5');
    } finally {
      await db.close();
    }
  });
  testWidgets('dropdown excludes zero stock and permits stocked code selection',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await product(db, 'ZERO', boxes: 0);
    await product(db, 'EMPTY');
    final stocked = await product(db, 'STOCK', boxes: 5);
    await mount(t, db);
    expect(productButton(t).items!.map((i) => i.value), [stocked]);
    await t.tap(productField());
    await t.pumpAndSettle();
    expect(find.text('ZERO'), findsNothing);
    expect(find.text('EMPTY'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
      'all zero stock has empty disabled selector without deleting product',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await product(db, 'ZERO', boxes: 0);
    await mount(t, db);
    final field = t.widget<DropdownButtonFormField<int>>(productField());
    expect(productButton(t).items, isEmpty);
    expect(field.onChanged, isNull);
    expect(find.text('暂无可用库存'), findsOneWidget);
    expect(await ProductDao(db).allProducts(), hasLength(1));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  for (final next in [false, true]) {
    testWidgets('saving last boxes refreshes product selection next=$next',
        (t) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final stocked = await product(db, 'STOCK', boxes: 5);
      await product(db, 'ZERO', boxes: 0);
      await mount(t, db);
      await t.enterText(find.byKey(const Key('waybillNoField')), 'SHIP-1');
      await t.enterText(find.byKey(const Key('merchantNameField')), '门店');
      await t.enterText(find.byKey(const Key('boxesField')), '5');
      await t.tap(find.text(next ? '下一单' : '继续'));
      await t.pumpAndSettle();
      final field = t.widget<DropdownButtonFormField<int>>(productField());
      expect(productButton(t).items, isEmpty);
      expect(field.initialValue, isNull);
      expect(field.onChanged, isNull);
      expect(await db.select(db.orderItems).get(), hasLength(1));
      expect((await ProductDao(db).allProducts()).map((p) => p.id),
          contains(stocked));
      expect(t.takeException(), isNull);
      print(
          'SAVE_LAST_BOXES next=$next removed selection safely; orderline retained1');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }
}
