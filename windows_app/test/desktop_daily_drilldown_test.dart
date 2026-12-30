// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final custom in [false, true]) {
    testWidgets(
        'small default or dedicated report expands without altering saved layout $custom',
        (t) async {
      t.view.physicalSize = const Size(1440, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: '20148', name: '测试产品', boxesPerBoard: 40, piecesPerBox: 12));
      final batches = <int>[];
      for (final batch in ['BATCH-A', 'BATCH-B']) {
        batches.add(await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: p,
            actualBatch: batch,
            dateBatch: '2029.9.25',
            initialBoxes: 100,
            boxesPerBoard: 40)));
      }
      final orders = <int>[];
      for (final name in ['商家甲', '商家乙']) {
        orders.add(await db.into(db.orders).insert(OrdersCompanion.insert(
            waybillNo: 'WB-${orders.length + 1}',
            merchantName: name,
            orderDate: DateTime(2026, 1, 1))));
      }
      for (final e in [(0, 0, 4), (0, 1, 3), (1, 0, 3)]) {
        await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            batchId: batches[e.$2],
            orderId: Value(orders[e.$1]),
            type: StockMovementType.orderOut,
            boxes: e.$3,
            movementDate: DateTime(2026, 6, 4, 14)));
      }
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batches.first,
          orderId: Value(orders.first),
          type: StockMovementType.orderOut,
          boxes: 99,
          movementDate: DateTime(2026, 6, 5)));
      final store = MemoryDesktopStore();
      if (custom) {
        store.documents['workspace'] = jsonEncode({
          'schemaVersion': 2,
          'preset': 'c',
          'canvasWidths': {'c': 1440},
          'layouts': {
            'c': [
              {
                'id': 'daily-report',
                'type': 'daily-report',
                'rect': {'x': 24, 'y': 24, 'w': 336, 'h': 620}
              },
              {
                'id': 'date-range',
                'type': 'date-range',
                'rect': {'x': 1100, 'y': 24, 'w': 320, 'h': 560}
              }
            ]
          }
        });
      }
      final w = await DesktopWorkspace.load(store: store);
      final original = jsonEncode(w.savedDocument);
      final task = DesktopTaskContext()
        ..overviewDateRange = DateTimeRange(
            start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
      Widget app() => captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopDashboard(
                  database: db,
                  workspace: w,
                  taskContext: task,
                  onOpenModule: (_) {},
                  onNewOrder: () {}))));
      addTearDown(() async {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        w.dispose();
        await db.close();
      });
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      final card = find.byKey(const ValueKey('canvas-card-daily-report'));
      final before = t.getRect(card);
      await t
          .tap(find.descendant(of: card, matching: find.text('20148')).first);
      await t.pumpAndSettle();
      final details = find.byKey(const ValueKey('desktop-daily-source-orders'));
      print('DAILY_EXPANDED=${details.evaluate().length};CUSTOM=$custom');
      expect(details, findsOneWidget);
      expect(find.descendant(of: details, matching: find.text('WB-1')),
          findsOneWidget);
      expect(find.descendant(of: details, matching: find.text('商家甲')),
          findsOneWidget);
      expect(find.descendant(of: details, matching: find.text('4')),
          findsOneWidget);
      expect(find.descendant(of: details, matching: find.text('3')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-daily-source-total')),
          findsOneWidget);
      expect(
          t
              .widget<Text>(
                  find.byKey(const ValueKey('desktop-daily-source-total')))
              .data,
          '7 箱');
      await captureDesktopUi(t, 'daily-drilldown-$custom');
      await t.tap(find.descendant(
          of: card,
          matching: find.text('BATCH-A')));
      await t.pumpAndSettle();
      expect(
          t
              .widget<Text>(
                  find.byKey(const ValueKey('desktop-daily-source-total')))
              .data,
          '7 箱');
      await t.tap(find.byKey(const ValueKey('desktop-daily-all-batches')));
      await t.pumpAndSettle();
      expect(
          t
              .widget<Text>(
                  find.byKey(const ValueKey('desktop-daily-source-total')))
              .data,
          '10 箱');
      await t.tap(find.descendant(
          of: card,
          matching: find.text('BATCH-A')));
      await t.pumpAndSettle();
      task.overviewDateRange =
          DateTimeRange(start: DateTime(2026, 6, 5), end: DateTime(2026, 6, 5));
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(
          t
              .widget<Text>(
                  find.byKey(const ValueKey('desktop-daily-source-total')))
              .data,
          '99 箱');
      await t.tap(find.byKey(const ValueKey('desktop-daily-back')));
      await t.pumpAndSettle();
      expect(details, findsNothing);
      expect(t.getRect(card), before);
      expect(jsonEncode(w.savedDocument), original);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
