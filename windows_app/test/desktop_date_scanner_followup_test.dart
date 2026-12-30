// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_scanner_manager.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('scanner management measured width $width / $scale',
          (t) async {
        fixture.viewport(t, width);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        await OrderDao(db).addScannerGunOption('1号');
        await OrderDao(db).addScannerGunOption('3号');
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: Align(
                    alignment: Alignment.topLeft,
                    child: DesktopScannerDropdown(
                        database: db, selected: '1号', onChanged: (_) {}))))));
        await t.pumpAndSettle();
        await t.tap(fixture.key('desktop-scanner-menu'));
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('管理扫码枪'));
        await t.pumpAndSettle();
        final panel = fixture.key('desktop-scanner-panel');
        final rect = t.getRect(panel);
        print('SCANNER width=$width scale=$scale panel=$rect');
        expect(rect.width, lessThanOrEqualTo(200));
        expect(rect.width, greaterThanOrEqualTo(176));
        expect(find.byTooltip('编辑扫码枪 1号'), findsOneWidget);
        expect(find.byTooltip('删除扫码枪 1号'), findsOneWidget);
        expect(t.takeException(), isNull);
        if (width == 1366 && scale == 1) {
          await captureDesktopUi(t, 'scanner-compact-management');
        }
        await fixture.close(t);
      });
    }
  }
  testWidgets(
      'calendar selection applies once without actions; day shortcuts cross month',
      (t) async {
    fixture.viewport(t, 1366);
    var value =
        DateTimeRange(start: DateTime(2026, 7, 1), end: DateTime(2026, 7, 1));
    var calls = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 320,
                child: StatefulBuilder(
                    builder: (context, update) => DesktopDatePanel(
                        value: value,
                        immediateSelection: true,
                        showDayNavigation: true,
                        onApply: (r) => update(() {
                              value = r!;
                              calls++;
                            })))))));
    await t.pumpAndSettle();
    expect(find.text('取消'), findsNothing);
    expect(fixture.key('desktop-date-apply'), findsNothing);
    final picker =
        t.widget<DesktopRangeCalendar>(find.byType(DesktopRangeCalendar));
    picker.onDateChanged(DateTime(2026, 7, 8));
    await t.pumpAndSettle();
    expect(value.start, DateTime(2026, 7, 8));
    expect(value.end, value.start);
    expect(calls, 1);
    await t.tap(find.byTooltip('上一天'));
    await t.pumpAndSettle();
    expect(value.start, DateTime(2026, 7, 7));
    await t.tap(find.byTooltip('下一天'));
    await t.pumpAndSettle();
    expect(value.start, DateTime(2026, 7, 8));
    t
        .widget<DesktopRangeCalendar>(find.byType(DesktopRangeCalendar))
        .onDateChanged(DateTime(2026, 7, 1));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('上一天'));
    await t.pumpAndSettle();
    expect(value.start, DateTime(2026, 6, 30));
    print('DATE immediate=true calls=$calls previousDay=2026-06-30');
    await fixture.close(t);
  });
  testWidgets('outbound owning page applies date only after confirmation',
      (t) async {
    fixture.viewport(t, 1920);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await fixture.seed(db);
    final task = DesktopTaskContext()
      ..calendarDateRange =
          DateTimeRange(start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOutboundCalendar(
                database: db,
                task: task,
                onOpenOrder: (_) {},
                onOpenBatch: (_) {}))));
    await t.pumpAndSettle();
    t
        .widget<DesktopRangeCalendar>(find.byType(DesktopRangeCalendar))
        .onDateChanged(DateTime(2026, 6, 3));
    await t.pumpAndSettle();
    expect(task.calendarDateRange!.start, DateTime(2026, 6, 4));
    expect(fixture.key('desktop-date-start'), findsNothing);
    expect(fixture.key('desktop-date-end'), findsNothing);
    await t.tap(fixture.key('desktop-date-apply'));
    await t.pumpAndSettle();
    expect(task.calendarDateRange!.start, DateTime(2026, 6, 3));
    expect(fixture.key('desktop-date-apply'), findsOneWidget);
    print('OUTBOUND confirmedSelected=2026-06-03');
    await fixture.close(t);
  });
  for (final width in [800.0, 1024.0, 1219.0, 1220.0, 1366.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('order calendar is visible without reopening $width / $scale',
          (t) async {
        fixture.viewport(t, width);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        await fixture.seed(db);
        final task = DesktopTaskContext()
          ..dateRange = DateTimeRange(
              start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: DesktopOrderWorkbench(
                    database: db,
                    taskContext: task,
                    onNewOrder: () {},
                    onOpenOrderList: () {})))));
        await t.pumpAndSettle();
        final panel = fixture.key('desktop-order-date-panel');
        expect(panel, findsOneWidget);
        expect(find.byType(DesktopRangeCalendar), findsOneWidget);
        final rect = t.getRect(panel);
        expect(rect.width, 320);
        expect(rect.right, lessThanOrEqualTo(width));
        if (width >= 1220) expect(rect.left, greaterThan(width - 360));
        final previous = fixture.key('desktop-date-previous-day');
        await t.ensureVisible(previous);
        await t.pumpAndSettle();
        expect(previous.hitTestable(), findsOneWidget);
        await t.tap(previous);
        await t.pumpAndSettle();
        expect(task.dateRange!.start, DateTime(2026, 6, 3));
        expect(t.takeException(), isNull);
        print(
            'ORDER_DATE window=$width scale=$scale panel=$rect previousDay=true');
        if (width == 1920 && scale == 1) {
          await captureDesktopUi(t, 'order-inline-calendar');
        }
        await fixture.close(t);
      });
    }
  }
}
