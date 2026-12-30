// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_new_order.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      for (final height in [600.0, 768.0]) {
        testWidgets('single day and product batch boxes $width/$scale/$height',
            (t) async {
          await t.binding.setSurfaceSize(Size(width, height));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final p = await db.into(db.products).insert(ProductsCompanion.insert(
              code: '72067',
              name: '六神花露水195ML',
              boxesPerBoard: 40,
              piecesPerBox: 30));
          final p2 = await db.into(db.products).insert(ProductsCompanion.insert(
              code: '20854',
              name: '第二产品',
              boxesPerBoard: 20,
              piecesPerBox: 12));
          final ids = <int>[];
          for (var i = 0; i < 9; i++) {
            ids.add(await db.into(db.batches).insert(BatchesCompanion.insert(
                productId: p,
                actualBatch: 'B-$i',
                dateBatch: '2029.9.$i',
                initialBoxes: 100,
                boxesPerBoard: 40)));
          }
          final foreign = await db.into(db.batches).insert(
              BatchesCompanion.insert(
                  productId: p2,
                  actualBatch: 'OTHER',
                  dateBatch: '2029.8.1',
                  initialBoxes: 100,
                  boxesPerBoard: 20));
          final task = DesktopTaskContext()
            ..drafts['new-order'] = <String, Object?>{
              'number': 'WB-NEW',
              'merchant': '测试门店',
              'date': DateTime(2026, 12, 30),
              'product': p,
              'search': '72067 · 六神花露水195ML',
              'boxes': '10'
            };
          Widget app() => captureUi(MaterialApp(
              theme: desktopCaptureTheme,
              builder: (c, child) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: DesktopNewOrderWorkspace(
                      database: db, task: task, onCreated: (_) {}))));
          await t.pumpWidget(app());
          await t.pumpAndSettle();
          final date = find.byKey(const ValueKey('new-order-date'));
          await t.ensureVisible(date);
          await t.tap(date);
          await t.pumpAndSettle();
          final popup = find.byKey(const ValueKey('desktop-single-date-popup'));
          expect(popup, findsOneWidget);
          expect(find.text('开始日期'), findsNothing);
          expect(find.text('结束日期'), findsNothing);
          expect(find.text('近7天'), findsNothing);
          expect(find.byType(Dialog), findsNothing);
          for (final barrier
              in t.widgetList<ModalBarrier>(find.byType(ModalBarrier))) {
            expect(barrier.color, isNull,
                reason: 'Anchored menu must not dim the page');
          }
          final popupRect = t.getRect(popup), anchor = t.getRect(date);
          expect(popupRect.left, closeTo(anchor.left, 1));
          expect(popupRect.top, greaterThanOrEqualTo(anchor.bottom));
          expect(popupRect.top - anchor.bottom, lessThan(20));
          expect(popupRect.right, lessThanOrEqualTo(width));
          expect(popupRect.bottom, lessThanOrEqualTo(height));
          final picker = find.byType(CalendarDatePicker);
          await t.tap(find
              .descendant(of: picker, matching: find.text('17'))
              .hitTestable());
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect((task.drafts['new-order'] as Map)['date'],
              DateTime(2026, 12, 17));
          await t.tap(date);
          await t.pumpAndSettle();
          await t.tapAt(Offset(width - 10, height - 10));
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect((task.drafts['new-order'] as Map)['date'],
              DateTime(2026, 12, 17));
          await t.tap(date);
          await t.pumpAndSettle();
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect((task.drafts['new-order'] as Map)['date'],
              DateTime(2026, 12, 17));
          final rows = find.byKey(const ValueKey('new-order-batch-rows'));
          await t.ensureVisible(rows);
          await t.pumpAndSettle();
          expect(find.byKey(ValueKey('new-order-batch-row-$foreign')),
              findsNothing);
          final target =
              find.byKey(ValueKey('new-order-batch-row-${ids.last}'));
          if (target.evaluate().isEmpty) {
            final scroll = t.state<ScrollableState>(find
                .descendant(of: rows, matching: find.byType(Scrollable))
                .first);
            scroll.position.jumpTo(scroll.position.maxScrollExtent);
            await t.pumpAndSettle();
          }
          await t.ensureVisible(target);
          await t.tap(target);
          await t.pumpAndSettle();
          final quantity = find.byKey(const ValueKey('new-order-boxes'));
          await t.ensureVisible(quantity);
          await t.enterText(quantity, '10');
          expect(find.text('箱数'), findsWidgets);
          expect(find.text('产品 / 批号 / 日期'), findsNothing);
          expect((task.drafts['new-order'] as Map)['batch'], ids.last);
          final keep = find.byKey(const ValueKey('new-order-continue'));
          await t.ensureVisible(keep);
          await t.tap(keep);
          await t.pumpAndSettle();
          expect((await db.select(db.orderItems).get()).single.boxes, 10);
          expect(
              (await db.select(db.orderItems).get()).single.batchId, ids.last);
          expect((await db.select(db.orders).get()).single.orderDate,
              DateTime(2026, 12, 17));
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          await t.pumpWidget(app());
          await t.pumpAndSettle();
          expect((task.drafts['new-order'] as Map)['product'], p);
          expect((task.drafts['new-order'] as Map)['orderId'], isNotNull);
          final again = find.byKey(ValueKey('new-order-batch-row-${ids.last}'));
          if (again.evaluate().isEmpty) {
            await t.ensureVisible(rows);
            final scroll = t.state<ScrollableState>(find
                .descendant(of: rows, matching: find.byType(Scrollable))
                .first);
            scroll.position.jumpTo(scroll.position.maxScrollExtent);
            await t.pumpAndSettle();
          }
          await t.ensureVisible(again);
          await t.tap(again);
          await t.pumpAndSettle();
          await t.ensureVisible(quantity);
          await t.enterText(quantity, '1000');
          await t.ensureVisible(keep);
          await t.tap(keep);
          await t.pumpAndSettle();
          expect((await db.select(db.orderItems).get()).single.boxes, 10);
          expect(find.textContaining('库存不足'), findsWidgets);
          await t.enterText(quantity, '5');
          final next = find.byKey(const ValueKey('new-order-save'));
          await t.ensureVisible(next);
          await t.tap(next);
          await t.pumpAndSettle();
          expect((await db.select(db.orderItems).get()).single.boxes, 15);
          expect(task.drafts['new-order'], isNull);
          expect(await db.select(db.stockMovements).get(), isEmpty);
          print([
            'NEW_ORDER',
            width,
            scale,
            height,
            'date-popup',
            popupRect,
            'date-anchor',
            anchor,
            'boxes10+5',
            'batch',
            ids.last,
            'draft-retained'
          ]);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        });
      }
    }
  }
  testWidgets(
      'product change resets batch and legacy pieces draft converts exactly',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P1', name: '产品一', boxesPerBoard: 40, piecesPerBox: 12));
    final p2 = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P2', name: '产品二', boxesPerBoard: 20, piecesPerBox: 30));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'B1',
        dateBatch: '2029.9.1',
        initialBoxes: 100,
        boxesPerBoard: 40));
    final b2 = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p2,
        actualBatch: 'B2',
        dateBatch: '2029.9.2',
        initialBoxes: 100,
        boxesPerBoard: 20));
    final task = DesktopTaskContext()
      ..drafts['new-order'] = <String, Object?>{
        'number': 'LEGACY',
        'merchant': '门店',
        'batch': b,
        'pieces': '120'
      };
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopNewOrderWorkspace(
                database: db, task: task, onCreated: (_) {})))));
    await t.pumpAndSettle();
    final quantity = find.byKey(const ValueKey('new-order-boxes'));
    expect(t.widget<TextField>(quantity).controller!.text, '10');
    expect((task.drafts['new-order'] as Map)['product'], p);
    await captureDesktopUi(t, 'new-order-product-batch-boxes');
    await t.ensureVisible(find.byKey(const ValueKey('new-order-date')));
    await t.tap(find.byKey(const ValueKey('new-order-date')));
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'new-order-single-date');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    final product = find.byKey(const ValueKey('new-order-product'));
    await t.ensureVisible(product);
    await t.tap(find.descendant(of: product, matching: find.byType(TextField)));
    await t.enterText(
        find.descendant(of: product, matching: find.byType(TextField)), 'P2');
    await t.pumpAndSettle();
    await t.tap(find.text('P2 · 产品二').last);
    await t.pumpAndSettle();
    expect((task.drafts['new-order'] as Map)['batch'], isNull);
    expect((task.drafts['new-order'] as Map)['product'], p2);
    expect(find.byKey(ValueKey('new-order-batch-row-$b')), findsNothing);
    expect(find.byKey(ValueKey('new-order-batch-row-$b2')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
