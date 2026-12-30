// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('monthly component and same-input outbound row transaction',
      (t) async {
    final title = desktopWidgetTitles['monthly-report'];
    print('MONTHLY_AVAILABLE=${title != null}');
    expect(title, '出库月报');
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '72067', name: '花露水', boxesPerBoard: 40, piecesPerBox: 24));
    final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'XXX',
        dateBatch: '2027.7.1',
        initialBoxes: 100,
        boxesPerBoard: 40));
    final second = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'XXX',
        dateBatch: '2027.7.2',
        initialBoxes: 100,
        boxesPerBoard: 40));
    final orders = <int>[];
    for (final spec in [('商家甲', 'WB-A', 24, 24), ('商家乙', 'WB-B', 8, 12)]) {
      final order = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: spec.$2,
          merchantName: spec.$1,
          orderDate: DateTime(2026, 6, 20),
          status: const Value(OrderStatus.done)));
      orders.add(order);
      await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
          orderId: order,
          productId: product,
          batchId: batch,
          boxes: spec.$3,
          boxesPerBoard: 40,
          piecesPerBox: spec.$4));
    }
    for (final row in [
      (batch, orders[0], 1, 12),
      (batch, orders[1], 1, 8),
      (batch, orders[0], 2, 10),
      (batch, orders[0], 31, 2),
      (second, orders[0], 1, 3)
    ]) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: row.$1,
          orderId: Value(row.$2),
          type: StockMovementType.orderOut,
          boxes: row.$4,
          movementDate: DateTime(2026, 7, row.$3, 14)));
    }
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: batch,
        orderId: Value(orders.first),
        type: StockMovementType.orderOut,
        boxes: 99,
        movementDate: DateTime(2026, 8, 1)));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: batch,
        type: StockMovementType.transferOut,
        boxes: 99,
        movementDate: DateTime(2026, 7, 1)));
    final store = MemoryDesktopStore();
    store.documents['workspace'] = jsonEncode({
      'schemaVersion': 2,
      'preset': 'c',
      'canvasWidths': {'c': 1440},
      'layouts': {
        'c': [
          {
            'id': 'monthly',
            'type': 'monthly-report',
            'rect': {'x': 24, 'y': 24, 'w': 1120, 'h': 720}
          }
        ]
      }
    });
    final workspace = await DesktopWorkspace.load(store: store);
    final saved = jsonEncode(workspace.savedDocument);
    final task = DesktopTaskContext()
      ..overviewDateRange =
          DateTimeRange(start: DateTime(2026, 7, 1), end: DateTime(2026, 7, 1));
    final opened = <String>[];
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      workspace.dispose();
      await db.close();
    });
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopDashboard(
                database: db,
                workspace: workspace,
                taskContext: task,
                onOpenModule: opened.add,
                onNewOrder: () {})))));
    await t.pumpAndSettle();
    expect(find.byTooltip('35 箱 / 744 件'), findsWidgets);
    expect(find.byKey(ValueKey('monthly-identity-$batch')), findsOneWidget);
    expect(find.byKey(ValueKey('monthly-identity-$second')), findsOneWidget);
    final first = find.byKey(const ValueKey('monthly-day-1'));
    final next = find.byKey(const ValueKey('monthly-day-2'));
    expect(t.getTopLeft(next).dx, greaterThan(t.getTopLeft(first).dx));
    expect(t.getTopLeft(next).dy, t.getTopLeft(first).dy);
    print('MONTHLY_TOTAL=35 boxes/744 pieces;DAYS=31;ROWS=2;HORIZONTAL=true');
    await captureDesktopUi(t, 'monthly-collapsed');
    await t.tap(find.byKey(ValueKey('monthly-identity-$batch')));
    await t.pumpAndSettle();
    final details = find.byKey(ValueKey('monthly-details-$batch'));
    expect(details, findsOneWidget);
    expect(find.descendant(of: details, matching: find.text('WB-A')),
        findsNWidgets(3));
    expect(find.descendant(of: details, matching: find.text('WB-B')),
        findsOneWidget);
    print(
        'ROW_EXPANDED=4 source rows;MERCHANTS=2;SOURCE_TOTAL=32 boxes/672 pieces');
    await captureDesktopUi(t, 'monthly-expanded');
    await t.tap(find.byKey(ValueKey('monthly-identity-$batch')));
    await t.pumpAndSettle();
    expect(details, findsNothing);
    await t.tap(find.byKey(ValueKey('monthly-cell-$batch-1')));
    await t.pumpAndSettle();
    expect(find.descendant(of: details, matching: find.text('WB-A')),
        findsOneWidget);
    expect(find.descendant(of: details, matching: find.text('WB-B')),
        findsOneWidget);
    expect(find.descendant(of: details, matching: find.text('20 箱 / 384 件')),
        findsOneWidget);
    print('DAY_EXPANDED=2 source rows;TOTAL=20 boxes/384 pieces');
    await t.tap(find.descendant(of: details, matching: find.text('WB-B')));
    await t.pumpAndSettle();
    expect(opened, isEmpty);
    expect(task.selectedOrderId, orders[1]);
    expect(find.byKey(const ValueKey('monthly-order-back')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('monthly-order-back')));
    await t.pumpAndSettle();
    expect(find.descendant(of: details, matching: find.text('WB-B')),
        findsOneWidget);
    expect(find.text('2026年 7月'), findsOneWidget);
    expect(jsonEncode(workspace.savedDocument), saved);
    expect(t.takeException(), isNull);
    print('OPEN_ORDER=true;SAVED_LAYOUT_UNCHANGED=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
