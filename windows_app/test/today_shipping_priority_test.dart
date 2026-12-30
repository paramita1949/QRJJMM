// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/orders/order_completion_service.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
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
      for (final sort in DesktopOrderSort.values) {
        expect(
            (await DesktopData(db).watchOrders(sort: sort, limit: 1).first)
                .single
                .id,
            urgent);
      }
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
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('desktop card and headers $width/$scale', (t) async {
        await t.binding.setSurfaceSize(Size(width, 768));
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
        final p = await db.into(db.products).insert(ProductsCompanion.insert(
            code: '20148', name: '产品', boxesPerBoard: 70, piecesPerBox: 30));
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
        Widget app() => captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            debugShowCheckedModeBanner: false,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: DesktopOrderWorkbench(
                    database: db, onNewOrder: () {}, onOpenOrderList: () {}))));
        await t.pumpWidget(app());
        await t.pumpAndSettle();
        await dao.setUrgent(urgent, true);
        await t.pumpAndSettle();
        final card = find.byKey(ValueKey('desktop-order-$urgent'));
        final material = t.widget<Material>(
            find.ancestor(of: card, matching: find.byType(Material)).first);
        expect((material.shape! as RoundedRectangleBorder).side.width, 2);
        expect(find.descendant(of: card, matching: find.text('今日出货')),
            findsOneWidget);
        final normalCard = find.byKey(ValueKey('desktop-order-$normal'));
        if (normalCard.evaluate().isNotEmpty) {
          expect(t.getRect(card).top, lessThan(t.getRect(normalCard).top));
        }
        if (width == 1440 && scale == 1) {
          await captureDesktopUi(t, 'today-shipping-card');
        }
        final service = OrderCompletionService(db);
        await service.updateStatus(orderId: urgent, target: OrderStatus.picked);
        await t.pumpAndSettle();
        expect(find.descendant(of: card, matching: find.text('今日出货')),
            findsOneWidget);
        await service.complete(urgent);
        await t.pumpAndSettle();
        expect(find.descendant(of: card, matching: find.text('今日出货')),
            findsNothing);
        if (card.evaluate().isNotEmpty) {
          final shape = t
              .widget<Material>(find
                  .ancestor(of: card, matching: find.byType(Material))
                  .first)
              .shape! as RoundedRectangleBorder;
          expect(shape.side.color,
              isNot(Theme.of(t.element(card)).colorScheme.error));
        }
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        final detail = await dao.orderDetail(urgent);
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            debugShowCheckedModeBanner: false,
            home: Scaffold(
                body: DesktopLineTable(
                    detail: detail,
                    database: db,
                    selectedBatch: null,
                    busy: false,
                    onSelect: (_) {},
                    onPicked: (_, __) {},
                    onEdit: (_) {})))));
        await t.pumpAndSettle();
        final order = [7, 0, 2, 3, 5, 4, 6, 8];
        for (var i = 1; i < order.length; i++) {
          final a = t.getRect(
                  find.byKey(ValueKey('order-line-header-${order[i - 1]}'))),
              b = t.getRect(
                  find.byKey(ValueKey('order-line-header-${order[i]}')));
          expect(b.left, closeTo(a.right, .1));
        }
        final item = detail.lines.single.item.id;
        for (final col in order) {
          expect(
              t
                  .getRect(find.byKey(ValueKey('order-line-cell-$col-$item')))
                  .left,
              closeTo(
                  t
                      .getRect(find.byKey(ValueKey('order-line-header-$col')))
                      .left,
                  .1));
        }
        if (width == 1440 && scale == 1) {
          await captureDesktopUi(t, 'today-shipping-headers');
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        print(['TODAY_CARD', width, scale, 'all-border2', 'headers', order]);
      });
    }
  }
}
