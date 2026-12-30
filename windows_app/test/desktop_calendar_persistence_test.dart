// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('moved panel remembers position after close and reopen',
      (t) async {
    fixture.viewport(t, 1920);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (order, _) = await fixture.seed(db);
    final task = DesktopTaskContext()
      ..calendarDateRange =
          DateTimeRange(start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4))
      ..calendarSelectedOrderId = order;
    await t.pumpWidget(captureUi(MaterialApp(
      theme: desktopCaptureTheme,
      home: Scaffold(
          body: DesktopOutboundCalendar(
        database: db,
        task: task,
        onOpenOrder: (_) {},
        onOpenBatch: (_) {},
      )),
    )));
    await t.pumpAndSettle();
    final panel = fixture.key('calendar-floating-panel');
    final initial = t.getRect(panel);
    await t.drag(fixture.key('calendar-panel-drag'), const Offset(-180, 0));
    await t.pumpAndSettle();
    final moved = t.getRect(panel);
    expect(moved.left, closeTo(initial.left - 180, .1));
    await t.tap(find.byTooltip('关闭关联详情'));
    await t.pumpAndSettle();
    expect(panel, findsNothing);
    final row = fixture.key('calendar-row-surface-0');
    await t.tapAt(t.getTopLeft(row) + const Offset(20, 20));
    await t.pumpAndSettle();
    final reopened = t.getRect(panel);
    print('PERSISTENCE initial=$initial moved=$moved reopened=$reopened');
    expect(reopened, moved);
    await captureDesktopUi(t, 'calendar-persisted-position');
    await fixture.close(t);
  });
}
