// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('headers long press without drag icons and daily movement groups',
      (t) async {
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '19723',
        name: '195ml上海花露水',
        boxesPerBoard: 40,
        piecesPerBox: 30));
    final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'FAIAAEZ',
        dateBatch: '2029.1.8',
        initialBoxes: 500,
        boxesPerBoard: 40));
    for (var i = 0; i < 3; i++) {
      final order = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: '173028${i + 1}',
          merchantName: i == 0 ? '蒙沙商贸' : '家源商贸长中文名称门店',
          orderDate: DateTime(2026, 6, i < 2 ? 21 : 22)));
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch,
          orderId: Value(order),
          type: StockMovementType.orderOut,
          boxes: [5, 150, 10][i],
          movementDate: DateTime(2026, 6, i < 2 ? 21 : 22, 9 + i)));
    }
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: batch,
        type: StockMovementType.inAdjust,
        boxes: 20,
        movementDate: DateTime(2026, 6, 21, 13)));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(body: DesktopInventory(database: db)))));
    await t.pumpAndSettle();
    final initial = find.byKey(const ValueKey('inventory-cell-initial-1'));
    expect(find.descendant(of: initial, matching: find.text('500')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('inventory-cell-physical-1')),
            matching: find.text('355')),
        findsOneWidget);
    expect(find.byIcon(Icons.drag_indicator), findsNothing);
    final first = t
        .getRect(find.byKey(const ValueKey('inventory-header-piecesPerBox')))
        .left;
    final second = t
        .getRect(find.byKey(const ValueKey('inventory-header-boxesPerBoard')))
        .left;
    final remark =
        t.getRect(find.byKey(const ValueKey('inventory-header-remark'))).left;
    final location =
        t.getRect(find.byKey(const ValueKey('inventory-header-location'))).left;
    expect(first, greaterThan(location));
    expect(second, greaterThan(first));
    expect(remark, greaterThan(second));
    final from = t.getCenter(find.byKey(const ValueKey('inventory-sort-code')));
    final to = t.getCenter(find.byKey(const ValueKey('inventory-header-date')));
    final gesture = await t.startGesture(from);
    await t.pump(const Duration(milliseconds: 650));
    await gesture.moveTo(to);
    await t.pump();
    await gesture.up();
    await t.pumpAndSettle();
    expect(
        t.getRect(find.byKey(const ValueKey('inventory-header-code'))).left,
        greaterThan(t
            .getRect(find.byKey(const ValueKey('inventory-header-name')))
            .left));
    await t.tapAt(
        t.getRect(find.byKey(ValueKey('desktop-inventory-$batch'))).topLeft +
            const Offset(20, 20));
    await t.pumpAndSettle();
    expect(find.byKey(const PageStorageKey('inventory-day-2026-06-21')),
        findsOneWidget);
    expect(find.text('出库 155 箱 · 入库 20 箱 · 3 笔'), findsOneWidget);
    final total = find.text('累计出库 165 箱');
    expect(total, findsOneWidget);
    expect(find.text('累计入库 20 箱'), findsOneWidget);
    final heading = t.getRect(find.text('历史库存 / 订单流水'));
    expect(t.getRect(total).left, closeTo(heading.left, .1));
    expect(t.getRect(total).top, greaterThanOrEqualTo(heading.bottom));
    expect(t.getRect(total).bottom,
        lessThan(t.getRect(find.text('2026-06-22')).top));
    expect(find.text('1730281 · 蒙沙商贸'), findsNothing);
    final day = find.byKey(const PageStorageKey('inventory-day-2026-06-21'));
    await t.ensureVisible(day);
    await t.tap(find.text('2026-06-21'));
    await t.pumpAndSettle();
    expect(find.text('1730281 · 蒙沙商贸'), findsOneWidget);
    expect(total, findsOneWidget);
    final qty = find.byKey(const ValueKey('inventory-movement-boxes-2'));
    final text = t.widget<Text>(qty);
    expect(text.maxLines, 1);
    expect(text.softWrap, false);
    expect(text.data, '150 箱');
    expect(find.text('20 箱'), findsOneWidget);
    await captureDesktopUi(t, 'inventory-daily-group-expanded');
    await t.tap(find.text('2026-06-21'));
    await t.pumpAndSettle();
    expect(find.text('1730281 · 蒙沙商贸'), findsNothing);
    print(
        'INVENTORY_HISTORY initialBoxes=500 physicalAfterMovements=355 longPressNoDragIcon=true groupedDay=3 outbound=155 inbound=20 collapsedExpanded=true boxesNoWrap=true parametersBeforeRemark=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
}
