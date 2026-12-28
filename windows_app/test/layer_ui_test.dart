import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/desktop/desktop_item_components.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('layer stock/order/base panels width $width scale $scale',
          (t) async {
        t.view.physicalSize = Size(width, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final dao = ProductDao(db);
        final p = await dao.createProduct(
            code: '72067',
            name: '六神花露水点数',
            boxesPerBoard: 40,
            piecesPerBox: 12,
            boxesPerLayer: const Value(8));
        final b = await dao.createBatch(
            productId: p,
            actualBatch: 'LAYER-BATCH',
            dateBatch: '2026.12.26',
            initialBoxes: 100,
            boxesPerLayer: const Value(8));
        final orders = OrderDao(db);
        final order = await orders.createOrder(
            waybillNo: 'LAYER-UI',
            merchantName: '点数客户',
            orderDate: DateTime(2026, 12, 26));
        await orders.addOrderItem(
            orderId: order,
            productId: p,
            batchId: b,
            boxes: 57,
            boxesPerBoard: 40,
            piecesPerBox: 12);
        final detail = await orders.orderDetail(order),
            row = (await StockDao(db).inventoryDetailRows()).single;
        Widget app(Widget child) => captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(body: child)));
        await t.pumpWidget(app(Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
                width: 360, child: DesktopItemStockComponent(row: row)))));
        await t.pumpAndSettle();
        expect(find.text('库存点数：2板＋20箱（2层+4箱）'), findsOneWidget);
        expect(t.takeException(), isNull);
        await captureDesktopUi(t, 'layer-stock-$width-$scale');
        await t.pumpWidget(app(DesktopLineTable(
            detail: detail,
            database: db,
            selectedBatch: null,
            busy: false,
            onSelect: (_) {},
            onPicked: (_, __) {},
            onEdit: (_) {})));
        await t.pumpAndSettle();
        expect(find.text('57箱＝1板＋17箱（2层+1箱）'), findsOneWidget);
        expect(t.takeException(), isNull);
        await captureDesktopUi(t, 'layer-order-$width-$scale');
        final entry = await dao.getBaseInfoEntry(b);
        await t.pumpWidget(app(Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
                width: 500,
                height: 800,
                child: DesktopBaseEditor(
                    database: db,
                    task: DesktopTaskContext(),
                    entry: entry,
                    onSaved: (_, __) {},
                    onCancel: () {})))));
        await t.pumpAndSettle();
        final field = find.byKey(const ValueKey('base-boxesPerLayer'));
        expect(t.widget<TextField>(field).controller!.text, '8');
        expect(
            t.getSize(find.byKey(const ValueKey('desktop-base-editor'))).width,
            500);
        expect(t.takeException(), isNull);
        // ignore: avoid_print
        print(
            'LAYER_UI=width:$width|scale:$scale|stock-panel:360|base-panel:500|order-column:${desktopLineWidths(t.element(find.byKey(const ValueKey('desktop-base-editor'))), detail)[5]}');
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await db.close();
      });
    }
  }
}
