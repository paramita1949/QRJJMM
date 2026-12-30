// ignore_for_file: avoid_print
import 'package:drift/drift.dart' hide isNull, isNotNull, Column;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_preview.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_components.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';

void main() {
  test('historical overview inventory uses selected end, not machine today',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'FG-1707253', name: '成品', piecesPerBox: 10, boxesPerBoard: 50));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'B01',
        dateBatch: '2026.07.03',
        initialBoxes: 100,
        boxesPerBoard: 50,
        createdAt: Value(DateTime(2026, 7, 1))));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: b,
        movementDate: DateTime(2026, 7, 3, 23, 59),
        type: StockMovementType.orderOut,
        boxes: 5));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: b,
        movementDate: DateTime(2026, 7, 4),
        type: StockMovementType.orderOut,
        boxes: 95));
    final o = await DesktopData(db).overview(
        now: DateTime(2026, 12, 19),
        range: DateTimeRange(
            start: DateTime(2026, 7, 3), end: DateTime(2026, 7, 3)));
    print(
        'HISTORICAL_INVENTORY=${o.inventoryPieces};CHANGE=${o.inventoryChange}');
    expect(o.inventoryPieces, 950);
    expect(o.inventoryChange, -50);
  });

  test('default overview has separate inventory pending and picked cards', () {
    final types =
        DesktopWorkspace.defaults(DesktopPreset.c).map((c) => c.type).toList();
    print('DEFAULT_COMPONENTS=$types');
    expect(
        types, containsAll(['inventory', 'pending-orders', 'picked-orders']));
    expect(types, isNot(contains('summary')));
    expect(desktopWidgetTitles['inventory'], '实时库存');
    expect(desktopWidgetTitles['base'], '入库详情');
  });

  testWidgets('order preview shows multiple matching orders', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(db.close);
    });
    for (final no in ['1707253', '1707254']) {
      await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: no,
          merchantName: '仓库客户',
          orderDate: DateTime(2026, 7, 3),
          createdAt: Value(DateTime(2026, 7, 3))));
    }
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 520,
                height: 300,
                child: DesktopOrderPreview(
                    database: db,
                    onOpen: () {},
                    range: DateTimeRange(
                        start: DateTime(2026, 7, 3),
                        end: DateTime(2026, 7, 3)))))));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pumpAndSettle();
    print(
        'ORDER_PREVIEW_VISIBLE=${find.text('1707253').evaluate().length}+${find.text('1707254').evaluate().length}');
    expect(find.text('1707253'), findsOneWidget);
    expect(find.text('1707254'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('remainder and board quantities are readable business priorities',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: Column(children: [
      DesktopStockRemainder(actual: 125, reserved: 75, boxesPerBoard: 50),
      DesktopBoxQuantity(boxes: 125, boxesPerBoard: 50),
    ]))));
    final remainder = tester.widget<Text>(find.textContaining('扣预占后'));
    print(
        'REMAINDER_FONT=${remainder.style?.fontSize};BOARD_VISIBLE=${find.text('2板+25箱').evaluate().length}');
    expect(remainder.style!.fontSize, greaterThanOrEqualTo(18));
    final board = tester.widget<Text>(find.text('2板+25箱').last);
    expect(board.style!.fontSize, greaterThanOrEqualTo(18));
  });

  testWidgets('editing does not shrink or move the visible canvas',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final w = DesktopWorkspace();
    addTearDown(w.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopCanvas(
                workspace: w,
                compactCards: true,
                componentBuilder: (_) => const Text('内容')))));
    final card = find.byKey(const ValueKey('canvas-card-order-workbench'));
    final before = tester.getRect(card);
    w.beginEdit();
    await tester.pumpAndSettle();
    final after = tester.getRect(card);
    print('EDIT_RECT_BEFORE=$before;AFTER=$after');
    expect(after, before);
  });
}
