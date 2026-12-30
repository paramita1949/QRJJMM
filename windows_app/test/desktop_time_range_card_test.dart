// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_date_range_apply_test.dart' show shell;

void main() {
  for (final type in ['date-range', 'time-tools']) {
    testWidgets(
        'actual canvas card $type with enlarged text keeps actions reachable',
        (t) async {
      t.view.physicalSize = const Size(1366, 768);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final workspace =
          await DesktopWorkspace.load(store: MemoryDesktopStore());
      addTearDown(workspace.dispose);
      workspace.beginEdit();
      for (final c in workspace.widgets.toList()) {
        workspace.remove(c.id);
      }
      final id = workspace.addAt(type, position: Offset.zero)!;
      workspace.place(id, const Rect.fromLTWH(0, 0, 360, 580));
      await workspace.save();
      final task = DesktopTaskContext()
        ..overviewDateRange = DateTimeRange(
            start: DateTime(2026, 6, 1), end: DateTime(2026, 6, 6));
      await t.pumpWidget(shell(
          DesktopDashboard(
              database: db,
              workspace: workspace,
              taskContext: task,
              onOpenModule: (_) {},
              onNewOrder: () {}),
          scale: 1.5));
      await t.pumpAndSettle();
      expect(find.byType(DesktopRangeCalendar), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(
          find.byKey(const ValueKey('desktop-date-draft-range')), findsNothing);
      expect(t.takeException(), isNull);
      final button = find.byKey(const ValueKey('desktop-date-apply'));
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      expect(
          task.overviewDateRange,
          DateTimeRange(
              start: DateTime(2026, 6, 1), end: DateTime(2026, 6, 6)));
      expect(t.takeException(), isNull);
      print(
          'ACTUAL_CARD=$type;TEXT_SCALE=1.5;APPLY_REACHABLE=true;DRAFT_PRESERVED=true');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }
}
