// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_item_components.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_picking_summary.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'batch editor stock order table and picking do not borrow product layer',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final dao = ProductDao(db), orders = OrderDao(db);
    final p = await dao.createProduct(
        code: '72067', name: '六神花露水195ML', boxesPerBoard: 40, piecesPerBox: 30);
    await (db.update(db.products)..where((p) => p.code.equals('72067')))
        .write(const ProductsCompanion(boxesPerLayer: Value(9)));
    final batchIds = <int>[];
    final orderIds = <int>[];
    for (final (code, layer) in [('A', 8), ('B', 6), ('C', null)]) {
      final b = await dao.createBatch(
          productId: p,
          actualBatch: code,
          dateBatch: '2029.9.6',
          initialBoxes: 100,
          boxesPerLayer: Value(layer));
      batchIds.add(b);
      final o = await orders.createOrder(
          waybillNo: 'WB-$code',
          merchantName: '同一商家',
          orderDate: DateTime(2026, 6, 4));
      orderIds.add(o);
      await orders.addOrderItem(
          orderId: o,
          productId: p,
          batchId: b,
          boxes: 57,
          boxesPerBoard: 40,
          piecesPerBox: 30);
    }
    Widget app(Widget child) => captureUi(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: desktopCaptureTheme,
        home: Scaffold(body: child)));
    Future<void> mount(Widget child) async {
      await t.pumpWidget(app(child));
      await t.pumpAndSettle();
    }

    for (var i = 0; i < 3; i++) {
      final entry = (await dao.getBaseInfoEntry(batchIds[i]))!;
      await mount(SizedBox(
          width: 520,
          child: DesktopBaseEditor(
              key: ValueKey(i),
              database: db,
              task: DesktopTaskContext(),
              entry: entry,
              onSaved: (_, __) {},
              onCancel: () {})));
      expect(
          t
              .widget<TextField>(
                  find.byKey(const ValueKey('base-boxesPerLayer')))
              .controller!
              .text,
          ['8', '6', ''][i]);
      await captureDesktopUi(t, 'batch-layer-editor-$i');
      if (i == 0) {
        for (final (input, expected) in [('7', 7), ('', null), ('8', 8)]) {
          await t.enterText(
              find.byKey(const ValueKey('base-boxesPerLayer')), input);
          await t.ensureVisible(find.text('保存资料'));
          await t.tap(find.text('保存资料'));
          await t.pumpAndSettle();
          expect((await dao.getBaseInfoEntry(batchIds[0]))!.batch.boxesPerLayer, expected);
          expect((await dao.getBaseInfoEntry(batchIds[1]))!.batch.boxesPerLayer, 6);
          expect((await dao.getBaseInfoEntry(batchIds[2]))!.batch.boxesPerLayer, isNull);
          expect((await dao.getBaseInfoEntry(batchIds[0]))!.product.boxesPerLayer, 9);
          print('EDITOR_SAVE current=$expected otherBatch=6 unset=null legacyProduct=9');
        }
      }
    }
    final entry = (await dao.getBaseInfoEntry(batchIds[0]))!;
    await mount(SizedBox(
        width: 520,
        child: DesktopBaseEditor(
            key: const ValueKey('new'),
            database: db,
            task: DesktopTaskContext(),
            product: entry.product,
            onSaved: (_, __) {},
            onCancel: () {})));
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('base-boxesPerLayer')))
            .controller!
            .text,
        '');
    final rows = await StockDao(db).inventoryDetailRows();
    await mount(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final id in batchIds)
        SizedBox(
            width: 360,
            child: DesktopItemStockComponent(
                row: rows.firstWhere((r) => r.batch.id == id))),
    ]));
    expect(find.text('库存点数：2板＋20箱（2层+4箱）'), findsOneWidget);
    expect(find.text('库存点数：2板＋20箱（3层+2箱）'), findsOneWidget);
    expect(find.text('库存点数：2板+20箱'), findsOneWidget);
    await captureDesktopUi(t, 'batch-layer-stock-three-batches');
    for (var i = 0; i < 3; i++) {
      final detail = await orders.orderDetail(orderIds[i]);
      await mount(DesktopLineTable(
          detail: detail,
          database: db,
          selectedBatch: null,
          busy: false,
          onSelect: (_) {},
          onPicked: (_, __) {},
          onEdit: (_) {}));
      expect(find.text(['57箱＝1板＋17箱（2层+1箱）', '57箱＝1板＋17箱（2层+5箱）', '57'][i]),
          findsOneWidget);
    }
    final summary =
        await DesktopData(db).watchPickingSummary(picked: false).first;
    expect(summary.map((r) => r.boxesPerLayer), [8, 6, null]);
    await mount(DesktopPickingSummary(picked: false, rows: summary));
    await t.tap(find.text('全部展开'));
    await t.pumpAndSettle();
    expect(find.text('1板＋17箱（2层+1箱）'), findsOneWidget);
    expect(find.text('1板＋17箱（2层+5箱）'), findsOneWidget);
    expect(find.text('1板＋17箱'), findsWidgets);
    await captureDesktopUi(t, 'batch-layer-picking-three-batches');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
    print(
        'CURRENT_BATCH_UI A=8 B=6 C=unset; inventory/order/picking match; new batch blank');
  });
}
