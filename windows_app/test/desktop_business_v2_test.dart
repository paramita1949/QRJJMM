import 'desktop_navigation_helper.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  test('strict custom dates normalize civil dates not date batch codes', () {
    expect(parseDesktopDate('2026-02-30'), null);
    expect(parseDesktopDate('261218'), null);
    expect(parseDesktopDate('2028-02-29'), DateTime(2028, 2, 29));
    expect(parseDesktopDate('2026/12/31'), DateTime(2026, 12, 31));
  });
  testWidgets('date range draft cross year invalid cancel and apply',
      (t) async {
    final initial = DateTimeRange(
        start: DateTime(2026, 12, 18), end: DateTime(2026, 12, 18));
    DateTimeRange? applied = initial;
    var changes = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 384,
                child: DesktopDatePanel(
                    value: initial,
                    onApply: (r) {
                      applied = r;
                      changes++;
                    })))));
    await t.enterText(
        find.byKey(const ValueKey('desktop-date-start')), '2026-12-31');
    await t.enterText(
        find.byKey(const ValueKey('desktop-date-end')), '2026-12-01');
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pump();
    expect(changes, 0);
    expect(find.text('开始日期不能晚于结束日期'), findsOneWidget);
    await t.enterText(
        find.byKey(const ValueKey('desktop-date-end')), '2027-01-01');
    expect(applied, initial);
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    expect(applied!.start, DateTime(2026, 12, 31));
    expect(applied!.end, DateTime(2027, 1, 1));
    await t.tap(find.text('取消'));
    await t.pump();
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('desktop-date-start')))
            .controller!
            .text,
        '2026-12-18');
    expect(changes, 1);
    expect(t.takeException(), null);
  });
  testWidgets('anchored desktop range applies closes without mobile route',
      (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    DateTimeRange? range;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopDateControl(
                compact: false, value: null, onChanged: (r) => range = r))));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(DesktopDatePanel), findsOneWidget);
    await t.tap(find.text('近7天'));
    await t.tap(find.text('应用'));
    await t.pumpAndSettle();
    expect(range!.duration.inDays, 6);
    expect(find.byType(DesktopDatePanel), findsOneWidget);
    expect(t.takeException(), null);
  });
  late AppDatabase db;
  late int batch, order;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P-CUSTOM', name: '六神测试品', piecesPerBox: 12, boxesPerBoard: 40));
    batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: '批号甲',
        dateBatch: '261231',
        initialBoxes: 100,
        boxesPerBoard: 40,
        location: const Value('北区货架'),
        remark: const Value('原资料备注')));
    order = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'WB-EXACT',
        merchantName: '历史商家',
        orderDate: DateTime(2026, 12, 31),
        isUrgent: const Value(true),
        remark: const Value('头备注')));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 20,
        boxesPerBoard: 40,
        piecesPerBox: 12,
        isException: const Value(true),
        isPicked: const Value(true)));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: batch,
        type: StockMovementType.orderOut,
        boxes: 20,
        orderId: Value(order),
        movementDate: DateTime(2027, 1, 1, 12)));
  });
  tearDown(() async => db.close());
  test('orders date and rich search joins preserve literal input', () async {
    for (final query in [
      '六神',
      'P-CUSTOM',
      '批号甲',
      '261231',
      '北区',
      '头备注',
      '历史商家',
      'WB-EXACT'
    ]) {
      final rows = await DesktopData(db)
          .watchOrders(
              search: query,
              range: DateTimeRange(
                  start: DateTime(2026, 12, 31), end: DateTime(2026, 12, 31)),
              urgentOnly: true,
              exceptionOnly: true,
              pickedOnly: true)
          .first;
      expect(rows.single.id, order, reason: query);
    }
    expect(await DesktopData(db).watchOrders(search: '%').first, isEmpty);
    expect(
        await DesktopData(db)
            .watchOrders(
                range: DateTimeRange(
                    start: DateTime(2027, 1, 1), end: DateTime(2027, 1, 1)))
            .first,
        isEmpty);
  });
  test(
      'movement dates independent of order date and exact linked id bypasses range',
      () async {
    final range =
        DateTimeRange(start: DateTime(2027, 1, 1), end: DateTime(2027, 1, 1));
    final rows = await desktopOutboundRows(db, range, search: '批号甲');
    expect(rows.single.orderId, order);
    expect(rows.single.boxes, 20);
    expect(
        await desktopOutboundRows(
            db,
            DateTimeRange(
                start: DateTime(2026, 12, 31), end: DateTime(2026, 12, 31))),
        isEmpty);
    final exact = await DesktopData(db)
        .watchOrders(orderId: order, range: range, search: '无匹配')
        .first;
    expect(exact.single.id, order);
    expect((await DesktopData(db).watchOrders(batchId: batch).first).single.id,
        order);
  });
  testWidgets(
      'native calendar to order to inventory returns same source and range',
      (t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    final c = await DesktopWorkspaceCollection.load(store: store);
    c.active.task.calendarDateRange =
        DateTimeRange(start: DateTime(2027, 1, 1), end: DateTime(2027, 1, 1));
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            workspaces: c,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-nav-calendar')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('desktop-outbound-$order-0')));
    await t.pumpAndSettle();
    expect(find.byType(DesktopOrderDetail), findsOneWidget);
    await t.tap(find.byTooltip('进入订单工作区'));
    await t.pumpAndSettle();
    expect(
        t.widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail)).orderId,
        order);
    await t.tap(find
        .descendant(
            of: find.byType(DesktopLineTable), matching: find.text('P-CUSTOM'))
        .first);
    await t.pumpAndSettle();
    await t.tap(find.text('库存详情'));
    await t.pumpAndSettle();
    expect(find.byType(DesktopInventory), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-inventory-context')),
        findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await t.tap(find.byKey(const ValueKey('desktop-return-canvas')));
    await t.pumpAndSettle();
    expect(find.byType(DesktopOrderWorkbench), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-return-canvas')));
    await t.pumpAndSettle();
    expect(find.byType(DesktopOutboundCalendar), findsOneWidget);
    expect(c.active.task.calendarDateRange!.start, DateTime(2027, 1, 1));
    expect(c.active.task.calendarSelectedOrderId, order);
    expect(t.takeException(), null);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    c.dispose();
    prefs.dispose();
  });
  testWidgets('order information is native rich workspace not mobile screen',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    final edit = find.byKey(const ValueKey('desktop-edit-components'));
    expect(t.widget(edit), isA<IconButton>());
    final titleY =
        t.getTopLeft(find.byKey(const ValueKey('desktop-workspace-c'))).dy;
    expect((t.getTopLeft(edit).dy - titleY).abs(), lessThan(12));
    await navigateDesktop(t, 'orders');
    await t.pumpAndSettle();
    expect(
        find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'OrderListScreen'),
        findsNothing);
    expect(find.byType(DesktopOrderWorkbench), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '北区');
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('desktop-order-$order')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('desktop-order-view-tabs')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-right-tab-unpicked-view')));
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('desktop-unpicked-board')), findsOneWidget);
    expect(t.takeException(), null);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    prefs.dispose();
  });
  testWidgets(
      'native header draft survives workspace switch without business submission',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    final c = await DesktopWorkspaceCollection.load(store: store);
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            workspaces: c,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    await navigateDesktop(t, 'orders');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('编辑订单'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-merchant')), '未提交草稿');
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-date')), '2027-01-03');
    expect(c.active.task.dirty, true);
    expect(find.byType(AlertDialog), findsNothing);
    final originalId = c.activeId;
    await c.create('另一个工作台');
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('desktop-workspace-$originalId')));
    await t.pumpAndSettle();
    expect(
        t
            .widget<TextField>(
                find.byKey(const ValueKey('desktop-header-merchant')))
            .controller!
            .text,
        '未提交草稿');
    expect((await db.select(db.orders).get()).single.merchantName, '历史商家');
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    final saved = (await db.select(db.orders).get()).single;
    expect(saved.merchantName, '未提交草稿');
    expect(saved.orderDate, DateTime(2027, 1, 3));
    expect(c.active.task.dirty, false);
    expect(t.takeException(), null);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    c.dispose();
    prefs.dispose();
  });
}
