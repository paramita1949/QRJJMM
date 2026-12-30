// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('independent module dates survive navigation $width/$scale',
          (t) async {
        t.view.physicalSize = Size(width, 768);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final workspace =
            await DesktopWorkspace.load(store: MemoryDesktopStore());
        addTearDown(workspace.dispose);
        final orders = DateTimeRange(
            start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 3));
        final home = DateTimeRange(
            start: DateTime(2026, 12, 24), end: DateTime(2026, 12, 30));
        final inventory = DateTimeRange(
            start: DateTime(2026, 4, 1), end: DateTime(2026, 4, 2));
        final task = DesktopTaskContext()
          ..dateRange = orders
          ..overviewDateRange = home
          ..inventoryRange = inventory;
        Widget app(Widget child) => MaterialApp(
            theme: ThemeData(useMaterial3: true),
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(body: child));
        Widget dashboard() => DesktopDashboard(
            database: db,
            workspace: workspace,
            taskContext: task,
            onNewOrder: () {},
            onOpenModule: task.open);
        await t.pumpWidget(app(dashboard()));
        await t.pumpAndSettle();
        final control = find.descendant(
            of: find.byKey(const ValueKey('desktop-overview-dates')),
            matching: find.byType(DesktopDateControl));
        expect(t.widget<DesktopDateControl>(control).value, home);
        final changed = DateTimeRange(
            start: DateTime(2027, 1, 1), end: DateTime(2027, 1, 7));
        t.widget<DesktopDateControl>(control).onChanged(changed);
        await t.pumpAndSettle();
        expect(task.overviewDateRange, changed);
        expect(task.dateRange, orders);
        expect(task.inventoryRange, inventory);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        task.open('orders');
        await t.pumpWidget(app(DesktopOrderWorkbench(
            database: db,
            taskContext: task,
            onNewOrder: () {},
            onOpenOrderList: () {})));
        await t.pumpAndSettle();
        expect(
            t
                .widget<DesktopDatePanel>(find.byType(DesktopDatePanel).first)
                .value,
            orders);
        final orderChanged = DateTimeRange(
            start: DateTime(2026, 2, 1), end: DateTime(2026, 2, 9));
        t
            .widget<DesktopDatePanel>(find.byType(DesktopDatePanel).first)
            .onApply(orderChanged);
        await t.pumpAndSettle();
        expect(task.dateRange, orderChanged);
        expect(task.overviewDateRange, changed);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        task.open('calendar');
        await t.pumpWidget(app(DesktopOutboundCalendar(
            database: db,
            task: task,
            onOpenOrder: (_) {},
            onOpenBatch: (_) {},
            preferenceStore: MemoryDesktopStore())));
        await t.pumpAndSettle();
        if (width < 1100) {
          await t.tap(find.byKey(const ValueKey('desktop-calendar-time')));
          await t.pumpAndSettle();
        }
        final panel = find.byType(DesktopDatePanel).last;
        final initial = t.widget<DesktopDatePanel>(panel).value;
        expect(initial, isNot(orderChanged));
        expect(initial, isNot(changed));
        final calendar = DateTimeRange(
            start: DateTime(2026, 3, 1), end: DateTime(2026, 3, 3));
        t.widget<DesktopDatePanel>(panel).onApply(calendar);
        await t.pumpAndSettle();
        expect(task.dateRange, orderChanged);
        expect(task.overviewDateRange, changed);
        expect(task.inventoryRange, inventory);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        task.open('home');
        await t.pumpWidget(app(dashboard()));
        await t.pumpAndSettle();
        expect(t.widget<DesktopDateControl>(control).value, changed);
        task.dateRange = null;
        await t.pumpWidget(app(dashboard()));
        await t.pumpAndSettle();
        expect(t.widget<DesktopDateControl>(control).value, changed);
        await t.tap(
            find.byKey(const ValueKey('desktop-overview-value-new-orders')));
        await t.pumpAndSettle();
        expect(task.dateRange, isNull);
        expect(task.overviewDateRange, changed);
        expect(t.takeException(), isNull);
        print([
          'MODULE_DATES',
          width,
          scale,
          'home2027Jan1-7/ordersFeb1-9/calendarMar1-3 independent, drilldown preserves others'
        ]);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      });
    }
  }
}
