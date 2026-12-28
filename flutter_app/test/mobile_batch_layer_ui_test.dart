// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/features/base_info/base_info_edit_screen.dart';
import 'package:qrscan_flutter/features/orders/order_detail_screen.dart';
import 'package:qrscan_flutter/features/orders/order_completion_service.dart';
import 'package:qrscan_flutter/features/calendar/outbound_calendar_screen.dart';
import 'package:qrscan_flutter/shared/search/search_preference_store.dart';

class _Preferences implements SearchPreferenceStore {
  @override
  Future<String?> loadOrderSearchMode() async => null;
  @override
  Future<List<SearchRecordPreference>> loadOrderSearchRecords() async => [];
  @override
  Future<String?> loadOutboundSearchType() async => null;
  @override
  Future<void> saveOrderSearchMode(String value) async {}
  @override
  Future<void> saveOrderSearchRecords(
      List<SearchRecordPreference> value) async {}
  @override
  Future<void> saveOutboundSearchType(String value) async {}
}

Future<List<int>> seed(AppDatabase db) async {
  final dao = ProductDao(db);
  final p = await dao.createProduct(
      code: '72067',
      name: '批号独立',
      boxesPerBoard: 40,
      piecesPerBox: 30,
      boxesPerLayer: const Value(8));
  final result = <int>[];
  for (final entry in [('1', 8), ('2', null), ('3', 5)]) {
    result.add(await dao.createBatch(
        productId: p,
        actualBatch: entry.$1,
        dateBatch: '2029.9.10',
        initialBoxes: 100,
        boxesPerLayer: Value(entry.$2)));
  }
  return result;
}

Finder field(String key) => find.descendant(
    of: find.byKey(Key(key)), matching: find.byType(TextFormField));
String value(WidgetTester t, String key) =>
    t.widget<TextFormField>(field(key)).controller!.text;
Future<void> enter(WidgetTester t, String key, String text) async {
  await t.ensureVisible(field(key));
  await t.pumpAndSettle();
  await t.enterText(field(key), text);
  await t.pumpAndSettle();
}

