// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/data/daos/stock_dao.dart';
import 'package:qrscan_flutter/features/orders/order_completion_service.dart';
import 'package:qrscan_flutter/features/orders/order_list_screen.dart';
import 'mobile_order_progress_test.dart' as fixture;
import 'mobile_order_progress_matrix_test.dart' as preview;

void main() {
  setUpAll(() async {
    if (preview.captureDir != null) {
      await (FontLoader('ProgressChinese')
            ..addFont(File('C:/Windows/Fonts/msyh.ttc')
                .readAsBytes()
                .then(ByteData.sublistView)))
          .load();
    }
  });
  test('today shipping priority clears only after successful outbound',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      final dao = OrderDao(db), service = OrderCompletionService(db);
      final normal = await dao.createOrder(
          waybillNo: 'NORMAL',
          merchantName: '普通门店',
          orderDate: DateTime(2026, 12, 30));
      final urgent = await dao.createOrder(
          waybillNo: 'SHIP',
          merchantName: '今日门店',
          orderDate: DateTime(2026, 12, 1));
      await (db.update(db.orders)..where((o) => o.id.equals(normal)))
          .write(OrdersCompanion(createdAt: Value(DateTime(2026, 12, 30))));
      await (db.update(db.orders)..where((o) => o.id.equals(urgent)))
          .write(OrdersCompanion(createdAt: Value(DateTime(2026, 12, 1))));
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: '20148', name: '产品', piecesPerBox: 30, boxesPerBoard: 70));
      final b = await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'B',
          dateBatch: '2029.9.25',
          initialBoxes: 100,
          boxesPerBoard: 70));
      await dao.addOrderItem(
          orderId: urgent,
          productId: p,
          batchId: b,
          boxes: 20,
          boxesPerBoard: 70,
          piecesPerBox: 30);
      await dao.setUrgent(urgent, true);
      await (db.update(db.orderItems)..where((i) => i.orderId.equals(urgent)))
          .write(const OrderItemsCompanion(isException: Value(true)));
      final exception = (await dao.orderSummariesPage(
          exceptionOnly: true, urgentOnly: true, offset: 0, limit: 1));
      expect(exception.total, 1);
      expect(exception.orders.single.id, urgent);
      final order1 =
          (await dao.orderSummariesPage(offset: 0, limit: 1)).orders.single;
      expect(order1.id, urgent,
          reason: 'today shipping before date/status and before pagination');

      await service.updateStatus(orderId: urgent, target: OrderStatus.picked);
      expect((await dao.orderDetail(urgent)).order.isUrgent, isTrue);
      expect(await StockDao(db).currentBoxesForBatch(b), 100);
      await (db.update(db.batches)..where((r) => r.id.equals(b)))
          .write(const BatchesCompanion(frozenBoxes: Value(100)));
      await expectLater(
          service.complete(urgent), throwsA(isA<InsufficientStockException>()));
      expect((await dao.orderDetail(urgent)).order.isUrgent, isTrue);
      expect((await dao.orderDetail(urgent)).order.status, OrderStatus.picked);
      expect(await db.select(db.stockMovements).get(), isEmpty);
      await (db.update(db.batches)..where((r) => r.id.equals(b)))
          .write(const BatchesCompanion(frozenBoxes: Value(0)));
      await service.complete(urgent);
      expect((await dao.orderDetail(urgent)).order.isUrgent, isFalse);
      expect((await dao.orderDetail(urgent)).order.status, OrderStatus.done);
      expect(await StockDao(db).currentBoxesForBatch(b), 80);
      expect(
          (await dao.orderSummariesPage(offset: 0, limit: 1)).orders.single.id,
          normal);
      await service.updateStatus(orderId: urgent, target: OrderStatus.pending);
      expect((await dao.orderDetail(urgent)).order.isUrgent, isFalse);
      expect(await StockDao(db).currentBoxesForBatch(b), 100);
      expect(
          (await dao.orderSummariesPage(offset: 0, limit: 1)).orders.single.id,
          normal);
      await dao.setUrgent(urgent, true);
      await dao.setUrgent(urgent, false);
      expect(
          (await dao.orderSummariesPage(offset: 0, limit: 1)).orders.single.id,
          normal);
      await dao.setStatus(urgent, OrderStatus.done);
      await dao.setUrgent(urgent, true);
      expect((await dao.orderDetail(urgent)).order.isUrgent, isFalse,
          reason: 'completed order cannot start shipping priority');
      print(
          'TODAY_SHIP priority-before-page picked-kept failed-outbound-kept done-cleared undo-not-reactivate stock100->80->100');
    } finally {
      await db.close();
    }
  });
  for (final width in [360.0, 390.0, 600.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('mobile card today shipping outline $width/$scale',
          (t) async {
        await t.binding.setSurfaceSize(Size(width, 1200));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final dao = OrderDao(db);
        final normal = await dao.createOrder(
            waybillNo: 'NORMAL',
            merchantName: '普通门店',
            orderDate: DateTime(2026, 12, 30));
        final urgent = await dao.createOrder(
            waybillNo: 'SHIP',
            merchantName: '今日门店',
            orderDate: DateTime(2026, 12, 1));
        await dao.setUrgent(urgent, true);
        await t.pumpWidget(RepaintBoundary(
            key: preview.captureKey,
            child: fixture.mobileApp(
                Theme(
                    data: ThemeData(fontFamily: 'ProgressChinese'),
                    child: OrderListScreen(
                        database: db,
                        searchPreferenceStore: fixture.Preferences())),
                scale: scale)));
        await t.pumpAndSettle();
        final card = find.byKey(ValueKey('mobile-order-card-$urgent'));
        expect(card, findsOneWidget);
        final decoration =
            t.widget<Container>(card).decoration! as BoxDecoration;
        expect((decoration.border! as Border).top.width, 2);
        expect(find.descendant(of: card, matching: find.text('今日出货')),
            findsOneWidget);
        expect(
            t.getRect(card).top,
            lessThan(t
                .getRect(find.byKey(ValueKey('mobile-order-card-$normal')))
                .top));
        if (width == 390 && scale == 1) {
          await preview.capture(t, 'mobile-today-shipping');
        }
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        await OrderCompletionService(db).complete(urgent);
        await t.pumpWidget(RepaintBoundary(
            key: preview.captureKey,
            child: fixture.mobileApp(
                Theme(
                    data: ThemeData(fontFamily: 'ProgressChinese'),
                    child: OrderListScreen(
                        database: db,
                        dateRange: DateTimeRange(
                            start: DateTime(2026, 12, 1),
                            end: DateTime(2026, 12, 30)),
                        searchPreferenceStore: fixture.Preferences())),
                scale: scale)));
        await t.pumpAndSettle();
        final finished = t
            .widget<Container>(
                find.byKey(ValueKey('mobile-order-card-$urgent')))
            .decoration! as BoxDecoration;
        expect((finished.border! as Border).top.color, Colors.transparent);
        expect(
            find.descendant(
                of: find.byKey(ValueKey('mobile-order-card-$urgent')),
                matching: find.text('今日出货')),
            findsNothing);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        print(['MOBILE_TODAY_CARD', width, scale, 'fullBorder2']);
      });
    }
  }
}
