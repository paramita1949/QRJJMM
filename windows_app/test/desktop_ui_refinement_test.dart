// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_order_labels_test.dart' as labels;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String s) => find.byKey(ValueKey(s));
void viewport(WidgetTester t, double width, {double height = 768}) {
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Future<(int, int)> seed(AppDatabase db) async {
  final p = await db.into(db.products).insert(ProductsCompanion.insert(
      code: '20148',
      name: '六神喷雾驱蚊花露水180ml',
      piecesPerBox: 30,
      boxesPerBoard: 40));
  final o = await db.into(db.orders).insert(OrdersCompanion.insert(
      waybillNo: '1691111',
      merchantName: '华凯日用',
      orderDate: DateTime(2026, 6, 3),
      status: const Value(OrderStatus.done)));
  for (var i = 0; i < 4; i++) {
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'BATCH-$i',
        dateBatch: '2029.9.25',
        initialBoxes: 1000,
        boxesPerBoard: 40));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: o,
        productId: p,
        batchId: b,
        boxes: 100,
        piecesPerBox: 30,
        boxesPerBoard: 40,
        isPicked: const Value(true)));
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: b,
        orderId: Value(o),
        type: StockMovementType.orderOut,
        boxes: 100,
        movementDate: DateTime(2026, 6, 4)));
  }
  final other = await db.into(db.orders).insert(OrdersCompanion.insert(
      waybillNo: 'OTHER',
      merchantName: '另一商家',
      orderDate: DateTime(2026, 6, 4)));
  await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
      batchId: 1,
      orderId: Value(other),
      type: StockMovementType.orderOut,
      boxes: 13,
      movementDate: DateTime(2026, 6, 4)));
  return (o, other);
}

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('transaction: label controls are icons, no PDF actions',
      (t) async {
    viewport(t, 1366);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: labels.fixture(2000),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    readResume: (_) async => null,
                    fontLoader: () async => Uint8List(0)))))));
    await t.pumpAndSettle();
    expect(find.text('预览 PDF'), findsNothing);
    expect(find.text('导出 PDF'), findsNothing);
    expect(find.text('已锁定'), findsNothing);
    expect(find.text('编辑'), findsNothing);
    expect(find.text('锁定'), findsNothing);
    expect(t.widget<IconButton>(key('label-edit')).tooltip, '编辑标签');
    expect(t.widget<IconButton>(key('label-lock')).tooltip, '锁定标签');
    await t.tap(key('label-edit'));
    await t.pumpAndSettle();
    expect(
        t.widget<GestureDetector>(key('label-element-0-merchant')).onPanUpdate,
        isNotNull);
    await t.tap(key('label-lock'));
    await t.pumpAndSettle();
    expect(
        t.widget<GestureDetector>(key('label-element-0-merchant')).onPanUpdate,
        isNull);
    print('ICON_ONLY=true; PDF_ACTIONS_REMOVED=true; LOCK_EDIT_RETAINED=true');
    await captureDesktopUi(t, 'refinement-label-icons');
    await close(t);
  });
  testWidgets('transaction: item columns centered and undo hover red',
      (t) async {
    viewport(t, 1440);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (o, _) = await seed(db);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: o, onFinished: (_) {})))));
    await t.pumpAndSettle();
    expect(key('order-line-header-1'), findsNothing);
    for (final i in [0, 2, 3, 4, 5, 6, 7, 8]) {
      final h = t.getRect(key('order-line-header-$i')),
          c = t.getRect(key('order-line-cell-$i-1'));
      expect(h.center.dx, closeTo(c.center.dx, .1));
      expect(h.width, closeTo(c.width, .1));
    }
    expect(find.text('—'), findsNothing);
    final undo = key('desktop-revert-outbound');
    final button = t.widget<TextButton>(undo);
    final green = button.style!.foregroundColor!.resolve({WidgetState.hovered});
    expect(green, desktopCaptureTheme.colorScheme.error);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(undo));
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'refinement-undo-hover');
    await mouse.removePointer();
    print(
        'ITEM_COLUMN_CENTERS=8; EMPTY_DASH_REMOVED=true; UNDO_HOVER_ERROR_COLOR=true');
    await close(t);
  });
  testWidgets(
      'transaction: calendar hover groups four rows and totals outside table',
      (t) async {
    viewport(t, 1920);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await seed(db);
    final task = DesktopTaskContext()
      ..calendarDateRange =
          DateTimeRange(start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOutboundCalendar(
                database: db,
                task: task,
                onOpenOrder: (_) {},
                onOpenBatch: (_) {})))));
    await t.pumpAndSettle();
    expect(key('calendar-header-name'), findsNothing);
    expect(find.text('品名'), findsNothing);
    expect(find.text('2026-06-04 · 出库 413 箱'), findsOneWidget);
    const rowIndex = 1;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
        location: t.getCenter(key('calendar-cell-waybill-$rowIndex')));
    await t.pumpAndSettle();
    expect(find.text('运单 1691111 · 4 行 · 合计 400 箱'), findsOneWidget);
    for (var i = 1; i <= 4; i++) {
      final material = t.widget<Material>(key('calendar-row-surface-$i'));
      expect(material.color, const Color(0xFFFFF4C2));
    }
    final product = t.widget<Tooltip>(find
        .ancestor(
            of: key('calendar-cell-code-1'), matching: find.byType(Tooltip))
        .first);
    expect(product.message, '六神喷雾驱蚊花露水180ml');
    for (final field in [
      'date',
      'waybill',
      'merchant',
      'code',
      'batch',
      'dateBatch',
      'boxes',
      'actions'
    ]) {
      final h = t.getRect(key('calendar-header-$field')),
          c = t.getRect(key('calendar-cell-$field-1'));
      expect(h.center.dx, closeTo(c.center.dx, .1));
      expect(h.width, closeTo(c.width, .1));
    }
    await captureDesktopUi(t, 'refinement-calendar-group');
    await mouse.removePointer();
    print(
        'HOVER_GROUP_ROWS=4; GROUP_TOTAL=400; SUMMARY_OUTSIDE_TABLE=true; NAME_TOOLTIP=true; CALENDAR_CENTERS=8');
    await close(t);
  });
  for (final width in [800.0, 1024.0, 1366.0, 1920.0]) {
    testWidgets(
        'transaction: floating calendar panel preserves table width $width',
        (t) async {
      viewport(t, width);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final (o, _) = await seed(db);
      final task = DesktopTaskContext()
        ..calendarDateRange = DateTimeRange(
            start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopOutboundCalendar(
                  database: db,
                  task: task,
                  onOpenOrder: (_) {},
                  onOpenBatch: (_) {})))));
      await t.pumpAndSettle();
      final table =
          find.byKey(const PageStorageKey('calendar-horizontal-scroll'));
      final before = t.getSize(table);
      await t.tap(key('calendar-cell-waybill-1'));
      await t.pumpAndSettle();
      expect(task.calendarSelectedOrderId, o);
      expect(t.getSize(table), before);
      final panel = key('calendar-floating-panel');
      expect(panel, findsOneWidget);
      final initial = t.getRect(panel);
      await t.drag(key('calendar-panel-resize-left'), const Offset(-100, 0));
      await t.pumpAndSettle();
      final resized = t.getRect(panel);
      expect(resized.width, greaterThanOrEqualTo(initial.width));
      await t.drag(key('calendar-panel-drag'), const Offset(-40, 0));
      await t.pumpAndSettle();
      expect(t.getRect(panel).left, lessThanOrEqualTo(resized.left));
      expect(t.getRect(panel).left, greaterThanOrEqualTo(0));
      expect(t.getRect(panel).right, lessThanOrEqualTo(width));
      expect(key('calendar-panel-scroll'), findsOneWidget);
      await captureDesktopUi(
          t, 'refinement-calendar-floating-${width.toInt()}');
      await t.tap(find.byTooltip('关闭关联详情'));
      await t.pumpAndSettle();
      expect(panel, findsNothing);
      expect(t.getSize(table), before);
      expect(t.takeException(), isNull);
      print(
          'FLOATING width=$width; TABLE_UNCHANGED=true; RESIZE_LEFT=true; DRAG=true; NO_OVERFLOW=true');
      await close(t);
    });
  }
  testWidgets(
      'transaction: monthly cells start aligned and product row scroll remains local',
      (t) async {
    viewport(t, 1366);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await seed(db);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 6),
                onOpenOrder: (_) {})))));
    await t.pumpAndSettle();
    final h = t.getRect(key('monthly-day-4')),
        total = t.getRect(key('monthly-day-total-4')),
        cell = t.getRect(key('monthly-cell-1-4'));
    expect(h.center.dx, closeTo(total.center.dx, .1));
    expect(h.center.dx, closeTo(cell.center.dx, .1));
    expect(find.text('—'), findsNothing);
    expect(key('monthly-column-separator-3').evaluate().length, greaterThan(2));
    await t.drag(key('monthly-cell-1-4'), const Offset(-200, 0));
    await t.pumpAndSettle();
    expect(t.getCenter(key('monthly-day-4')).dx, h.center.dx);
    expect(t.getCenter(key('monthly-cell-1-4')).dx,
        lessThan(cell.center.dx - 100));
    final scrollbar = find.byType(Scrollbar);
    expect(scrollbar, findsOneWidget);
    final bar = t.widget<Scrollbar>(scrollbar);
    expect(bar.scrollbarOrientation, ScrollbarOrientation.bottom);
    expect(bar.thumbVisibility, isTrue);
    expect(bar.controller!.position.maxScrollExtent, greaterThan(120));
    final dayWidth = t.getSize(key('monthly-column-separator-3').first).width;
    bar.controller!.jumpTo(dayWidth);
    await t.pumpAndSettle();
    expect(
        t.getCenter(key('monthly-day-4')).dx, closeTo(h.center.dx - dayWidth, .1));
    expect(t.getCenter(key('monthly-day-total-4')).dx,
        closeTo(total.center.dx - dayWidth, .1));
    expect(t.getCenter(key('monthly-cell-1-4')).dx,
        closeTo(h.center.dx - dayWidth, .1));
    expect(t.takeException(), isNull);
    print(
        'MONTHLY_CELL_CENTERS=true; COLUMN_SEPARATORS=true; BLANKS_EMPTY=true; '
        'ROW_LOCAL=true; BOTTOM_SCROLLBAR=true; GLOBAL_SCROLL_ALIGNED=true');
    await captureDesktopUi(t, 'refinement-monthly-grid');
    await close(t);
  });
}
