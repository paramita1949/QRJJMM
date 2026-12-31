// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_new_order.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [
    800.0,
    840.0,
    887.0,
    888.0,
    899.0,
    900.0,
    1024.0,
    1366.0,
    1440.0,
    1920.0
  ]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      for (final height in [600.0, 768.0]) {
        testWidgets(
            'bounded order and inventory width=$width text=$scale${height == 768 ? '' : ' height=$height'}',
            (t) async {
          t.view.physicalSize = Size(width, height);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          final product = await db.into(db.products).insert(
              ProductsCompanion.insert(
                  code: '20148',
                  name: '六神喷雾花露水180毫升测试长名称',
                  boxesPerBoard: 40,
                  piecesPerBox: 12));
          final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
              productId: product,
              actualBatch: 'FCZAGEZ-LONG',
              dateBatch: '2029.9.25',
              initialBoxes: 100,
              boxesPerBoard: 40,
              location: const Value('4楼-C-A'),
              locationImages: const Value(
                  '["iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="]')));
          final order = await db.into(db.orders).insert(OrdersCompanion.insert(
              waybillNo: 'TEST-ORDER-42',
              merchantName: '测试商家',
              orderDate: DateTime(2027, 1, 2)));
          await db.into(db.stockMovements).insert(
              StockMovementsCompanion.insert(
                  batchId: batch,
                  orderId: Value(order),
                  movementDate: DateTime(2027, 1, 2),
                  type: StockMovementType.orderOut,
                  boxes: 10));
          final task = DesktopTaskContext();
          Widget app(Widget child) => captureUi(MaterialApp(
              theme: desktopCaptureTheme,
              builder: (c, w) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: w!),
              home: Scaffold(body: child)));
          await t.pumpWidget(app(DesktopNewOrderWorkspace(
              database: db, task: task, onCreated: (_) {})));
          await t.pumpAndSettle();
          expect(
              t.getSize(find.byKey(const ValueKey('desktop-new-order'))).width,
              lessThanOrEqualTo(640));
          await t.enterText(
              find.byKey(const ValueKey('new-order-number')), 'DRAFT-123');
          t.view.physicalSize = Size(width == 800 ? 1920 : 800, height);
          await t.pumpAndSettle();
          expect(
              t
                  .widget<TextField>(
                      find.byKey(const ValueKey('new-order-number')))
                  .controller!
                  .text,
              'DRAFT-123');
          expect(t.takeException(), isNull);
          t.view.physicalSize = Size(width, height);
          final openedOrders = <int>[];
          final editedBatches = <int>[];
          await t.pumpWidget(app(DesktopInventory(
              database: db,
              task: task,
              onOpenOrders: openedOrders.add,
              onEditBase: editedBatches.add)));
          await t.pumpAndSettle();
          expect(find.byKey(const ValueKey('desktop-inventory-stocktake')),
              findsOneWidget);
          expect(find.byKey(const ValueKey('inventory-header-piecesPerBox')),
              findsOneWidget);
          expect(find.byKey(const ValueKey('inventory-header-boxesPerBoard')),
              findsOneWidget);
          await t.tapAt(t
                  .getRect(find.byKey(const ValueKey('desktop-inventory-1')))
                  .topLeft +
              const Offset(20, 20));
          await t.pumpAndSettle();
          expect(find.text('每箱  12 件'), findsNothing);
          expect(find.text('每板  40 箱'), findsNothing);
          expect(find.textContaining('整板 / 零散'), findsNothing);
          expect(find.byKey(const ValueKey('location-preview-main')),
              findsOneWidget);
          expect(find.text('历史库存 / 订单流水'), findsOneWidget);
          expect(find.text('累计出库 10 箱'), findsOneWidget);
          expect(find.textContaining('累计入库'), findsNothing);
          final day =
              find.byKey(const PageStorageKey('inventory-day-2027-01-02'));
          await t.ensureVisible(day);
          await t.tap(day);
          await t.pumpAndSettle();
          expect(find.text('TEST-ORDER-42 · 测试商家'), findsOneWidget);
          expect(find.text('10 箱'), findsOneWidget);
          final detail =
              find.byKey(const ValueKey('desktop-inventory-context'));
          final detailSize = t.getSize(detail);
          expect(
              detailSize.width, closeTo(width >= 900 ? 340 : width - 32, .01));
          expect(detailSize.height, lessThan(height));
          expect(task.inventorySelectedBatch, batch);
          expect(find.text('库位  4楼-C-A'), findsNothing);
          final ordersButton =
              find.byKey(ValueKey('inventory-related-orders-$batch'));
          final editButton =
              find.byKey(ValueKey('inventory-edit-batch-$batch'));
          await t.ensureVisible(ordersButton);
          await t.tap(ordersButton);
          await t.pumpAndSettle();
          await t.ensureVisible(editButton);
          await t.tap(editButton);
          await t.pumpAndSettle();
          expect(openedOrders, [batch]);
          expect(editedBatches, [batch]);
          final photos = find.byKey(const ValueKey('location-preview-main'));
          await t.ensureVisible(photos);
          await t.tap(photos);
          await t.pumpAndSettle();
          expect(find.text('库位图片 1/1'), findsOneWidget);
          await t.pageBack();
          await t.pumpAndSettle();
          expect(detail, findsOneWidget);
          expect(task.inventorySelectedBatch, batch);
          t.view.physicalSize = Size(width < 900 ? 1920 : 800, height);
          await t.pumpAndSettle();
          expect(detail, findsOneWidget);
          expect(task.inventorySelectedBatch, batch);
          expect(t.takeException(), isNull);
          t.view.physicalSize = Size(width, height);
          await t.pumpAndSettle();
          if (height == 768 && scale == 1 && (width == 800 || width == 1920)) {
            await captureDesktopUi(t, 'inventory-detail-$width');
          }
          print('INVENTORY_LAYOUT width=$width height=$height text=$scale '
              'detail=${detailSize.width}x${detailSize.height} '
              'orders=true edit=true photoViewer=true selectionAcrossBreakpoint=true');
          await t.enterText(
              find.byKey(const ValueKey('desktop-inventory-search')), 'NONE');
          await t.pumpAndSettle();
          expect(find.byKey(const ValueKey('desktop-inventory-context')),
              findsNothing);
          expect(t.takeException(), isNull);
          print(
              'LAYOUT_MATRIX width=$width text=$scale order<=640 inventoryDetail<=400 draftPreserved=true filterContextCleared=true');
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpAndSettle();
          await db.close();
        });
      }
    }
  }
  for (final width in [800.0, 847.0, 848.0, 1024.0, 1920.0]) {
    testWidgets('daily source stays compact across breakpoint $width',
        (t) async {
      t.view.physicalSize = Size(width, 768);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final product = await db.into(db.products).insert(
          ProductsCompanion.insert(
              code: '20148', name: '测试品', boxesPerBoard: 40, piecesPerBox: 12));
      final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: product,
          actualBatch: 'FCZAGEZ',
          dateBatch: '2029.9.25',
          initialBoxes: 100,
          boxesPerBoard: 40));
      final order = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'WB-123',
          merchantName: '这是一个需要合理换行的长名称商家',
          orderDate: DateTime(2026, 6, 4)));
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch,
          type: StockMovementType.orderOut,
          boxes: 5,
          movementDate: DateTime(2026, 6, 4)));
      await db
          .customStatement('UPDATE stock_movements SET order_id=?', [order]);
      final workspace =
          await DesktopWorkspace.load(store: MemoryDesktopStore());
      final task = DesktopTaskContext()
        ..overviewDateRange = DateTimeRange(
            start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopDashboard(
                  database: db,
                  workspace: workspace,
                  taskContext: task,
                  onOpenModule: (_) {},
                  onNewOrder: () {})))));
      await t.pumpAndSettle();
      await t.tap(find.descendant(
          of: find.byKey(const ValueKey('canvas-card-daily-report')),
          matching: find.text('5')));
      await t.pumpAndSettle();
      final source = find.byKey(const ValueKey('desktop-daily-source-orders'));
      expect(source, findsOneWidget);
      expect(t.getSize(source).width, lessThanOrEqualTo(640));
      expect(find.text('WB-123'), findsOneWidget);
      expect(find.text('5 箱'), findsWidgets);
      expect(find.byKey(const ValueKey('canvas-card-daily-report')).hitTestable(), findsOneWidget);
      expect(find.text('返回工作台'), findsNothing);
      await captureDesktopUi(t, 'daily-compact-$width');
      expect(t.takeException(), isNull);
      print(
          'DAILY_LAYOUT width=$width source<=640 rowClick=true returnContext=true');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      workspace.dispose();
      await db.close();
    });
  }
}
