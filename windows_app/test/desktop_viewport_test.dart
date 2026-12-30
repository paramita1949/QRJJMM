import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';

void main() {
  testWidgets(
      'desktop inventory has one vertical row viewport and physical totals',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'INVENTORY', name: '库存产品', boxesPerBoard: 40, piecesPerBox: 12));
    for (var i = 0; i < 30; i++) {
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'BATCH-$i',
          dateBatch: '261218',
          initialBoxes: 100,
          boxesPerBoard: 40));
    }
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: DesktopInventory(database: db))));
    await t.pumpAndSettle();
    final rows = t
        .stateList<ScrollableState>(find.byType(Scrollable))
        .where((s) => s.position.axis == Axis.vertical)
        .toList();
    expect(rows.length, 1);
    expect(rows.single.position.viewportDimension, greaterThan(600));
    expect(find.text('总库存 36000 件'), findsOneWidget);
    final header = t.getRect(find.text('库存明细'));
    await t.drag(find.byKey(const ValueKey('desktop-inventory-rows')),
        const Offset(0, -400));
    await t.pumpAndSettle();
    expect(t.getRect(find.text('库存明细')), header);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });

  for (final size in [
    const Size(1440, 900),
    const Size(1280, 800),
    const Size(1920, 1080)
  ]) {
    testWidgets(
        'desktop fills viewport with only detail rows scrolling ${size.width}',
        (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: 'VIEWPORT',
          name: '桌面长商品名称用于验证表格自动分配宽度',
          boxesPerBoard: 40,
          piecesPerBox: 12));
      final o = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'VIEWPORT-ORDER',
          merchantName: '桌面商家',
          orderDate: DateTime(2026, 12, 18)));
      for (var i = 0; i < 25; i++) {
        final b = await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: p,
            actualBatch: 'VIEW-$i',
            dateBatch: '261218',
            initialBoxes: 100,
            boxesPerBoard: 40));
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: o,
            productId: p,
            batchId: b,
            boxes: 2,
            boxesPerBoard: 40,
            piecesPerBox: 12));
      }
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: DesktopOrderDetail(
                  database: db, orderId: o, onFinished: (_) {}))));
      await t.pumpAndSettle();
      final scrolls = t
          .stateList<ScrollableState>(find.descendant(
              of: find.byType(DesktopOrderDetail),
              matching: find.byType(Scrollable)))
          .toList();
      final horizontal =
              scrolls.where((s) => s.position.axis == Axis.horizontal).toList(),
          vertical =
              scrolls.where((s) => s.position.axis == Axis.vertical).toList();
      debugPrint(
          'VIEWPORT ${size.width}: horizontal=${horizontal.length} vertical=${vertical.length}');
      expect(horizontal, hasLength(1));
      expect(find.byKey(const ValueKey('desktop-line-horizontal')),
          findsOneWidget);
      expect(horizontal.single.position.viewportDimension,
          lessThanOrEqualTo(size.width));
      // Rows and the stock sidebar own separate scroll positions.
      expect(vertical, hasLength(2));
      final rowScroll = t.state<ScrollableState>(find.descendant(
          of: find.byKey(const ValueKey('desktop-detail-rows')),
          matching: find.byType(Scrollable)));
      final stockScroll = t.state<ScrollableState>(find.descendant(
          of: find.byKey(const ValueKey('desktop-stock-panel')),
          matching: find.byType(Scrollable)));
      expect(rowScroll.position.axis, Axis.vertical);
      expect(stockScroll.position.axis, Axis.vertical);
      expect(rowScroll, isNot(same(stockScroll)));
      // The content-bounded order card is intentionally narrower now.
      // Preserve at least three readable rows, not the old full-width height.
      expect(rowScroll.position.viewportDimension, greaterThan(3 * 64));
      expect(
          t
              .getSize(
                  find.byKey(const ValueKey('desktop-order-primary-panel')))
              .width,
          lessThanOrEqualTo(840));
      final header =
              t.getRect(find.byKey(const ValueKey('desktop-merchant-title'))),
          footer = t.getRect(find.text('合计'));
      final stockOffset = stockScroll.position.pixels;
      await t.drag(find.byKey(const ValueKey('desktop-detail-rows')),
          const Offset(0, -400));
      await t.pumpAndSettle();
      expect(rowScroll.position.pixels, greaterThan(0));
      expect(stockScroll.position.pixels, stockOffset);
      expect(t.getRect(find.byKey(const ValueKey('desktop-merchant-title'))),
          header);
      expect(t.getRect(find.text('合计')), footer);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await db.close();
    });
  }
}
