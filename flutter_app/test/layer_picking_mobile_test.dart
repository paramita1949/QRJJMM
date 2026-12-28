import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/features/orders/order_list_screen.dart';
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
      List<SearchRecordPreference> records) async {}
  @override
  Future<void> saveOutboundSearchType(String value) async {}
}

Finder richContaining(String text) => find.byWidgetPredicate(
    (widget) => widget is RichText && widget.text.toPlainText().contains(text));

void main() {
  for (final picked in [false, true]) {
    testWidgets('picking layer packaging edge cases picked=$picked',
        (tester) async {
      tester.view.physicalSize = const Size(600, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final products = ProductDao(db);
      final orders = OrderDao(db);
      final fixtures = [
        ('A', 80, 8, null, '80箱 · 2板', '40箱/板 · 8箱/层'),
        ('B', 7, 8, null, '7箱', '40箱/板 · 8箱/层'),
        ('C', 57, null, null, '57箱 · 1板+17箱', '40箱/板 · 每层箱数未设置'),
        ('D', 57, 8, 4, '57箱 · 1板+17箱', '40箱/板 · 4箱/层'),
        ('E', 30, null, null, '30箱', '70箱/板 · 每层箱数未设置'),
        ('F', 10, null, null, '10箱', '70箱/板 · 每层箱数未设置'),
        ('G', 1, null, null, '1箱', '70箱/板 · 每层箱数未设置'),
      ];
      for (final fixture in fixtures) {
        final product = await products.createProduct(
            code: fixture.$1,
            name: '规格',
            boxesPerBoard: ['E', 'F', 'G'].contains(fixture.$1) ? 70 : 40,
            piecesPerBox: 12,
            boxesPerLayer: Value(fixture.$3));
        final batch = await products.createBatch(
            productId: product,
            actualBatch: 'B',
            boxesPerLayer: Value(fixture.$3),
            dateBatch: '2026.12.26',
            initialBoxes: 100);
        if (fixture.$4 != null) {
          await (db.update(db.batches)..where((b) => b.id.equals(batch)))
              .write(BatchesCompanion(boxesPerLayer: Value(fixture.$4)));
        }
        final order = await orders.createOrder(
            waybillNo: fixture.$1,
            merchantName: '规格商家',
            orderDate: DateTime(2026, 12, 26));
        await orders.addOrderItem(
            orderId: order,
            productId: product,
            batchId: batch,
            boxes: fixture.$2,
            boxesPerBoard: 40,
            piecesPerBox: 12);
        if (picked) {
          final item = await (db.select(db.orderItems)
                ..where((i) => i.orderId.equals(order)))
              .getSingle();
          await orders.updateOrderItemPicked(itemId: item.id, isPicked: true);
        }
      }
      await tester.pumpWidget(MaterialApp(
          home: OrderListScreen(
              database: db, searchPreferenceStore: _Preferences())));
      await tester.pumpAndSettle();
      for (final fixture in fixtures) {
        final row = richContaining('${fixture.$1} · B · 2026.12.26');
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        final text = tester.widget<RichText>(row).text.toPlainText();
        expect(text, contains(fixture.$5));
        expect(text, isNot(contains('箱/层')));
        expect(text, isNot(contains('箱/板')));
        expect(text, isNot(contains('层）')));
        expect(text, isNot(contains('7箱 · 7箱')));
        expect(text, isNot(contains('30箱 · 30箱')));
        await tester.tap(row);
        await tester.pumpAndSettle();
        final sheet = find.byKey(const Key('restockWaybillSheet'));
        expect(
            find.descendant(
                of: sheet, matching: find.textContaining(fixture.$6)),
            findsNothing);
        if (fixture.$1 == 'D') {
          expect(
              find.descendant(
                  of: sheet, matching: find.textContaining('17箱（4层+1箱）')),
              findsOneWidget);
        }
        if (fixture.$1 == 'B') {
          expect(
              find.descendant(
                  of: sheet, matching: find.textContaining('7箱 · 7箱')),
              findsNothing);
        }
        Navigator.of(tester.element(sheet)).pop();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
  for (final picked in [false, true]) {
    testWidgets('layers belong to individual merchants picked=$picked',
        (tester) async {
      tester.view.physicalSize = const Size(360, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final products = ProductDao(db);
      final orders = OrderDao(db);
      final product = await products.createProduct(
          code: '72068',
          name: '分商家',
          boxesPerBoard: 40,
          piecesPerBox: 12,
          boxesPerLayer: const Value(8));
      final batch = await products.createBatch(
          productId: product,
          actualBatch: 'M',
          boxesPerLayer: const Value(8),
          dateBatch: '2026.12.26',
          initialBoxes: 100);
      for (final entry in [('甲商家', 17), ('乙商家', 40)]) {
        final order = await orders.createOrder(
            waybillNo: entry.$1,
            merchantName: entry.$1,
            orderDate: DateTime(2026, 12, 26));
        await orders.addOrderItem(
            orderId: order,
            productId: product,
            batchId: batch,
            boxes: entry.$2,
            boxesPerBoard: 40,
            piecesPerBox: 12);
        if (picked) {
          final item = await (db.select(db.orderItems)
                ..where((i) => i.orderId.equals(order)))
              .getSingle();
          await orders.updateOrderItemPicked(itemId: item.id, isPicked: true);
        }
      }
      await tester.pumpWidget(MaterialApp(
          home: OrderListScreen(
              database: db, searchPreferenceStore: _Preferences())));
      await tester.pumpAndSettle();
      final summary = richContaining('72068 · M · 2026.12.26');
      final text = tester.widget<RichText>(summary).text.toPlainText();
      expect(text, endsWith('57箱 · 1板+17箱'));
      expect(text, isNot(contains('层')));
      await tester.ensureVisible(summary);
      await tester.tap(summary);
      await tester.pumpAndSettle();
      final sheet = find.byKey(const Key('restockWaybillSheet'));
      expect(find.descendant(of: sheet, matching: find.text('合计 57箱')),
          findsOneWidget);
      expect(
          find.descendant(of: sheet, matching: find.text('17箱 · 17箱（2层+1箱）')),
          findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('40箱 · 1板')),
          findsOneWidget);
      expect(
          find.descendant(of: sheet, matching: find.textContaining('57箱 · 1板')),
          findsNothing);
      expect(tester.takeException(), isNull);
      expect(await db.select(db.stockMovements).get(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
  for (final picked in [false, true]) {
    for (final width in [360.0, 600.0]) {
      for (final scale in [1.0, 1.5]) {
        testWidgets(
            'mobile picking layers picked=$picked width=$width scale=$scale',
            (tester) async {
          tester.view.physicalSize = Size(width, 1400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final products = ProductDao(db);
          final product = await products.createProduct(
              code: '72067',
              name: '层规格测试',
              boxesPerBoard: 40,
              piecesPerBox: 12,
              boxesPerLayer: const Value(8));
          final batch = await products.createBatch(
              productId: product,
              actualBatch: 'LAYER-A',
              boxesPerLayer: const Value(8),
              dateBatch: '2026.12.26',
              initialBoxes: 100);
          final orders = OrderDao(db);
          final order = await orders.createOrder(
              waybillNo: 'L1',
              merchantName: '层数商家',
              orderDate: DateTime(2026, 12, 26));
          await orders.addOrderItem(
              orderId: order,
              productId: product,
              batchId: batch,
              boxes: 57,
              boxesPerBoard: 40,
              piecesPerBox: 12);
          final item = await db.select(db.orderItems).getSingle();
          if (picked) {
            await orders.updateOrderItemPicked(itemId: item.id, isPicked: true);
          }
          final before = await db.select(db.orderItems).getSingle();
          final beforeBatch = await db.select(db.batches).getSingle();
          await tester.pumpWidget(MaterialApp(
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: OrderListScreen(
                database: db, searchPreferenceStore: _Preferences()),
          ));
          await tester.pumpAndSettle();
          expect(find.text(picked ? '已拣货汇总（按产品/批号/日期）' : '备货汇总（按产品/批号/日期）'),
              findsOneWidget);
          final summary = richContaining('72067 · LAYER-A · 2026.12.26');
          expect(summary, findsOneWidget);
          final text = tester.widget<RichText>(summary).text.toPlainText();
          expect(text, contains('57箱 · 1板+17箱'));
          expect(text, isNot(contains('层')));
          expect(text, isNot(contains('箱/板')));
          await tester.ensureVisible(summary);
          await tester.pumpAndSettle();
          await tester.tap(summary);
          await tester.pumpAndSettle();
          final sheet = find.byKey(const Key('restockWaybillSheet'));
          expect(sheet, findsOneWidget);
          expect(
              find.descendant(of: sheet, matching: find.textContaining('箱/板')),
              findsNothing);
          expect(
              find.descendant(of: sheet, matching: find.textContaining('箱/层')),
              findsNothing);
          expect(
              find.descendant(
                  of: sheet, matching: find.textContaining('每层箱数未设置')),
              findsNothing);
          expect(
              find.descendant(
                  of: sheet, matching: find.textContaining('1板 · 17箱（2层+1箱）')),
              findsOneWidget);
          expect(
              find.descendant(
                  of: sheet, matching: find.textContaining('40箱/板 · 8箱/层')),
              findsNothing);
          expect(tester.takeException(), isNull);
          expect(await db.select(db.orderItems).getSingle(), before);
          expect(await db.select(db.batches).getSingle(), beforeBatch);
          expect(await db.select(db.stockMovements).get(), isEmpty);
          // ignore: avoid_print
          print(
              'MOBILE_PICKING picked=$picked width=$width scale=$scale 57箱=1板+17箱(2层+1箱) layers=8 stock=unchanged');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        });
      }
    }
  }
}
