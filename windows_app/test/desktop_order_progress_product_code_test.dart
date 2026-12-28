// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_components.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [220.0, 280.0, 320.0, 380.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('card product labels at $width scale $scale', (t) async {
        await t.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final orders = OrderDao(db);
        final o = await orders.createOrder(
            waybillNo: 'WB',
            merchantName: '测试商家',
            orderDate: DateTime(2026, 7, 21));
        final ids = <int>[];
        for (final (code, ts, picked) in [
          ('72067', true, true),
          ('20148', false, false),
          ('72068', true, true),
          ('72067', false, false),
        ]) {
          final existing = await (db.select(db.products)
                ..where((p) => p.code.equals(code)))
              .getSingleOrNull();
          final p = existing?.id ??
              await db.into(db.products).insert(ProductsCompanion.insert(
                  code: code,
                  name: '六神花露水',
                  piecesPerBox: 30,
                  boxesPerBoard: 40));
          final b = await db.into(db.batches).insert(BatchesCompanion.insert(
              productId: p,
              actualBatch: 'B-${ids.length}',
              dateBatch: '2029.9.14',
              initialBoxes: 100,
              boxesPerBoard: 40,
              tsRequired: Value(ts)));
          ids.add(b);
          await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
              orderId: o,
              productId: p,
              batchId: b,
              boxes: 10,
              boxesPerBoard: 40,
              piecesPerBox: 30,
              isPicked: Value(picked)));
        }
        // A second line in one batch must not create another segment.
        final first = (await orders.orderDetail(o)).lines.first;
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: o,
            productId: first.product.id,
            batchId: ids.first,
            boxes: 5,
            boxesPerBoard: 40,
            piecesPerBox: 30));
        final row = (await DesktopData(db).watchOrders().first).single;
        expect(row.boxes, 45);
        expect(row.lines, 5);
        expect(row.batches.map((b) => b.id), ids);
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                        width: width,
                        child:
                            DesktopOrderBatchTrack(batches: row.batches)))))));
        await t.pumpAndSettle();
        final labels = ['72067 · TS', '20148', '72068 · TS', '72067'];
        for (var i = 0; i < ids.length; i++) {
          final segment =
              find.byKey(ValueKey('desktop-card-batch-segment-${ids[i]}'));
          final label =
              find.descendant(of: segment, matching: find.text(labels[i]));
          expect(label, findsOneWidget);
          final bar = find.descendant(
              of: segment, matching: find.byType(LinearProgressIndicator));
          expect(t.widget<LinearProgressIndicator>(bar).value,
              [0.5, 0.0, 1.0, 0.0][i]);
          expect(t.getRect(label).left, greaterThanOrEqualTo(0));
          expect(t.getRect(label).right, lessThanOrEqualTo(width));
          expect(
              t.getRect(label).bottom, lessThanOrEqualTo(t.getRect(bar).top));
          expect(t.getCenter(label).dx, closeTo(t.getCenter(bar).dx, 0.1));
        }
        expect(find.text('4'), findsOneWidget);
        expect(t.takeException(), isNull);
        print(
            'PRODUCT_TRACK width=$width scale=$scale batches=4 lines=5 boxes=45 labels=$labels height=${t.getSize(find.byType(DesktopOrderBatchTrack)).height}');
        if (width == 320 && scale == 1) {
          await captureDesktopUi(t, 'order-track-product-code');
        }
      });
    }
  }
}
