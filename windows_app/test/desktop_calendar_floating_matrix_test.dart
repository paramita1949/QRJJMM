// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      for (final height in [600.0, 768.0]) {
        testWidgets('floating matrix $width / $height / $scale', (t) async {
          fixture.viewport(t, width, height: height);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final (order, _) = await fixture.seed(db);
          final task = DesktopTaskContext()
            ..calendarDateRange = DateTimeRange(
                start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4))
            ..calendarSelectedOrderId = order;
          await t.pumpWidget(captureUi(MaterialApp(
              theme: desktopCaptureTheme,
              builder: (c, w) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: w!),
              home: Scaffold(
                  body: DesktopOutboundCalendar(
                      database: db,
                      task: task,
                      onOpenOrder: (_) {},
                      onOpenBatch: (_) {})))));
          await t.pumpAndSettle();
          final panel = fixture.key('calendar-floating-panel');
          expect(panel, findsOneWidget);
          final before = t.getRect(panel);
          await t.drag(
              fixture.key('calendar-panel-resize-right'), const Offset(-80, 0));
          await t.pumpAndSettle();
          expect(t.getSize(panel).width, lessThanOrEqualTo(before.width));
          await t.tap(find.byTooltip('展开或收窄关联面板'));
          await t.pumpAndSettle();
          final rect = t.getRect(panel);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(width));
          expect(rect.bottom, lessThanOrEqualTo(height));
          final scroll = fixture.key('calendar-panel-scroll');
          await t.drag(scroll, const Offset(0, -350));
          await t.pumpAndSettle();
          expect(task.calendarSelectedOrderId, order);
          expect(t.takeException(), isNull);
          print(
              'FLOAT_MATRIX window=$width/$height scale=$scale panel=${rect.size} rightResize=true expandButton=true scroll=true contextPreserved=true');
          if (width == 1366 && height == 768 && scale == 1) {
            await captureDesktopUi(t, 'refinement-floating-expanded');
          }
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(panel, findsNothing);
          await fixture.close(t);
        });
      }
    }
  }
}
