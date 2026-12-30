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
      for (final count in [4, 5, 7]) {
        testWidgets('wrapped segments keep columns at $width/$scale/$count',
            (t) async {
          await t.binding.setSurfaceSize(const Size(800, 600));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final batches = [
            for (var i = 0; i < count; i++)
              DesktopOrderBatchProgress(i, 'B-$i', i != 0, i % 3, 2,
                  productCode: i == 0 ? '20148' : '72067'),
          ];
          var layoutWidth = width;
          if (width == 220 && scale == 1 && count == 4) {
            // Construct a genuine 3+1 fixture for either the real capture font
            // or Flutter's wider CI placeholder font. Keep all geometry checks.
            double measure(String text, TextStyle style) {
              final painter = TextPainter(
                  text: TextSpan(text: text, style: style),
                  textDirection: TextDirection.ltr,
                  textScaler: TextScaler.linear(scale))
                ..layout();
              final result = painter.width;
              painter.dispose();
              return result;
            }

            final label = desktopCaptureTheme.textTheme.labelSmall!
                .copyWith(fontWeight: FontWeight.w700);
            final minimum = measure('72067', label.copyWith(fontSize: 11)) +
                measure('0箱',
                    label.copyWith(fontSize: 11, fontWeight: FontWeight.w500)) +
                measure('·',
                    label.copyWith(fontSize: 11, fontWeight: FontWeight.w500)) +
                18;
            final counter = measure(
                '$count',
                desktopCaptureTheme.textTheme.labelMedium!
                    .copyWith(fontWeight: FontWeight.w700));
            layoutWidth = minimum * 3 + 8 + counter + 8 + 20;
          }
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
                          width: layoutWidth,
                          child: SingleChildScrollView(
                              child: DesktopOrderBatchTrack(
                                  batches: batches))))))));
          await t.pumpAndSettle();
          final rectangles = <Rect>[];
          for (final batch in batches) {
            final segment =
                find.byKey(ValueKey('desktop-card-batch-segment-${batch.id}'));
            final bar = find.descendant(
                of: segment, matching: find.byType(LinearProgressIndicator));
            rectangles.add(t.getRect(bar));
            expect(t.widget<LinearProgressIndicator>(bar).value,
                batch.pickedLines / batch.lines);
          }
          final firstRow = rectangles
              .where((r) => (r.top - rectangles.first.top).abs() < 0.1)
              .toList();
          final columns = firstRow.length;
          for (var i = 0; i < rectangles.length; i++) {
            expect(rectangles[i].width, closeTo(rectangles.first.width, 0.1),
                reason: 'A tail segment must not stretch to fill its row');
            expect(rectangles[i].left, closeTo(firstRow[i % columns].left, 0.1),
                reason: 'Every row must keep the first row column starts');
          }
          final lastRow = rectangles
              .where((r) => (r.top - rectangles.last.top).abs() < 0.1)
              .toList();
          if (lastRow.length < columns) {
            expect(lastRow.last.right, lessThan(firstRow.last.right));
          }
          expect(
              t
                  .getRect(
                      find.byKey(const ValueKey('desktop-card-batch-count')))
                  .left,
              greaterThan(firstRow.last.right));
          expect(t.takeException(), isNull);
          print(
              'WRAP_COLUMNS width=$width layoutWidth=$layoutWidth scale=$scale batches=$count '
              'columns=$columns tail=${lastRow.length} '
              'firstWidth=${rectangles.first.width} tailWidth=${rectangles.last.width} '
              'firstLeft=${rectangles.first.left} tailLeft=${lastRow.first.left}');
          if (width == 220 && scale == 1 && count == 4) {
            expect(columns, 3);
            expect(lastRow.length, 1);
            await captureDesktopUi(t, 'order-track-wrap-3-plus-1');
          }
        });
      }
    }
  }

  testWidgets('single and empty batch tracks keep their existing layout',
      (t) async {
    for (final count in [0, 1]) {
      await t.pumpWidget(MaterialApp(
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                      width: 280,
                      child: DesktopOrderBatchTrack(batches: [
                        if (count == 1)
                          const DesktopOrderBatchProgress(1, 'B-1', true, 1, 2,
                              productCode: '72067')
                      ]))))));
      await t.pumpAndSettle();
      expect(find.text('$count'), findsOneWidget);
      if (count == 1) {
        final bar = find.byType(LinearProgressIndicator);
        expect(t.getSize(bar).width, greaterThan(240));
        expect(t.widget<LinearProgressIndicator>(bar).value, 0.5);
      } else {
        expect(find.byType(LinearProgressIndicator), findsNothing);
      }
      expect(t.takeException(), isNull);
    }
  });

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
        final labels = ['72067', '20148', '72068', '72067'];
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
          expect(t.getRect(label).left, closeTo(t.getRect(bar).left, 0.1));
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
