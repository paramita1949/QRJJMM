// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_date_range_apply_test.dart' show shell;
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Future<void> tapDate(WidgetTester t, int day) async {
  final cell = find
      .descendant(
          of: find.byType(DesktopRangeCalendar), matching: find.text('$day'))
      .last;
  await t.ensureVisible(cell);
  await t.pumpAndSettle();
  await t.tap(cell);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadCaptureFonts);
  for (final order in [false, true]) {
    for (final pair in [(1, 10), (1, 24), (1, 31), (24, 1), (5, 2)]) {
      testWidgets(
          '${order ? 'order' : 'outbound'} initial24 real clicks $pair preserve endpoint',
          (t) async {
        fixture.viewport(t, 1920);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        await fixture.seed(db);
        final original = DateTimeRange(
            start: DateTime(2026, 12, 24), end: DateTime(2026, 12, 24));
        final task = DesktopTaskContext()..dateRange = original..calendarDateRange = original;
        await t.pumpWidget(shell(order
            ? DesktopOrderWorkbench(
                database: db,
                taskContext: task,
                onNewOrder: () {},
                onOpenOrderList: () {})
            : DesktopOutboundCalendar(
                database: db,
                task: task,
                preferenceStore: MemoryDesktopStore(),
                onOpenOrder: (_) {},
                onOpenBatch: (_) {})));
        await t.pumpAndSettle();
        await tapDate(t, pair.$1);
        final first = t
            .widget<DesktopRangeCalendar>(find.byType(DesktopRangeCalendar))
            .initialDate;
        print(
            'FIRST ${order ? 'ORDER' : 'OUTBOUND'} initial24 click=${pair.$1} selected=$first');
        expect(first, DateTime(2026, 12, pair.$1));
        expect((order ? task.dateRange : task.calendarDateRange), original);
        await tapDate(t, pair.$2);
        final selected = t
            .widget<DesktopRangeCalendar>(find.byType(DesktopRangeCalendar))
            .initialDate;
        print(
            'ENDPOINT ${order ? 'ORDER' : 'OUTBOUND'} clicked=${pair.$2} displayed=$selected');
        expect(selected, DateTime(2026, 12, pair.$2));
        final start = pair.$1 < pair.$2 ? pair.$1 : pair.$2;
        final end = pair.$1 > pair.$2 ? pair.$1 : pair.$2;
        final expected = DateTimeRange(
            start: DateTime(2026, 12, start), end: DateTime(2026, 12, end));
        expect(find.byKey(const ValueKey('desktop-date-draft-range')),
            findsNothing);
        for (var day = 1; day <= 31; day++) {
          final marker = find.byKey(ValueKey(
              'desktop-range-day-2026-12-${day.toString().padLeft(2, '0')}'));
          expect(t.widget<Semantics>(marker).properties.selected,
              day >= start && day <= end);
        }
        if (pair == (1, 10)) {
          await captureDesktopUi(
              t, order ? 'order-range-1-10' : 'outbound-range-1-10');
        }
        await t.ensureVisible(find.byKey(const ValueKey('desktop-date-apply')));
        await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
        await t.pumpAndSettle();
        expect((order ? task.dateRange : task.calendarDateRange), expected);
        await tapDate(t, 3);
        await tapDate(t, 8);
        await t
            .ensureVisible(find.byKey(const ValueKey('desktop-date-cancel')));
        await t.tap(find.byKey(const ValueKey('desktop-date-cancel')));
        await t.pumpAndSettle();
        expect((order ? task.dateRange : task.calendarDateRange), expected);
        await tapDate(t, 7);
        await t.ensureVisible(find.byKey(const ValueKey('desktop-date-apply')));
        await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
        await t.pumpAndSettle();
        expect(
            (order ? task.dateRange : task.calendarDateRange),
            DateTimeRange(
                start: DateTime(2026, 12, 7), end: DateTime(2026, 12, 7)));
        expect(t.takeException(), isNull);
        if (pair == (1, 10)) {
          await captureDesktopUi(
              t, order ? 'order-date-endpoint' : 'outbound-date-endpoint');
        }
        print(
            'APPLY=${desktopRangeText(expected)} CANCEL=unchanged NEW_SINGLE=12.7');
        await fixture.close(t);
      });
    }
  }
}
