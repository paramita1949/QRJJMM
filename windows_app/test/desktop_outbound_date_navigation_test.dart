// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1099.0, 1100.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('outbound previous/next at $width/$scale', (t) async {
        await t.binding.setSurfaceSize(Size(width, 768));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final task = DesktopTaskContext()
          ..calendarDateRange = DateTimeRange(
              start: DateTime(2026, 6, 30), end: DateTime(2026, 7, 2));
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: DesktopOutboundCalendar(
                    database: db,
                    task: task,
                    onOpenOrder: (_) {},
                    onOpenBatch: (_) {})))));
        await t.pumpAndSettle();
        Future<void> open() async {
          if (width < 1100) {
            await t.tap(find.byKey(const ValueKey('desktop-calendar-time')));
            await t.pumpAndSettle();
          }
        }

        await open();
        expect(find.text('向前'), findsOneWidget);
        expect(find.text('向后'), findsOneWidget);
        await t
            .ensureVisible(find.byKey(const ValueKey('desktop-date-next-day')));
        await t.tap(find.byKey(const ValueKey('desktop-date-next-day')));
        await t.pumpAndSettle();
        expect(task.calendarDateRange!.start, DateTime(2026, 7, 1));
        expect(task.calendarDateRange!.end, DateTime(2026, 7, 3));
        await open();
        await t.ensureVisible(
            find.byKey(const ValueKey('desktop-date-previous-day')));
        await t.tap(find.byKey(const ValueKey('desktop-date-previous-day')));
        await t.pumpAndSettle();
        expect(task.calendarDateRange!.start, DateTime(2026, 6, 30));
        expect(task.calendarDateRange!.end, DateTime(2026, 7, 2));
        expect(t.takeException(), isNull);
        if (width == 1440 && scale == 1) {
          await captureDesktopUi(t, 'outbound-day-navigation');
        }
        print('OUTBOUND_NAV width=$width scale=$scale next=2026-07-01..03 '
            'previous=2026-06-30..07-02 rangeLengthPreserved=true');
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      });
    }
  }
}
