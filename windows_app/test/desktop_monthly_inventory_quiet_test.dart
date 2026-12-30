// ignore_for_file: avoid_print
import 'dart:ui' show PointerDeviceKind;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'desktop_monthly_report_test.dart' as monthly;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      final height = width <= 1024 ? 600.0 : 768.0;
      final label = '${width.toInt()}x${height.toInt()}-$scale';
      Future<void> size(WidgetTester t) async {
        t.view.physicalSize = Size(width, height);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.binding.setSurfaceSize(Size(width, height));
        addTearDown(() => t.binding.setSurfaceSize(null));
      }

      Widget app(Widget child) => captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: Scaffold(body: child)));

      testWidgets('monthly batch/date hover is quiet; row expands $label',
          (t) async {
        await size(t);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final id = (await monthly.seed(db)).$1;
        // A real readable batch; the product-name tooltip remains useful.
        await (db.update(db.batches)..where((b) => b.id.equals(id)))
            .write(const BatchesCompanion(actualBatch: Value('FAIAAEZ')));
        try {
          await t.pumpWidget(app(DesktopMonthlyReport(
              database: db,
              initialMonth: DateTime(2026, 7),
              onOpenOrder: (_) {})));
          await t.pumpAndSettle();
          final identity = find.byKey(ValueKey('monthly-identity-$id'));
          expect(find.descendant(of: identity, matching: find.text('FAIAAEZ')),
              findsOneWidget);
          expect(find.descendant(of: identity, matching: find.text('2027.7.1')),
              findsOneWidget);
          final tooltips = t
              .widgetList<Tooltip>(
                  find.descendant(of: identity, matching: find.byType(Tooltip)))
              .map((tip) => tip.message)
              .toList();
          expect(tooltips, contains('六神花露水清爽祛痱止痒家庭装长产品名称'));
          final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(t.getCenter(
              find.descendant(of: identity, matching: find.text('FAIAAEZ'))));
          await t.pump(const Duration(seconds: 1));
          expect(find.text('FAIAAEZ / 2027.7.1'), findsNothing);
          expect(tooltips, isNot(contains('FAIAAEZ / 2027.7.1')));
          await mouse.removePointer();
          await t.pumpAndSettle();
          await captureDesktopUi(t, 'monthly-quiet-$label');
          await t.tap(identity);
          await t.pumpAndSettle();
          expect(t.widget<Table>(find.byType(Table)).children.first.key,
              ValueKey('monthly-source-header-$id'));
          expect(t.takeException(), isNull);
          print(
              'MONTHLY_QUIET $label batch/dateVisible=true hoverDuplicate=false nameTooltipRetained=true clickExpanded=true identityWidth=${t.getSize(identity).width}');
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpAndSettle();
          await db.close();
        }
      });

      testWidgets('inventory hides zero inbound; positive inbound stays $label',
          (t) async {
        await size(t);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final product = await db.into(db.products).insert(
            ProductsCompanion.insert(
                code: '19723',
                name: '195ml上海花露水',
                boxesPerBoard: 40,
                piecesPerBox: 30));
        final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: product,
            actualBatch: 'FAIAAEZ',
            dateBatch: '2029.1.8',
            initialBoxes: 500,
            boxesPerBoard: 40));
        final order = await db.into(db.orders).insert(OrdersCompanion.insert(
            waybillNo: '1730281',
            merchantName: '蒙沙商贸',
            orderDate: DateTime(2026, 6, 22)));
        for (final entry in [
          (22, StockMovementType.orderOut, 9),
          (21, StockMovementType.orderOut, 5),
          (21, StockMovementType.inAdjust, 20)
        ]) {
          await db.into(db.stockMovements).insert(
              StockMovementsCompanion.insert(
                  batchId: batch,
                  type: entry.$2,
                  boxes: entry.$3,
                  orderId: entry.$2 == StockMovementType.orderOut
                      ? Value(order)
                      : const Value.absent(),
                  movementDate: DateTime(2026, 6, entry.$1, 12)));
        }
        try {
          await t.pumpWidget(app(DesktopInventory(database: db)));
          await t.pumpAndSettle();
          await t.tapAt(t
                  .getRect(find.byKey(ValueKey('desktop-inventory-$batch')))
                  .topLeft +
              const Offset(20, 20));
          await t.pumpAndSettle();
          final day =
              find.byKey(const PageStorageKey('inventory-day-2026-06-22'));
          await t.ensureVisible(day);
          expect(find.text('出库 9 箱 · 1 笔'), findsOneWidget);
          expect(find.textContaining('入库 0 箱'), findsNothing);
          expect(find.text('出库 5 箱 · 入库 20 箱 · 2 笔'), findsOneWidget);
          expect(find.text('1730281 · 蒙沙商贸'), findsNothing);
          await captureDesktopUi(t, 'inventory-quiet-$label');
          await t.tap(find.text('2026-06-22'));
          await t.pumpAndSettle();
          expect(find.text('1730281 · 蒙沙商贸'), findsOneWidget);
          expect(find.text('9 箱'), findsOneWidget);
          await t.tap(find.text('2026-06-22'));
          await t.pumpAndSettle();
          expect(find.text('1730281 · 蒙沙商贸'), findsNothing);
          expect(await db.select(db.stockMovements).get(), hasLength(3));
          expect(t.takeException(), isNull);
          print(
              'INVENTORY_QUIET $label summary=出库9箱/1笔 zeroInboundHidden=true positiveInbound=20 retained=true expandCollapse=true movements=3 dayWidth=${t.getSize(day).width}');
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpAndSettle();
          await db.close();
        }
      });
    }
  }
}
