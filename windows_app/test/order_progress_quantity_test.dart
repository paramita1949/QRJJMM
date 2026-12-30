// ignore_for_file: avoid_print
import 'dart:ui' show PointerDeviceKind;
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
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('quantity progress horizontal hover $width/$scale',
          (t) async {
        await t.binding.setSurfaceSize(Size(width, 1000));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final dao = OrderDao(db);
        final o = await dao.createOrder(
            waybillNo: 'WB',
            merchantName: '测试商家',
            orderDate: DateTime(2026, 12, 30));
        final p = await db.into(db.products).insert(ProductsCompanion.insert(
            code: '72067', name: '六神花露水', boxesPerBoard: 40, piecesPerBox: 30));
        final ids = <int>[];
        for (var i = 0; i < 7; i++) {
          final b = await db.into(db.batches).insert(BatchesCompanion.insert(
              productId: p,
              actualBatch: 'B-$i',
              dateBatch: '2029.9.1',
              initialBoxes: 1000,
              boxesPerBoard: 100,
              tsRequired: Value(i.isEven)));
          ids.add(b);
          await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
              orderId: o,
              productId: p,
              batchId: b,
              boxes: i == 0
                  ? 40
                  : i == 1
                      ? 80
                      : i == 3
                          ? 40
                          : i == 6
                              ? 0
                              : 10,
              boxesPerBoard: i == 4 ? 0 : 40,
              piecesPerBox: 30,
              isPicked: Value(i.isEven)));
        }
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: o,
            productId: p,
            batchId: ids.first,
            boxes: 5,
            boxesPerBoard: 40,
            piecesPerBox: 30));
        final row = (await DesktopData(db).watchOrders().first).single;
        await t.pumpWidget(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: captureUi(child!)),
            home: Scaffold(
                body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                        width: width.clamp(220.0, 380.0),
                        child:
                            DesktopOrderBatchTrack(batches: row.batches))))));
        await t.pumpAndSettle();
        Finder node(int i) =>
            find.byKey(ValueKey('desktop-card-batch-segment-${ids[i]}'));
        expect(find.textContaining('TS'), findsNothing);
        for (final (i, boxes) in [(0, '45箱'), (1, '80箱'), (2, '10箱')]) {
          expect(find.descendant(of: node(i), matching: find.text(boxes)),
              findsOneWidget);
          expect(t.widget<Tooltip>(node(i)).message, 'B-$i · 2029.9.1');
          expect(
              find
                  .descendant(of: node(i), matching: find.byType(Text))
                  .evaluate()
                  .map((e) => (e.widget as Text).data)
                  .toList(),
              i == 0
                  ? ['72067', '·', boxes, '·', '1板+5箱']
                  : i == 1
                      ? ['72067', '·', boxes, '·', '2板']
                      : ['72067', '·', boxes]);
          final codeRect = t.getRect(
              find.descendant(of: node(i), matching: find.text('72067')));
          final boxRect = t.getRect(
              find.descendant(of: node(i), matching: find.text(boxes)));
          if (width == 220 && scale == 2) {
            expect(boxRect.right, lessThanOrEqualTo(t.getRect(node(i)).right));
            expect(boxRect.top, greaterThanOrEqualTo(codeRect.top));
          } else {
            expect(boxRect.left, greaterThanOrEqualTo(codeRect.right));
            expect(boxRect.top, closeTo(codeRect.top, .1));
          }
        }
        expect(find.descendant(of: node(3), matching: find.text('1板')),
            findsOneWidget);
        expect(find.descendant(of: node(4), matching: find.textContaining('板')),
            findsNothing);
        expect(find.descendant(of: node(6), matching: find.textContaining('板')),
            findsNothing);
        expect(find.textContaining('0板'), findsNothing);
        expect(find.descendant(of: node(2), matching: find.textContaining('板')),
            findsNothing);
        expect(find.textContaining('2029'), findsNothing);
        final bars = [
          for (var i = 0; i < ids.length; i++)
            find.descendant(
                of: node(i), matching: find.byType(LinearProgressIndicator))
        ];
        final rects = bars.map(t.getRect).toList();
        final firstRow =
            rects.where((r) => (r.top - rects.first.top).abs() < .1).toList();
        expect(firstRow.length, lessThanOrEqualTo(3));
        expect(rects.last.top, greaterThan(rects.first.top));
        for (var i = 0; i < rects.length; i++) {
          expect(rects[i].width, closeTo(rects.first.width, .1));
          expect(
              rects[i].left, closeTo(firstRow[i % firstRow.length].left, .1));
        }
        bool selected(int i) => t
            .widget<Semantics>(find
                .descendant(
                    of: node(i),
                    matching: find.byWidgetPredicate(
                        (w) => w is Semantics && w.properties.selected != null))
                .first)
            .properties
            .selected!;
        await t.tap(find.descendant(of: node(0), matching: find.text('72067')));
        await t.pumpAndSettle();
        expect(selected(0), isFalse,
            reason: 'Touch/click is not persistent selection');
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(790, 990));
        await mouse.moveTo(t.getCenter(node(0)));
        await t.pumpAndSettle();
        expect(selected(0), isTrue);
        expect(selected(1), isFalse);
        final color0 = (t
                .widget<Container>(find
                    .byKey(ValueKey('desktop-card-batch-highlight-${ids[0]}')))
                .decoration! as BoxDecoration)
            .color;
        expect(color0, isNot(Colors.transparent));
        await mouse.moveTo(t.getCenter(node(1)));
        await t.pumpAndSettle();
        expect(selected(0), isFalse);
        expect(selected(1), isTrue);
        if (width == 1440 && scale == 1) {
          await captureDesktopUi(t, 'desktop-hover-quantities');
        }
        await mouse.moveTo(t.getCenter(node(0)));
        await t.pumpAndSettle();
        expect(selected(0), isTrue);
        expect(selected(1), isFalse);
        await mouse.moveTo(Offset(width - 1, 990));
        await t.pumpAndSettle();
        expect(selected(0), isFalse);
        expect(selected(1), isFalse);
        await mouse.removePointer();
        expect(t.widget<LinearProgressIndicator>(bars[0]).value, .5);
        expect((await db.select(db.orderItems).get()).length, 8);
        expect(await db.select(db.stockMovements).get(), isEmpty);
        print([
          'PROGRESS',
          width,
          scale,
          'columns',
          firstRow.length,
          'rects',
          rects,
          'snapshot40 batch100 boxes45 board1+5 rows8'
        ]);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      });
    }
  }
}
