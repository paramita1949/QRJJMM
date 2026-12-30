// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_daily_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        for (final dateCard in ['', 'date-range', 'time-tools']) {
          testWidgets(
              'daily defaults today one date entry $dateCard $width/$height/$scale',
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
                    code: '20148',
                    name: '六神花露水',
                    piecesPerBox: 30,
                    boxesPerBoard: 40));
            final batch = await db.into(db.batches).insert(
                BatchesCompanion.insert(
                    productId: product,
                    actualBatch: 'FCZAGEZ',
                    dateBatch: '2029.9.25',
                    initialBoxes: 100,
                    boxesPerBoard: 40));
            final today = desktopDay(DateTime.now());
            final yesterday = DateTime(today.year, today.month, today.day - 1);
            final order = await db.into(db.orders).insert(
                OrdersCompanion.insert(
                    waybillNo: 'DAILY-1',
                    merchantName: '日用商贸',
                    orderDate: today));
            for (final e in [(today, 7), (yesterday, 99)]) {
              await db.into(db.stockMovements).insert(
                  StockMovementsCompanion.insert(
                      batchId: batch,
                      orderId: Value(order),
                      type: StockMovementType.orderOut,
                      movementDate: e.$1.add(const Duration(hours: 12)),
                      boxes: e.$2));
            }
            final store = MemoryDesktopStore();
            store.documents['workspace'] = jsonEncode({
              'schemaVersion': 2,
              'preset': 'c',
              'canvasWidths': {'c': 1120},
              'layouts': {
                'c': [
                  {
                    'id': 'daily-report',
                    'type': 'daily-report',
                    'rect': {'x': 24, 'y': 24, 'w': 336, 'h': 540}
                  },
                  if (dateCard.isNotEmpty)
                    {
                      'id': dateCard,
                      'type': dateCard,
                      'rect': {'x': 384, 'y': 24, 'w': 384, 'h': 620},
                      'title': '时间范围'
                    }
                ]
              }
            });
            final w = await DesktopWorkspace.load(store: store);
            final original = jsonEncode(w.savedDocument);
            final independent = DateTimeRange(
                start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 3));
            final task = DesktopTaskContext()
              ..dateRange = independent
              ..calendarDateRange = independent
              ..inventoryRange = independent;
            Widget app() => captureUi(MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: desktopCaptureTheme,
                builder: (c, child) => MediaQuery(
                    data: MediaQuery.of(c)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!),
                home: Scaffold(
                    body: DesktopDashboard(
                        database: db,
                        workspace: w,
                        taskContext: task,
                        onOpenModule: (_) {},
                        onNewOrder: () {}))));
            final top = find.descendant(
                of: find.byKey(const ValueKey('desktop-overview-dates')),
                matching: find.byType(DesktopDateControl));
            try {
              await t.pumpWidget(app());
              await t.pumpAndSettle();
              expect(task.overviewDateRange,
                  DateTimeRange(start: today, end: today));
              expect(find.text('出库日报'), findsOneWidget);
              expect(find.text('出库汇总'), findsNothing);
              final report =
                  t.widget<DesktopDailyReport>(find.byType(DesktopDailyReport));
              expect(report.range, DateTimeRange(start: today, end: today));
              expect(find.text('99'), findsNothing);
              expect(find.text('7 箱'), findsOneWidget);
              expect(top, dateCard.isEmpty ? findsOneWidget : findsNothing);
              if (dateCard.isNotEmpty) {
                final card = find.byKey(ValueKey('canvas-card-$dateCard'));
                expect(card, findsOneWidget);
                final panel = find.descendant(
                    of: card, matching: find.byType(DesktopDatePanel));
                expect(panel, findsOneWidget);
                expect(t.widget<DesktopDatePanel>(panel).value,
                    DateTimeRange(start: today, end: today));
              }
              expect(find.widgetWithText(TextButton, '新增订单'), findsOneWidget);
              expect(find.byTooltip('刷新概览'), findsOneWidget);
              if (width == 1366 && height == 768 && scale == 1) {
                await captureDesktopUi(t,
                    'daily-single-${dateCard.isEmpty ? 'toolbar' : dateCard}');
              }
              final manual = DateTimeRange(start: yesterday, end: today);
              if (dateCard.isEmpty) {
                t.widget<DesktopDateControl>(top).onChanged(manual);
              } else {
                t
                    .widget<DesktopDatePanel>(find.byType(DesktopDatePanel))
                    .onApply(manual);
              }
              await t.pumpAndSettle();
              expect(task.overviewDateRange, manual);
              expect(
                  t
                      .widget<DesktopDailyReport>(
                          find.byType(DesktopDailyReport))
                      .range,
                  manual);
              expect(find.text('106 箱'), findsOneWidget);
              await t.pumpWidget(const SizedBox.shrink());
              await t.pumpAndSettle();
              await t.pumpWidget(app());
              await t.pumpAndSettle();
              expect(task.overviewDateRange,
                  manual); // Defaults must not override a deliberate selection.
              t
                  .widget<DesktopDailyReport>(find.byType(DesktopDailyReport))
                  .onDateChanged(yesterday);
              await t.pumpAndSettle();
              expect(task.overviewDateRange,
                  DateTimeRange(start: yesterday, end: yesterday));
              expect(find.text('99 箱'), findsOneWidget);
              expect(jsonEncode(w.savedDocument), original);
              if (dateCard.isNotEmpty) {
                // Removing the optional card restores the toolbar date entry, not an unusable screen.
                w.beginEdit();
                w.remove(dateCard);
                await w.save();
                await t.pumpWidget(const SizedBox.shrink());
                await t.pumpAndSettle();
                await t.pumpWidget(app());
                await t.pumpAndSettle();
                expect(top, findsOneWidget);
              } else {
                expect(jsonEncode(w.savedDocument), original);
              }
              expect(task.dateRange, independent);
              expect(task.calendarDateRange, independent);
              expect(task.inventoryRange, independent);
              expect(await db.select(db.stockMovements).get(), hasLength(2));
              expect(t.takeException(), isNull);
              print(
                  'DAILY_SINGLE $dateCard $width/$height/$scale defaultToday7boxes notSevenDays; oneDateEntry=true manualRange106 retainedAfterReturn; day99; otherModuleDatesUnchanged=true records2; optionalCardRemovalRestoresToolbar');
            } finally {
              await t.pumpWidget(const SizedBox.shrink());
              await t.pumpAndSettle();
              w.dispose();
              await db.close();
            }
          });
        }
      }
    }
  }
}
