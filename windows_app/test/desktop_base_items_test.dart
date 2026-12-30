import 'desktop_navigation_helper.dart';
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_base.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  late AppDatabase db;
  late DesktopWorkspaceCollection c;
  late DesktopPreferences prefs;
  late int product, batch, order;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    c = await DesktopWorkspaceCollection.load(store: store);
    prefs = await DesktopPreferences.load(store: store);
    product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'LS-01', name: '六神测试品', piecesPerBox: 12, boxesPerBoard: 40));
    batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'BATCH01',
        dateBatch: '261218',
        initialBoxes: 100,
        boxesPerBoard: 40,
        location: const Value('A01'),
        remark: const Value('旧资料备注')));
    order = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'WB-01',
        merchantName: '测试商家',
        orderDate: DateTime(2026, 12, 18)));
  });
  tearDown(() async {
    c.dispose();
    prefs.dispose();
    await db.close();
  });
  Widget app() => MaterialApp(
      home: DesktopShell(
          database: db,
          preferences: prefs,
          workspaces: c,
          onPrepareImport: () async {},
          onImportCompleted: ({bool seedIfEmpty = false}) async {}));
  Future<void> start(WidgetTester t, {double width = 1600}) async {
    t.view.physicalSize = Size(width, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
  }

  Future<void> stop(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  }

  Future<void> input(WidgetTester t, String name, String value) async {
    final finder = find.byKey(ValueKey('base-$name'));
    await t.ensureVisible(finder);
    await t.enterText(finder, value);
  }

  testWidgets('base product catalog shows long Chinese names on multiple lines',
      (t) async {
    const longName = '六神喷雾止痒花露水长名称展示完整性验证';
    final longProduct = await db.into(db.products).insert(
        ProductsCompanion.insert(
            code: '20379',
            name: longName,
            piecesPerBox: 12,
            boxesPerBoard: 40));
    await start(t);
    await t.tap(find.byKey(const ValueKey('desktop-nav-base')));
    await t.pumpAndSettle();
    final catalog = find.byKey(const ValueKey('base-product-catalog'));
    expect(t.getSize(catalog).width, 248);
    final name = find.descendant(
        of: find.byKey(ValueKey('base-product-$longProduct')),
        matching: find.text(longName));
    expect(t.widget<Text>(name).maxLines, 3);
    expect(find.byTooltip(longName), findsOneWidget);
    await stop(t);
  });

  testWidgets(
      'base edit keeps receipt and stock while updating layer, remark and batch',
      (t) async {
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: batch,
        type: StockMovementType.orderOut,
        boxes: 20,
        orderId: Value(order),
        movementDate: DateTime(2026, 12, 18)));
    await start(t);
    await t.tap(find.byKey(const ValueKey('desktop-nav-base')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('base-batch-$batch')));
    await t.pumpAndSettle();
    expect(find.byType(DesktopBaseWorkspace), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const ValueKey('base-pieces')), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('base-current-quantity')),
            matching: find.text('960')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(ValueKey('base-ledger-initial-$batch')),
            matching: find.text('100')),
        findsOneWidget);
    await input(t, 'boxesPerLayer', '8');
    await input(t, 'dateBatch', 'CODE-261218');
    await input(t, 'remark', '统一备注');
    await t.tap(find.byKey(const ValueKey('base-save')));
    await t.pumpAndSettle();
    final saved = (await db.select(db.batches).get()).single;
    expect(saved.initialBoxes, 100);
    expect(saved.boxesPerLayer, 8);
    expect(saved.dateBatch, 'CODE-261218');
    expect(saved.remark, '统一备注');
    expect(await StockDao(db).currentBoxesForBatch(batch), 80);
    expect((await db.select(db.stockMovements).get()).single.boxes, 20);
    expect(c.active.task.dirty, false);
    await t.tap(find.text('关联库存'));
    await t.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byKey(ValueKey('inventory-cell-remark-$batch')),
            matching: find.text('统一备注')),
        findsOneWidget);
    expect(find.text('成品备注：统一备注'), findsNothing);
    await t.tap(find.byKey(const ValueKey('desktop-return-canvas')));
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('base-batch-$batch')), findsOneWidget);
    await stop(t);
  });
  testWidgets(
      'base save continue same product and new product clear exact fields',
      (t) async {
    await start(t);
    await t.tap(find.byKey(const ValueKey('desktop-nav-base')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('base-product-$product')));
    await t.pumpAndSettle();
    await input(t, 'batch', 'BATCH02');
    await input(t, 'dateBatch', '261219');
    await input(t, 'pieces', '120');
    await input(t, 'remark', '新批资料');
    await t.tap(find.byKey(const ValueKey('base-save')));
    await t.pumpAndSettle();
    expect((await db.select(db.batches).get()).length, 2);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('base-code')))
            .controller!
            .text,
        'LS-01');
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('base-batch')))
            .controller!
            .text,
        '');
    expect(c.active.task.dirty, false);
    await input(t, 'batch', 'BATCH03');
    await input(t, 'dateBatch', '261220');
    await input(t, 'pieces', '120');
    await t.tap(find.text('保存并新增产品'));
    await t.pumpAndSettle();
    expect((await db.select(db.batches).get()).length, 3);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('base-code')))
            .controller!
            .text,
        '');
    await stop(t);
  });
  testWidgets(
      'base invalid and duplicate cancel no writes and draft tab roundtrip',
      (t) async {
    await start(t);
    await t.tap(find.byKey(const ValueKey('desktop-nav-base')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('base-product-$product')));
    await t.pumpAndSettle();
    await input(t, 'batch', 'BATCH01');
    await input(t, 'dateBatch', '261219');
    await input(t, 'pieces', '13');
    await t.tap(find.byKey(const ValueKey('base-save')));
    await t.pumpAndSettle();
    final qty = find.byKey(const ValueKey('base-pieces'));
    final error = Theme.of(t.element(qty)).colorScheme.error;
    expect(t.widget<TextField>(qty).decoration!.enabledBorder?.borderSide.color,
        error);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('base-dateBatch')))
            .decoration!
            .enabledBorder,
        isNull);
    expect(find.textContaining('数量须为整箱'), findsNothing);
    expect((await db.select(db.batches).get()).length, 1);
    await input(t, 'pieces', '120');
    await t.tap(find.byKey(const ValueKey('base-save')));
    await t.pumpAndSettle();
    expect(find.text('重复批号提醒'), findsOneWidget);
    await t.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, '取消')));
    await t.pumpAndSettle();
    expect((await db.select(db.batches).get()).length, 1);
    final id = c.activeId;
    await c.create('另一个');
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('desktop-workspace-$id')));
    await t.pumpAndSettle();
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('base-pieces')))
            .controller!
            .text,
        '120');
    expect(c.active.task.dirty, true);
    await stop(t);
  });
  testWidgets('base delete referenced batch blocked with original DAO',
      (t) async {
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 2,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    await start(t);
    await t.tap(find.byKey(const ValueKey('desktop-nav-base')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('base-batch-$batch')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('删除当前批号'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '确认删除'));
    await t.pumpAndSettle();
    expect(find.text('该批号已关联订单，无法删除'), findsOneWidget);
    expect((await db.select(db.batches).get()).length, 1);
    await stop(t);
  });
  testWidgets(
      'order add item searchable no dialog failed input then saves reserve only',
      (t) async {
    await start(t);
    await navigateDesktop(t, 'orders');
    await t.pumpAndSettle();
    await t.tap(find.text('新增产品'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-item-editor')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await t.enterText(find.byKey(const ValueKey('desktop-item-search')), 'A01');
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('item-batch-$batch')));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-item-pieces')), '1212');
    await t.tap(find.byKey(const ValueKey('desktop-item-save')));
    await t.pumpAndSettle();
    expect(find.textContaining('库存不足'), findsOneWidget);
    expect(await db.select(db.orderItems).get(), isEmpty);
    await t.enterText(find.byKey(const ValueKey('desktop-item-pieces')), '120');
    await t.tap(find.byKey(const ValueKey('desktop-item-save')));
    await t.pumpAndSettle();
    expect((await db.select(db.orderItems).get()).single.boxes, 10);
    expect(await StockDao(db).currentBoxesForBatch(batch), 100);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(c.active.task.dirty, false);
    expect(find.byType(DesktopOrderDetail), findsOneWidget);
    await stop(t);
  });
  testWidgets(
      'order item draft survives switch and cancel without adding records',
      (t) async {
    await start(t);
    await navigateDesktop(t, 'orders');
    await t.pumpAndSettle();
    await t.tap(find.text('新增产品'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('item-batch-$batch')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('desktop-item-pieces')), '120');
    final id = c.activeId;
    await c.create('另台');
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('desktop-workspace-$id')));
    await t.pumpAndSettle();
    expect(
        t
            .widget<TextField>(
                find.byKey(const ValueKey('desktop-item-pieces')))
            .controller!
            .text,
        '120');
    expect(await db.select(db.orderItems).get(), isEmpty);
    await t.tap(find.text('取消商品编辑'));
    await t.pumpAndSettle();
    expect(c.active.task.dirty, false);
    expect(await db.select(db.orderItems).get(), isEmpty);
    await stop(t);
  });
  testWidgets(
      'existing item inline edit invalid quantity retains row and valid saves',
      (t) async {
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: order,
        productId: product,
        batchId: batch,
        boxes: 2,
        boxesPerBoard: 40,
        piecesPerBox: 12));
    await start(t);
    await navigateDesktop(t, 'orders');
    await t.pumpAndSettle();
    await t.ensureVisible(find.ancestor(
        of: find
            .byWidgetPredicate((w) => w is Icon && w.semanticLabel == '编辑商品数量'),
        matching: find.byType(IconButton)));
    await t.pumpAndSettle();
    await t.tap(find.ancestor(
        of: find
            .byWidgetPredicate((w) => w is Icon && w.semanticLabel == '编辑商品数量'),
        matching: find.byType(IconButton)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-item-editor')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await t.enterText(find.byKey(const ValueKey('desktop-item-pieces')), '13');
    await t.tap(find.byKey(const ValueKey('desktop-item-save')));
    await t.pumpAndSettle();
    expect(find.text('件数须为每箱件数的正整数倍'), findsOneWidget);
    expect((await db.select(db.orderItems).get()).single.boxes, 2);
    await t.enterText(find.byKey(const ValueKey('desktop-item-pieces')), '48');
    await t.tap(find.byKey(const ValueKey('desktop-item-save')));
    await t.pumpAndSettle();
    expect((await db.select(db.orderItems).get()).single.boxes, 4);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(c.active.task.businessSaving, false);
    await stop(t);
  });
  for (final width in [768.0, 1280.0, 1920.0]) {
    testWidgets('native base viewport $width', (t) async {
      await start(t, width: width);
      await t.tap(find.byKey(const ValueKey('desktop-nav-base')));
      await t.pumpAndSettle();
      expect(
          find.byKey(const ValueKey('desktop-base-workspace')), findsOneWidget);
      expect(t.takeException(), null);
      await stop(t);
    });
  }
}
