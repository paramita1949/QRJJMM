// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/data/daos/stocktake_dao.dart';
import 'package:qrscan_windows/shared/utils/board_calculator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProductDao products;
  late OrderDao orders;
  late int product;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    products = ProductDao(db);
    orders = OrderDao(db);
    product = await products.createProduct(
        code: '72067', name: '六神花露水195ML', boxesPerBoard: 40, piecesPerBox: 30);
    // Legacy product-wide data must not supply a missing batch specification.
    await (db.update(db.products)..where((p) => p.id.equals(product)))
        .write(const ProductsCompanion(boxesPerLayer: Value(9)));
  });
  tearDown(() => db.close());
  Future<int> batch(String code, {Value<int?> layer = const Value.absent()}) =>
      products.createBatch(
          productId: product,
          actualBatch: code,
          dateBatch: '2029.9.6',
          initialBoxes: 100,
          boxesPerLayer: layer);
  Future<void> edit(int id, int? layer) async {
    final entry = (await products.getBaseInfoEntry(id))!;
    await products.updateBaseInfoEntry(
        batchId: id,
        code: '72067',
        name: '六神花露水195ML',
        actualBatch: entry.batch.actualBatch,
        dateBatch: entry.batch.dateBatch,
        boxesPerBoard: 40,
        piecesPerBox: 30,
        boxesPerLayer: Value(layer),
        tsRequired: false);
  }

  Future<int> order(int id, {bool picked = false}) async {
    final no = await orders.createOrder(
        waybillNo: 'WB-$id-$picked',
        merchantName: '同一商家',
        orderDate: DateTime(2026, 6, 4));
    await orders.addOrderItem(
        orderId: no,
        productId: product,
        batchId: id,
        boxes: 57,
        boxesPerBoard: 40,
        piecesPerBox: 30);
    if (picked) {
      await orders.setOrderItemsPickedByOrder(orderId: no, isPicked: true);
    }
    return no;
  }

  test('new batch never inherits product or another batch layer', () async {
    final a = await batch('A', layer: const Value(8));
    final b = await batch('B');
    final c = await batch('C', layer: const Value(null));
    expect((await products.getBaseInfoEntry(a))!.batch.boxesPerLayer, 8);
    expect((await products.getBaseInfoEntry(b))!.batch.boxesPerLayer, isNull);
    expect((await products.getBaseInfoEntry(c))!.batch.boxesPerLayer, isNull);
    print('NEW_BATCH A=8 B=null C=null despite legacy product=9');
  });
  test('edit and clear update only the selected batch including other date',
      () async {
    final a = await batch('A', layer: const Value(8));
    final b = await batch('B', layer: const Value(6));
    final c = await products.createBatch(
        productId: product,
        actualBatch: 'A',
        dateBatch: '2029.9.7',
        initialBoxes: 100,
        boxesPerLayer: const Value(5));
    await edit(a, 7);
    expect((await products.getBaseInfoEntry(b))!.batch.boxesPerLayer, 6);
    expect((await products.getBaseInfoEntry(c))!.batch.boxesPerLayer, 5);
    expect((await products.getBaseInfoEntry(a))!.product.boxesPerLayer, 9);
    await edit(a, null);
    expect((await products.getBaseInfoEntry(a))!.batch.boxesPerLayer, isNull);
    expect((await products.getBaseInfoEntry(b))!.batch.boxesPerLayer, 6);
    expect((await products.getBaseInfoEntry(a))!.product.boxesPerLayer, 9);
    print('EDIT A=8->7->null B=6 C(A/otherDate)=5 product=9 unchanged');
  });
  for (final picked in [false, true]) {
    test('stock order and picking all use current batch only picked=$picked',
        () async {
      final a = await batch('A', layer: const Value(8));
      final b = await batch('B', layer: const Value(6));
      final c = await batch('C', layer: const Value(null));
      for (final (id, expected) in [(a, 8), (b, 6), (c, null)]) {
        final oid = await order(id, picked: picked);
        final detail = await orders.orderDetail(oid);
        final line = detail.lines.single;
        expect(line.batch.id, id);
        expect(line.batch.boxesPerLayer, expected);
        final stocks = await StockDao(db).inventoryDetailRows();
        expect(stocks.firstWhere((r) => r.batch.id == id).batch.boxesPerLayer,
            expected);
        final aggregate =
            (await orders.orderRestockAggregates(pickedOnly: picked))
                .firstWhere((r) => r.batchId == id);
        expect(aggregate.boxesPerLayer, expected);
        final sources = await orders.orderRestockWaybillLines(
            productCode: '72067',
            actualBatch: line.batch.actualBatch,
            dateBatch: line.batch.dateBatch,
            pickedOnly: picked);
        expect(sources.single.boxesPerLayer, expected);
        final text = BoardCalculator.formatQuantity(
            boxes: 57,
            boxesPerBoard: 40,
            boxesPerLayer: aggregate.boxesPerLayer);
        expect(
            text,
            expected == 8
                ? '57箱＝1板＋17箱（2层+1箱）'
                : expected == 6
                    ? '57箱＝1板＋17箱（2层+5箱）'
                    : '57箱＝1板+17箱');
        print('BATCH $id layer=$expected stock=100 order=57 picking=$text');
      }
      await edit(a, null);
      final cleared = (await orders.orderRestockAggregates(pickedOnly: picked))
          .firstWhere((r) => r.batchId == a);
      expect(cleared.boxesPerLayer, isNull);
      expect(
          (await orders.orderRestockAggregates(pickedOnly: picked))
              .firstWhere((r) => r.batchId == b)
              .boxesPerLayer,
          6);
      expect(await db.select(db.stockMovements).get(), isEmpty);
      expect((await db.select(db.orderItems).get()).map((r) => r.boxes),
          everyElement(57));
    });
  }
  test('mixed batch layers never leak into a product-date order total',
      () async {
    final a = await batch('A', layer: const Value(8));
    final b = await batch('B', layer: const Value(6));
    final o = await orders.createOrder(
        waybillNo: 'MIXED',
        merchantName: '同一商家',
        orderDate: DateTime(2026, 6, 4));
    for (final id in [a, b]) {
      await orders.addOrderItem(
          orderId: o,
          productId: product,
          batchId: id,
          boxes: 17,
          boxesPerBoard: 40,
          piecesPerBox: 30);
    }
    final summary = (await orders.orderSummaries()).single;
    expect(summary.restockSummaryText, '72067 2029.9.6 需34箱');
    print('MIXED_BATCH_ORDER total=34 no layer derived from A=8 or B=6');
  });
  test('stocktake snapshots never borrow legacy product layer', () async {
    final a = await batch('A', layer: const Value(8));
    final b = await batch('B', layer: const Value(null));
    await (db.update(db.batches)..where((r) => r.productId.equals(product)))
        .write(const BatchesCompanion(hasShipped: Value(true)));
    final snapshot =
        await StocktakeDao(db).createOrLoadSession(month: DateTime(2026, 6));
    expect(snapshot.items.firstWhere((r) => r.batchId == a).boxesPerLayer, 8);
    expect(
        snapshot.items.firstWhere((r) => r.batchId == b).boxesPerLayer, isNull);
    print('STOCKTAKE A=8 B=null currentBoxes=100 each');
  });
}
