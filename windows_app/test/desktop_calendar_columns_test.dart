// ignore_for_file: avoid_print
import 'dart:ui' show PointerDeviceKind;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

const columns = [
  'date',
  'waybill',
  'merchant',
  'code',
  'batch',
  'dateBatch',
  'boxes',
  'actions'
];
const labels = ['出库日期', '运单号', '商家', '产品码', '批号', '日期批号', '箱数', '操作'];

// ignore: must_be_immutable
class _CountingTextScaler extends TextScaler {
  int calls = 0;
  @override
  double get textScaleFactor => 1;

  @override
  double scale(double fontSize) {
    calls++;
    return fontSize;
  }
}

void main() {
  setUpAll(loadCaptureFonts);
  late AppDatabase db;
  late DesktopTaskContext task;
  late int batch, order;
  int? openedBatch, openedOrder;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    task = DesktopTaskContext()
      ..calendarDateRange = DateTimeRange(
          start: DateTime(2026, 12, 21), end: DateTime(2026, 12, 22));
    openedBatch = openedOrder = null;
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '001707253',
        name: '六神喷雾花露水超长中文产品名称180毫升',
        piecesPerBox: 12,
        boxesPerBoard: 40));
    batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'BATCH-0123456789-ABCDEFGHIJ',
        dateBatch: '2026.12.01',
        initialBoxes: 100,
        boxesPerBoard: 40));
    order = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: '001234567890123456',
        merchantName: '宁波市洁美商贸有限公司超长中文商家名称',
        orderDate: DateTime(2026, 12, 1)));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 16,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    for (final item in [
      (DateTime(2026, 12, 22, 10), 7),
      (DateTime(2026, 12, 22, 15), 5),
      (DateTime(2026, 12, 21, 12), 4)
    ]) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch,
          type: StockMovementType.orderOut,
          boxes: item.$2,
          orderId: Value(order),
          movementDate: item.$1));
    }
  });
  tearDown(() async => db.close());
  Future<void> mount(WidgetTester t,
      {double width = 1920,
      double height = 768,
      double scale = 1,
      TextScaler? textScaler,
      Brightness brightness = Brightness.light}) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(captureUi(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: desktopCaptureTheme.copyWith(
          brightness: brightness,
          colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue, brightness: brightness)),
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: textScaler ?? TextScaler.linear(scale)),
          child: child!),
      home: Scaffold(
          body: DesktopOutboundCalendar(
              database: db,
              task: task,
              onOpenOrder: (id) => openedOrder = id,
              onOpenBatch: (id) => openedBatch = id)),
    )));
    await t.pumpAndSettle();
  }

  Future<void> end(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  }

  testWidgets('eight independent columns', (t) async {
    await mount(t);
    for (var i = 0; i < columns.length; i++) {
      final header = find.byKey(ValueKey('calendar-header-${columns[i]}'));
      expect(header, findsOneWidget, reason: labels[i]);
      expect(find.descendant(of: header, matching: find.text(labels[i])),
          findsOneWidget);
      final cell = find.byKey(ValueKey('calendar-cell-${columns[i]}-0'));
      expect(t.getSize(cell).width, closeTo(t.getSize(header).width, .1));
      expect(t.getRect(cell).left, closeTo(t.getRect(header).left, .1));
    }
    expect(find.text('出库 / 运单'), findsNothing);
    expect(find.text('成品码 / 批号'), findsNothing);
    expect(find.text('2026-12-22 · 出库 12 箱'), findsOneWidget);
    expect(find.text('2026-12-21 · 出库 4 箱'), findsOneWidget);
    print(
        'CALENDAR columns=8 headerBodyAligned=true dailyBoxes=12,4 totalBoxes=16');
    await captureDesktopUi(t, 'calendar-columns-1920');
    await end(t);
  });

  testWidgets('hovering one outbound row does not remeasure every table cell',
      (t) async {
    for (var i = 1; i <= 30; i++) {
      final merchant = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'HOVER-$i',
          merchantName: 'Hover fixture merchant $i',
          orderDate: DateTime(2026, 12, 22)));
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch,
          type: StockMovementType.orderOut,
          boxes: i,
          orderId: Value(merchant),
          movementDate: DateTime(2026, 12, 22, 16, i)));
    }
    final scaler = _CountingTextScaler();
    await mount(t, textScaler: scaler);
    scaler.calls = 0;
    final cell = find.byKey(const ValueKey('calendar-cell-merchant-0'));
    expect(cell, findsOneWidget);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(cell));
    await mouse.moveTo(t.getCenter(cell));
    await t.pump();
    expect(
        find.byKey(const ValueKey('calendar-order-summary')), findsOneWidget);
    expect(scaler.calls, lessThan(20),
        reason: 'Hover should repaint its row and order summary only.');
    await mouse.removePointer();
    await end(t);
  });
  test('outbound dates aggregation and historical search unchanged', () async {
    final rows = await desktopOutboundRows(db, task.calendarDateRange);
    expect(rows.map((r) => r.boxes), [12, 4]);
    for (final query in [
      '001234567890123456',
      '宁波市',
      '001707253',
      '六神',
      'BATCH-0123456789',
      '2026.12.01'
    ]) {
      expect(
          (await desktopOutboundRows(db, null, search: query))
              .fold<int>(0, (sum, row) => sum + row.boxes),
          16,
          reason: query);
    }
    expect(
        await desktopOutboundRows(
            db,
            DateTimeRange(
                start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 1))),
        isEmpty);
    print(
        'BUSINESS sameDayMerged=12 previousDay=4 sixSearchFields=16 orderDateExcluded=true');
  });
  testWidgets('copy preserves identifiers quantities and jump actions',
      (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await mount(t, width: 1024);
    await t.tap(find.byTooltip('复制出库日报'));
    await t.pumpAndSettle();
    expect(copied!.split('\n').first, '出库日期\t运单号\t商家\t产品码\t品名\t批号\t日期批号\t箱数');
    expect(copied, contains('\t001234567890123456\t'));
    expect(copied, contains('\t001707253\t'));
    expect(copied, contains('\tBATCH-0123456789-ABCDEFGHIJ\t2026.12.01\t12'));
    await t.drag(find.byKey(const PageStorageKey('calendar-horizontal-scroll')),
        const Offset(-4000, 0));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('关联批号库存').first);
    expect(openedBatch, batch);
    await t.tap(find.byTooltip('进入订单工作区').first);
    expect(openedOrder, order);
    expect(task.calendarSelectedOrderId, isNull);
    print(
        'ACTIONS copiedLeadingZeros=true inventoryId=$openedBatch orderId=$openedOrder buttonsDoNotSelect=true');
    await end(t);
  });
  testWidgets('history query selection and scroll survive resize', (t) async {
    task.calendarDateRange = DateTimeRange(
        start: DateTime(2026, 12, 22), end: DateTime(2026, 12, 22));
    await mount(t, width: 1024);
    await t.enterText(
        find.byKey(const ValueKey('desktop-calendar-search')), '001707253');
    final history = find.text('搜索全部历史');
    final refresh = find.byTooltip('刷新出库');
    final before = t.getRect(history);
    final refreshBefore = t.getRect(refresh);
    await t.tap(history);
    await t.pumpAndSettle();
    expect(t.getRect(history), before);
    expect(t.getRect(refresh), refreshBefore);
    expect(find.text('全部历史 · 出库 16 箱'), findsOneWidget);
    await captureDesktopUi(t, 'calendar-history-active');
    await t.tap(find.byKey(ValueKey('desktop-outbound-$order-0')));
    await t.pumpAndSettle();
    expect(task.calendarSelectedOrderId, order);
    for (final width in [1366.0, 800.0, 1920.0, 1100.0, 1099.0, 1024.0]) {
      t.view.physicalSize = Size(width, 768);
      await t.pumpAndSettle();
      expect(task.calendarQuery, '001707253');
      expect(task.calendarHistory, isTrue);
      expect(task.calendarSelectedOrderId, order);
      expect(t.takeException(), isNull);
    }
    await t.tap(history);
    await t.pumpAndSettle();
    expect(task.calendarHistory, isFalse);
    expect(task.calendarQuery, '001707253');
    expect(find.text('全部历史 · 出库 16 箱'), findsNothing);
    expect(find.text('2026-12-21 · 出库 4 箱'), findsNothing);
    expect(find.textContaining('出库 12 箱'), findsWidgets);
    await captureDesktopUi(t, 'calendar-history-inactive');
    print(
        'CONTEXT query=001707253 history=true selected=$order resizePreserved=true');
    await end(t);
  });
  testWidgets('empty results keep headers and retryable search', (t) async {
    task.calendarQuery = 'NO_MATCH';
    await mount(t, width: 800, scale: 1.5);
    expect(find.text('此时间范围没有出库，调整时间或搜索历史'), findsOneWidget);
    for (final field in columns) {
      expect(find.byKey(ValueKey('calendar-header-$field')), findsOneWidget);
    }
    await t.enterText(
        find.byKey(const ValueKey('desktop-calendar-search')), '');
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('desktop-outbound-$order-0')), findsOneWidget);
    expect(t.takeException(), null);
    await end(t);
  });
  testWidgets('long list is vertically virtualized and scrollable', (t) async {
    for (var i = 0; i < 100; i++) {
      final id = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'LONG-$i',
          merchantName: '长列表商家$i',
          orderDate: DateTime(2026, 12, 22)));
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch,
          type: StockMovementType.orderOut,
          boxes: 1,
          orderId: Value(id),
          movementDate: DateTime(2026, 12, 22, 16)));
    }
    await mount(t, width: 1024, height: 600);
    expect(find.text('2026-12-22 · 出库 112 箱'), findsOneWidget);
    expect(find.byKey(ValueKey('desktop-outbound-$order-0')), findsNothing);
    final list = find.byKey(const PageStorageKey('desktop-outbound-rows'));
    await t.drag(list, const Offset(0, -6000));
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('desktop-outbound-$order-100')), findsOneWidget);
    expect(find.text('2026-12-21 · 出库 4 箱'), findsOneWidget);
    expect(t.takeException(), null);
    print(
        'LONG_LIST 102Rows virtualized=true lastRowReachable=true totalBoxes=116');
    await end(t);
  });
  testWidgets('whole row keyboard selection and bounded source details',
      (t) async {
    await mount(t, width: 1920);
    final row = find.byKey(ValueKey('desktop-outbound-$order-0'));
    for (final field in [
      'date',
      'waybill',
      'merchant',
      'code',
      'batch',
      'dateBatch',
      'boxes'
    ]) {
      await t.ensureVisible(find.byKey(ValueKey('calendar-cell-$field-0')));
      await t.tap(find.byKey(ValueKey('calendar-cell-$field-0')));
      await t.pumpAndSettle();
      expect(task.calendarSelectedOrderId, order);
      final panel = find.byKey(const ValueKey('calendar-floating-panel'));
      expect(t.getSize(panel).width, greaterThanOrEqualTo(560));
      expect(t.getSize(panel).width, lessThanOrEqualTo(900));
      await t.tap(find.byTooltip('关闭关联详情'));
      await t.pumpAndSettle();
    }
    final element =
        t.element(find.descendant(of: row, matching: find.byType(Text)).first);
    Focus.of(element).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(task.calendarSelectedOrderId, order);
    expect(t.takeException(), null);
    print('ROW eightFieldsSelect=true keyboardEnter=true sourceWidth=480');
    await end(t);
  });
  for (final width in [800.0, 1024.0, 1099.0, 1100.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        for (final brightness in Brightness.values) {
          testWidgets(
              'calendar layout $width $height $scale ${brightness.name}',
              (t) async {
            await mount(t,
                width: width,
                height: height,
                scale: scale,
                brightness: brightness);
            expect(t.takeException(), isNull);
            final viewport = t.getSize(
                find.byKey(const PageStorageKey('calendar-horizontal-scroll')));
            final table =
                t.getSize(find.byKey(const ValueKey('calendar-table')));
            expect(viewport.width, lessThanOrEqualTo(width));
            for (final column in columns) {
              final header = find.byKey(ValueKey('calendar-header-$column'));
              final cell = find.byKey(ValueKey('calendar-cell-$column-0'));
              expect(
                  t.getSize(cell).width, closeTo(t.getSize(header).width, .1));
            }
            final rowHeight = t
                .getSize(find.byKey(ValueKey('desktop-outbound-$order-0')))
                .height;
            expect(rowHeight, lessThanOrEqualTo(64));
            if (table.width > viewport.width) {
              await t.drag(
                  find.byKey(
                      const PageStorageKey('calendar-horizontal-scroll')),
                  const Offset(-4000, 0));
              await t.pumpAndSettle();
              expect(
                  t
                      .getRect(
                          find.byKey(const ValueKey('calendar-header-actions')))
                      .right,
                  lessThanOrEqualTo(width));
              final header = t
                  .getRect(find.byKey(const ValueKey('calendar-header-boxes')));
              final cell = t
                  .getRect(find.byKey(const ValueKey('calendar-cell-boxes-0')));
              expect(header.left, closeTo(cell.left, .1));
            }
            expect(t.takeException(), isNull);
            print(
                'LAYOUT window=$width x $height scale=$scale theme=${brightness.name} viewport=${viewport.width} table=${table.width} rowHeight=$rowHeight actionsReachable=true');
            if (height == 768 && scale == 1.0 && width == 800) {
              await captureDesktopUi(t, 'calendar-800-${brightness.name}');
            }
            await end(t);
          });
        }
      }
    }
  }
}
