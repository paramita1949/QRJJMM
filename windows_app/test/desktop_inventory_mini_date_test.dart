// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1087.0, 1089.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets(
            'inventory single day anchored snapshot $width/$height/$scale',
            (t) async {
          t.view.physicalSize = Size(width, height);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          await t.binding.setSurfaceSize(Size(width, height));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          final product = await db.into(db.products).insert(
              ProductsCompanion.insert(
                  code: '19723',
                  name: '195ml上海花露水',
                  boxesPerBoard: 40,
                  piecesPerBox: 12));
          final batch = await db.into(db.batches).insert(
              BatchesCompanion.insert(
                  productId: product,
                  actualBatch: 'FAIAAEZ',
                  dateBatch: '2029.1.8',
                  initialBoxes: 100,
                  boxesPerBoard: 40,
                  createdAt: Value(DateTime(2025))));
          for (final entry in [
            (DateTime(2026, 6, 3), 3),
            (DateTime(2026, 6, 4, 23, 59, 59), 4),
            (DateTime(2026, 6, 5), 9)
          ]) {
            await db.into(db.stockMovements).insert(
                StockMovementsCompanion.insert(
                    batchId: batch,
                    type: StockMovementType.inAdjust,
                    boxes: entry.$2,
                    movementDate: entry.$1));
          }
          final other = DateTimeRange(
              start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 7));
          final task = DesktopTaskContext()
            ..inventoryRange = DateTimeRange(
                start: DateTime(2026, 6, 1), end: DateTime(2026, 6, 4))
            ..dateRange = other
            ..overviewDateRange = other
            ..calendarDateRange = other;
          Widget app() => captureUi(MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: desktopCaptureTheme,
              builder: (c, child) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home:
                  Scaffold(body: DesktopInventory(database: db, task: task))));
          final control = find.byKey(const ValueKey('desktop-inventory-dates'));
          final popup = find.byKey(const ValueKey('desktop-single-date-popup'));
          Future<void> open() async {
            await t.ensureVisible(control);
            await t.tap(find.descendant(
                of: control, matching: find.byType(OutlinedButton)));
            await t.pumpAndSettle();
          }

          void physical(String n) => expect(
              find.descendant(
                  of: find.byKey(ValueKey('inventory-cell-physical-$batch')),
                  matching: find.text(n)),
              findsOneWidget);
          try {
            await t.pumpWidget(app());
            await t.pumpAndSettle();
            physical(
                '107'); // Legacy range already represents end-of-day stock, not a movement range.
            await open();
            expect(popup, findsOneWidget);
            expect(find.byType(Dialog), findsNothing);
            expect(find.byType(DesktopDatePanel), findsNothing);
            expect(find.text('开始日期'), findsNothing);
            expect(find.text('结束日期'), findsNothing);
            expect(find.text('近7天'), findsNothing);
            expect(find.text('应用'), findsNothing);
            final button = t.getRect(find.descendant(
                of: control, matching: find.byType(OutlinedButton)));
            final panel = t.getRect(popup);
            expect(panel.top, closeTo(button.bottom + 6, 1));
            expect(panel.left, greaterThanOrEqualTo(0));
            expect(panel.right, lessThanOrEqualTo(width));
            expect(panel.bottom, lessThanOrEqualTo(height));
            expect(panel.width, inInclusiveRange(320, 368));
            if (width == 1366 && height == 768 && scale == 1) {
              await captureDesktopUi(t, 'inventory-mini-date-open');
            }
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await t.pumpAndSettle();
            expect(popup, findsNothing);
            physical('107');
            await open();
            await t.tapAt(Offset(5, height - 5));
            await t.pumpAndSettle();
            expect(popup, findsNothing);
            physical('107');
            await open();
            await t.tap(find
                .descendant(
                    of: find.byType(CalendarDatePicker),
                    matching: find.text('3'))
                .hitTestable());
            await t.pumpAndSettle();
            expect(popup, findsNothing);
            physical('103');
            expect(
                task.inventoryRange,
                DateTimeRange(
                    start: DateTime(2026, 6, 3), end: DateTime(2026, 6, 3)));
            expect(
                find.descendant(
                    of: control, matching: find.text('库存日期：2026-06-03')),
                findsOneWidget);
            await t.pumpWidget(const SizedBox.shrink());
            await t.pumpAndSettle();
            await t.pumpWidget(app());
            await t.pumpAndSettle();
            physical('103');
            await open();
            await t.tap(find
                .descendant(
                    of: find.byType(CalendarDatePicker),
                    matching: find.text('4'))
                .hitTestable());
            await t.pumpAndSettle();
            physical('107');
            expect(task.inventoryRange!.start, task.inventoryRange!.end);
            await t.tapAt(t
                    .getRect(find.byKey(ValueKey('desktop-inventory-$batch')))
                    .topLeft +
                const Offset(20, 20));
            await t.pumpAndSettle();
            expect(find.byKey(const PageStorageKey('inventory-day-2026-06-04')),
                findsOneWidget);
            expect(find.byKey(const PageStorageKey('inventory-day-2026-06-05')),
                findsNothing);
            expect(find.text('累计入库 7 箱'), findsOneWidget);
            await open();
            await t.tap(find.descendant(of: popup, matching: find.text('全部')));
            await t.pumpAndSettle();
            expect(popup, findsNothing);
            expect(task.inventoryRange, isNull);
            physical('116');
            expect(find.descendant(of: control, matching: find.text('库存日期：全部')),
                findsOneWidget);
            expect(find.byKey(const ValueKey('desktop-inventory-context')),
                findsNothing);
            await open();
            await t.tap(find.descendant(of: popup, matching: find.text('今天')));
            await t.pumpAndSettle();
            final today = desktopDay(DateTime.now());
            expect(
                task.inventoryRange, DateTimeRange(start: today, end: today));
            physical('116');
            expect(task.dateRange, other);
            expect(task.overviewDateRange, other);
            expect(task.calendarDateRange, other);
            expect(await db.select(db.stockMovements).get(), hasLength(3));
            expect(
                (await db.select(db.batches).get()).single.initialBoxes, 100);
            expect(t.takeException(), isNull);
            print(
                'INVENTORY_MINI $width/$height/$scale button=$button popup=$panel legacyEnd107 singleJune3=103 June4end107 all116 today116 moduleIsolation=true records3 unchanged');
          } finally {
            await t.pumpWidget(const SizedBox.shrink());
            await t.pumpAndSettle();
            await db.close();
          }
        });
      }
    }
  }
}