void size(WidgetTester t, double width) {
  t.view.physicalSize = Size(width, 1400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  for (final width in [360.0, 600.0]) {
    testWidgets('batch edit reopen and clear remain isolated width=$width',
        (t) async {
      size(t, width);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final ids = await seed(db);
      final dao = ProductDao(db);
      final nav = GlobalKey<NavigatorState>();
      await t
          .pumpWidget(MaterialApp(navigatorKey: nav, home: const Scaffold()));
      Future<void> open(int id) async {
        nav.currentState!.push(MaterialPageRoute(
            builder: (_) =>
                BaseInfoEditScreen(database: db, editingBatchId: id)));
        await t.pumpAndSettle();
      }

      Future<void> save() async {
        final button = find.byKey(const Key('saveBaseInfoButton'));
        await t.ensureVisible(button);
        await t.pumpAndSettle();
        await t.tap(button);
        await t.pumpAndSettle();
      }

      await open(ids.first);
      expect(value(t, 'boxesPerLayerField'), '8');
      await enter(t, 'boxesPerLayerField', '10');
      await save();
      for (var i = 1; i < 3; i++) {
        await open(ids[i]);
        expect(value(t, 'boxesPerLayerField'), i == 1 ? '' : '5');
        nav.currentState!.pop();
        await t.pumpAndSettle();
      }
      await open(ids.first);
      expect(value(t, 'boxesPerLayerField'), '10');
      await enter(t, 'boxesPerLayerField', '');
      await save();
      await open(ids.first);
      expect(value(t, 'boxesPerLayerField'), '');
      expect(
          (await dao.getBaseInfoEntry(ids.first))!.batch.boxesPerLayer, isNull);
      expect((await dao.getBaseInfoEntry(ids[1]))!.batch.boxesPerLayer, isNull);
      expect((await dao.getBaseInfoEntry(ids[2]))!.batch.boxesPerLayer, 5);
      expect((await db.select(db.products).getSingle()).boxesPerLayer, 8);
      expect(await db.select(db.stockMovements).get(), isEmpty);
      expect((await db.select(db.batches).get()).map((b) => b.initialBoxes),
          everyElement(100));
      expect(t.takeException(), isNull);
      print(
          'BATCH_EDIT width=$width batch1=8->10->unset batch2=unset batch3=5 stock=unchanged');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
    testWidgets('product selection and continue never copy layer width=$width',
        (t) async {
      size(t, width);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seed(db);
      await t.pumpWidget(MaterialApp(home: BaseInfoEditScreen(database: db)));
      await t.pumpAndSettle();
      await enter(t, 'productCodeField', '72067');
      expect(value(t, 'boxesPerLayerField'), '');
      await enter(t, 'actualBatchField', '4');
      await enter(t, 'dateBatchField', '2029.9.11');
      await enter(t, 'stockPiecesField', '3000');
      await enter(t, 'boxesPerLayerField', '6');
      final save = find.byKey(const Key('saveSameProductButton'));
      await t.ensureVisible(save);
      await t.pumpAndSettle();
      await t.tap(save);
      await t.pumpAndSettle();
      expect(
          (await db.select(db.batches).get())
              .singleWhere((b) => b.actualBatch == '4')
              .boxesPerLayer,
          6);
      expect(value(t, 'boxesPerLayerField'), '');
      expect((await db.select(db.products).getSingle()).boxesPerLayer, 8);
      expect(t.takeException(), isNull);
      print(
          'BATCH_CONTINUE width=$width newBatch=6 nextBatch=unset siblings=unchanged');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }

  testWidgets('live waybill refresh uses edited batch and cleared layer',
      (t) async {
    size(t, 600);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ids = await seed(db);
    final orders = OrderDao(db);
    final dao = ProductDao(db);
    final p = await db.select(db.products).getSingle();
    final order = await orders.createOrder(
        waybillNo: 'REFRESH',
        merchantName: '独立刷新',
        orderDate: DateTime(2026, 6, 4));
    await orders.addOrderItem(
        orderId: order,
        productId: p.id,
        batchId: ids[1],
        boxes: 57,
        boxesPerBoard: 40,
        piecesPerBox: 30);
    final oldItems = await db.select(db.orderItems).get();
    final oldMovements = await db.select(db.stockMovements).get();
    await t.pumpWidget(
        MaterialApp(home: OrderDetailScreen(database: db, orderId: order)));
    await t.pumpAndSettle();
    expect(find.text('57箱＝1板+17箱'), findsOneWidget);
    Future<void> update(int? layer) => dao.updateBaseInfoEntry(
        batchId: ids[1],
        code: '72067',
        name: '批号独立',
        actualBatch: '2',
        dateBatch: '2029.9.10',
        currentBoxes: 100,
        boxesPerBoard: 40,
        piecesPerBox: 30,
        boxesPerLayer: Value(layer),
        tsRequired: false);
    await update(10);
    await t.pumpAndSettle();
    expect(find.text('57箱＝1板＋17箱（1层+7箱）'), findsOneWidget);
    await update(null);
    await t.pumpAndSettle();
    expect(find.text('57箱＝1板+17箱'), findsOneWidget);
    expect((await dao.getBaseInfoEntry(ids.first))!.batch.boxesPerLayer, 8);
    expect((await dao.getBaseInfoEntry(ids[2]))!.batch.boxesPerLayer, 5);
    expect(await db.select(db.orderItems).get(), oldItems);
    expect(await db.select(db.stockMovements).get(), oldMovements);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });

  testWidgets('historical waybill and calendar exclude product fallback',
      (t) async {
    size(t, 600);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ids = await seed(db);
    final orders = OrderDao(db);
    final p = await db.select(db.products).getSingle();
    final order = await orders.createOrder(
        waybillNo: 'OLD2',
        merchantName: '历史商家',
        orderDate: DateTime(2026, 6, 4));
    await orders.addOrderItem(
        orderId: order,
        productId: p.id,
        batchId: ids[1],
        boxes: 57,
        boxesPerBoard: 40,
        piecesPerBox: 30);
    await OrderCompletionService(db)
        .updateStatus(orderId: order, target: OrderStatus.done);
    final oldOrders = await db.select(db.orders).get();
    final oldItems = await db.select(db.orderItems).get();
    final oldMovements = await db.select(db.stockMovements).get();
    await t.pumpWidget(
        MaterialApp(home: OrderDetailScreen(database: db, orderId: order)));
    await t.pumpAndSettle();
    expect(find.text('57箱＝1板+17箱'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await t.pumpWidget(MaterialApp(
        home: OutboundCalendarScreen(
            database: db, searchPreferenceStore: _Preferences())));
    await t.pumpAndSettle();
    final mode = find.byKey(const ValueKey('outboundSearchType-waybill'));
    await t.ensureVisible(mode);
    await t.pumpAndSettle();
    await t.tap(mode);
    await t.enterText(find.byType(TextField).first, 'OLD2');
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    expect(find.textContaining('运单 OLD2 · 历史商家 · 57箱＝1板+17箱'), findsOneWidget);
    expect(find.textContaining('（2层+1箱）'), findsNothing);
    expect(await db.select(db.orders).get(), oldOrders);
    expect(await db.select(db.orderItems).get(), oldItems);
    expect(await db.select(db.stockMovements).get(), oldMovements);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });

  test('mixed same-date batches remain separate in historical summary',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ids = await seed(db);
    final orders = OrderDao(db);
    final p = await db.select(db.products).getSingle();
    final order = await orders.createOrder(
        waybillNo: 'MIXED',
        merchantName: '混合批号',
        orderDate: DateTime(2026, 6, 4));
    for (final id in ids) {
      await orders.addOrderItem(
          orderId: order,
          productId: p.id,
          batchId: id,
          boxes: 17,
          boxesPerBoard: 40,
          piecesPerBox: 30);
    }
    await OrderCompletionService(db)
        .updateStatus(orderId: order, target: OrderStatus.done);
    final search = await orders.searchCompletedOrderSummaries(
        mode: OrderSearchMode.waybill, query: 'MIXED', offset: 0, limit: 10);
    final text = search.orders.single.restockSummaryText;
    expect(text, contains('17箱（2层+1箱）'));
    expect(text, contains('17箱（3层+2箱）'));
    print('HISTORY_MIXED $text');
  });
}
