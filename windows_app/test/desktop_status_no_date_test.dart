// ignore_for_file: avoid_print
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  for (final (type, status) in [
    ('pending-orders', OrderStatus.pending),
    ('picked-orders', OrderStatus.picked)
  ]) {
    testWidgets(
        '$type counts all dates and opens unrestricted matching details',
        (t) async {
      t.view.physicalSize = const Size(1440, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final w = await DesktopWorkspace.load(store: MemoryDesktopStore());
      final task = DesktopTaskContext();
      final range =
          DateTimeRange(start: DateTime(2026, 7, 3), end: DateTime(2026, 7, 3));
      task.overviewDateRange = range;
      await t.runAsync(() async {
        for (final day in [DateTime(2025, 1, 1), DateTime(2026, 7, 3)]) {
          await db.into(db.orders).insert(OrdersCompanion.insert(
              waybillNo: '$type-${day.year}',
              merchantName: '测试客户',
              orderDate: day,
              createdAt: Value(day),
              status: Value(status)));
        }
        await db.into(db.orders).insert(OrdersCompanion.insert(
            waybillNo: 'done',
            merchantName: '测试客户',
            orderDate: DateTime(2025, 1, 1),
            createdAt: Value(DateTime(2025, 1, 1)),
            status: const Value(OrderStatus.done)));
      });
      String? opened;
      Widget app(String id) => MaterialApp(
          home: Scaffold(
              body: DesktopDashboard(
                  key: ValueKey(id),
                  database: db,
                  workspace: w,
                  taskContext: task,
                  onNewOrder: () {},
                  onOpenModule: (module) => opened = module)));
      Future<void> settle() async {
        for (var i = 0; i < 3; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)));
          await t.pumpAndSettle();
        }
      }

      await t.pumpWidget(app('first'));
      await settle();
      final metric = find.byKey(ValueKey('desktop-overview-value-$type'));
      print('ALL_DATE_CARD=$type;VALUE=${t.widget<Text>(metric).data}');
      expect(t.widget<Text>(metric).data, '2 单');
      final card = find.byKey(ValueKey('canvas-card-$type'));
      expect(find.descendant(of: card, matching: find.text('2026-07-03')),
          findsNothing);
      task.overviewDateRange =
          DateTimeRange(start: DateTime(2024, 1, 1), end: DateTime(2024, 1, 1));
      await t.pumpWidget(app('first'));
      await settle();
      expect(t.widget<Text>(metric).data, '2 单');
      expect(
          t
              .widget<Text>(find
                  .byKey(const ValueKey('desktop-overview-value-new-orders')))
              .data,
          '0 单');
      task.urgentOnly = true;
      task.exceptionOnly = true;
      task.pickedOnly = true;
      task.orderRule = 3;
      await t.tap(metric);
      await settle();
      print(
          'ALL_DATE_LINK=$type;DATE=${task.dateRange};STATUS=${task.orderStatus};MODULE=$opened');
      expect(opened, 'order-list');
      expect(task.dateRange, isNull);
      expect(task.orderStatus, status.index);
      expect(task.urgentOnly, false);
      expect(task.exceptionOnly, false);
      expect(task.pickedOnly, false);
      expect(task.orderRule, 0);
      final rows = await t.runAsync(() => DesktopData(db)
          .watchOrders(
              range: task.dateRange,
              status: OrderStatus.values[task.orderStatus!],
              createdDate: task.orderCreatedDate)
          .first);
      expect(rows!.length, 2);
      await t.pumpWidget(app('returned'));
      await settle();
      expect(
          t
              .widget<DesktopDateControl>(find.byType(DesktopDateControl).first)
              .value,
          DateTimeRange(
              start: DateTime(2024, 1, 1), end: DateTime(2024, 1, 1)));
      expect(t.widget<Text>(metric).data, '2 单');
      await t.runAsync(() async {
        await (db.update(db.orders)
              ..where((o) => o.waybillNo.equals('$type-2025')))
            .write(const OrdersCompanion(status: Value(OrderStatus.done)));
      });
      await settle();
      print('LIVE_ALL_DATE_CARD=$type;VALUE=${t.widget<Text>(metric).data}');
      expect(t.widget<Text>(metric).data, '1 单');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      w.dispose();
      await t.runAsync(db.close);
    });
  }
}
