// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_ui_capture.dart';

Widget shell(Widget child, {double scale = 1}) => captureUi(MaterialApp(
    theme: desktopCaptureTheme,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate
    ],
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
    home: Scaffold(body: child)));

Future<void> choose(WidgetTester t, DateTime d) async {
  t
      .widget<DesktopRangeCalendar>(find.byType(DesktopRangeCalendar))
      .onDateChanged(d);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadCaptureFonts);
  for (final order in [true, false]) {
    for (final width in [
      800.0,
      1024.0,
      1219.0,
      1220.0,
      1366.0,
      1440.0,
      1920.0
    ]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets(
            '${order ? 'order' : 'outbound'} explicit dates $width / $scale',
            (t) async {
          fixture.viewport(t, width, height: width == 800 ? 600 : 768);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          await fixture.seed(db);
          final original = DateTimeRange(
              start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
          final task = DesktopTaskContext()..dateRange = original..calendarDateRange = original;
          await t.pumpWidget(shell(
              order
                  ? DesktopOrderWorkbench(
                      database: db,
                      taskContext: task,
                      onNewOrder: () {},
                      onOpenOrderList: () {})
                  : DesktopOutboundCalendar(
                      database: db,
                      task: task,
                      onOpenOrder: (_) {},
                      onOpenBatch: (_) {}),
              scale: scale));
          await t.pumpAndSettle();
          if (find.byType(DesktopRangeCalendar).evaluate().isEmpty) {
            await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
            await t.pumpAndSettle();
          }
          final panel = t.widget<DesktopDatePanel>(find
              .ancestor(
                  of: find.byType(DesktopRangeCalendar),
                  matching: find.byType(DesktopDatePanel))
              .first);
          print(
              'CONFIG ${order ? 'ORDER' : 'OUTBOUND'} width=$width scale=$scale inputs=${panel.showInputs} immediate=${panel.immediateSelection}');
          expect(panel.showInputs, false);
          expect(panel.immediateSelection, false);
          expect(
              find.byKey(const ValueKey('desktop-date-start')), findsNothing);
          expect(find.byKey(const ValueKey('desktop-date-end')), findsNothing);
          final quick = find.byKey(const ValueKey('desktop-date-presets'));
          expect(quick, findsOneWidget);
          print(
              'LAYOUT calendar=${t.getSize(find.byType(DesktopRangeCalendar))} presets=${t.getRect(quick)}');
          if (scale == 1) {
            final names = ['今天', '昨日', '近7天', '本月', if (panel.allowAll) '全部'];
            final y = t
                .getTopLeft(
                    find.byKey(ValueKey('desktop-date-preset-${names.first}')))
                .dy;
            for (final name in names) {
              expect(
                  t
                      .getTopLeft(
                          find.byKey(ValueKey('desktop-date-preset-$name')))
                      .dy,
                  y);
            }
          }
          await choose(t, DateTime(2026, 6, 3));
          expect((order ? task.dateRange : task.calendarDateRange), original);
          expect(find.byKey(const ValueKey('desktop-date-selection')),
              findsNothing);
          await t
              .ensureVisible(find.byKey(const ValueKey('desktop-date-cancel')));
          await t.tap(find.byKey(const ValueKey('desktop-date-cancel')));
          await t.pumpAndSettle();
          expect((order ? task.dateRange : task.calendarDateRange), original);
          if (find.byType(DesktopRangeCalendar).evaluate().isEmpty) {
            await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
            await t.pumpAndSettle();
          }
          await choose(t, DateTime(2026, 6, 3));
          await t
              .ensureVisible(find.byKey(const ValueKey('desktop-date-apply')));
          await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
          await t.pumpAndSettle();
          expect((order ? task.dateRange : task.calendarDateRange)!.start, DateTime(2026, 6, 3));
          expect((order ? task.dateRange : task.calendarDateRange)!.end, DateTime(2026, 6, 3));
          if (find.byType(DesktopRangeCalendar).evaluate().isEmpty) {
            await t.tap(find.byKey(const ValueKey('desktop-date-calendar')));
            await t.pumpAndSettle();
          }
          await choose(t, DateTime(2026, 6, 5));
          await choose(t, DateTime(2026, 6, 2));
          expect((order ? task.dateRange : task.calendarDateRange)!.start, DateTime(2026, 6, 3));
          expect(find.textContaining('范围：'), findsNothing);
          expect(find.textContaining('单日：'), findsNothing);
          if (width == 1920 && scale == 1) {
            await captureDesktopUi(t, order ? 'order-range' : 'outbound-range');
          }
          await t
              .ensureVisible(find.byKey(const ValueKey('desktop-date-apply')));
          await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
          await t.pumpAndSettle();
          expect((order ? task.dateRange : task.calendarDateRange)!.start, DateTime(2026, 6, 2));
          expect((order ? task.dateRange : task.calendarDateRange)!.end, DateTime(2026, 6, 5));
          expect(t.takeException(), isNull);
          print(
              'BEHAVIOR ${order ? 'ORDER' : 'OUTBOUND'} cancel=unchanged single=2026-06-03 range=2026-06-02..2026-06-05');
          await fixture.close(t);
        });
      }
    }
  }
  testWidgets(
      'calendar actual clicks, third click restarts, presets are drafts',
      (t) async {
    fixture.viewport(t, 1024);
    var calls = 0;
    DateTimeRange? applied;
    await t.pumpWidget(shell(SizedBox(
        width: 320,
        child: DesktopDatePanel(
            value: DateTimeRange(
                start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4)),
            showInputs: false,
            onApply: (r) {
              applied = r;
              calls++;
            }))));
    await t.pumpAndSettle();
    await t.tap(find.text('2').last);
    await t.pumpAndSettle();
    await t.tap(find.text('5').last);
    await t.pumpAndSettle();
    expect(calls, 0);
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pumpAndSettle();
    expect(applied!.start, DateTime(2026, 6, 2));
    expect(applied!.end, DateTime(2026, 6, 5));
    await t.tap(find.text('7').last);
    await t.pumpAndSettle();
    expect(find.textContaining('单日：'), findsNothing);
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pumpAndSettle();
    expect(applied!.start, DateTime(2026, 6, 7));
    expect(applied!.end, applied!.start);
    await t.tap(find.byKey(const ValueKey('desktop-date-preset-近7天')));
    await t.pumpAndSettle();
    expect(calls, 2);
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pumpAndSettle();
    expect(applied!.duration.inDays, 6);
    expect(calls, 3);
    await t.tap(find.byKey(const ValueKey('desktop-date-preset-全部')));
    await t.pumpAndSettle();
    expect(calls, 3);
    await t.tap(find.byKey(const ValueKey('desktop-date-apply')));
    await t.pumpAndSettle();
    expect(applied, isNull);
    expect(calls, 4);
    expect(t.takeException(), isNull);
  });
}
