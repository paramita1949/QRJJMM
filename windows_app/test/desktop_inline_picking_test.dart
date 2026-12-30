import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'desktop_ui_capture.dart';

Finder keyed(String key) => find.byKey(ValueKey(key));

void main() {
  setUpAll(loadCaptureFonts);
  for (final (width, height, scale) in [
    (1440.0, 768.0, 1.0),
    (800.0, 600.0, 1.5),
    (1024.0, 768.0, 1.25),
    (1366.0, 600.0, 1.5),
    (1920.0, 768.0, 1.0),
  ]) {
    testWidgets('inline picking and card progress at $width/$scale', (t) async {
      t.view.physicalSize = Size(width, height);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final order = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: '1699760',
          scannerGun: const drift.Value('3号'),
          merchantName: '浙江宁波超长中文商家名称',
          orderDate: DateTime(2026, 6, 4)));
      final done = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: '1699762',
          merchantName: '图源日用',
          orderDate: DateTime(2026, 6, 4),
          status: const drift.Value(OrderStatus.done)));
      final empty = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: '1699772',
          merchantName: '无商品订单',
          orderDate: DateTime(2026, 6, 4)));
      final itemIds = <int>[], batchIds = <int>[];
      for (var i = 0; i < 2; i++) {
        final p = await db.into(db.products).insert(ProductsCompanion.insert(
            code: (20148 + i).toString(),
            name: '六神喷雾花露水180ml',
            boxesPerBoard: 40,
            piecesPerBox: 10));
        final b = await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: p,
            actualBatch: 'FBLAFEX-$i',
            dateBatch: '2029.8.11',
            tsRequired: drift.Value(i == 0),
            boxesPerLayer:
                i == 1 ? const drift.Value(4) : const drift.Value.absent(),
            initialBoxes: 500,
            boxesPerBoard: 40));
        batchIds.add(b);
        Future<int> add(int id, int boxes, bool picked) =>
            db.into(db.orderItems).insert(OrderItemsCompanion.insert(
                orderId: id,
                productId: p,
                batchId: b,
                boxes: boxes,
                boxesPerBoard: 40,
                piecesPerBox: 10,
                isPicked: drift.Value(picked)));
        itemIds.add(await add(order, i == 0 ? 311 : 205, false));
        if (i == 0) {
          await add(order, 1, true);
          await add(done, 4, true);
        }
      }
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          debugShowCheckedModeBanner: false,
          home: MediaQuery(
              data: MediaQueryData(
                  size: Size(width, height),
                  textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                  body: DesktopOrderWorkbench(
                      database: db,
                      onNewOrder: () {},
                      onOpenOrderList: () {}))))));
      await t.pumpAndSettle();
      Finder card(int id) => keyed('desktop-order-$id');
      Finder progress(int id) => find.descendant(
          of: card(id), matching: find.byType(LinearProgressIndicator));
      final first = keyed('desktop-summary-row-20148|FBLAFEX-0|2029.8.11');
      final second = keyed('desktop-summary-row-20149|FBLAFEX-1|2029.8.11');
      Finder sources() => keyed('desktop-source-orders');
      Finder firstCode() =>
          find.descendant(of: first, matching: find.text('20148'));
      Future<void> press(Finder button) async {
        if (button.hitTestable().evaluate().isEmpty) {
          await t.ensureVisible(button);
          await t.pumpAndSettle();
        }
        expect(button.hitTestable(), findsOneWidget);
        await t.tap(button);
        await t.pumpAndSettle();
      }

      await press(firstCode());
      await t.pumpAndSettle();
      final sameTab = keyed('desktop-unpicked-board').evaluate().isNotEmpty;
      // ignore: avoid_print
      print('width=$width scale=$scale sameTab=$sameTab '
          'progress=${progress(order).evaluate().isNotEmpty} '
          'expandAll=${find.text('全部展开').evaluate().isNotEmpty}');
      expect(sameTab, isTrue);
      expect(sources(), findsOneWidget);
      expect(t.getTopLeft(sources()).dy,
          greaterThanOrEqualTo(t.getBottomLeft(first).dy));
      if (second.evaluate().isNotEmpty) {
        expect(t.getTopLeft(second).dy,
            greaterThanOrEqualTo(t.getBottomLeft(sources()).dy));
      }
      expect(find.descendant(of: sources(), matching: find.text('1699760')),
          findsOneWidget);
      expect(find.descendant(of: sources(), matching: find.text('1699762')),
          findsNothing);
      Finder compact(int id) => find.descendant(
          of: card(id),
          matching:
              find.byKey(const ValueKey('desktop-card-picking-progress')));
      Finder segment(int batch) => find.descendant(
          of: compact(order),
          matching: keyed('desktop-card-batch-segment-$batch'));
      Finder batchCount(int id) => find.descendant(
          of: compact(id), matching: keyed('desktop-card-batch-count'));
      final ts = find.descendant(
          of: segment(batchIds[0]), matching: find.text('20148'));
      final plain = segment(batchIds[1]);
      // ignore: avoid_print
      print('compact=${compact(order).evaluate().isNotEmpty} '
          'tsOnNode=${ts.evaluate().isNotEmpty} '
          'oldCopy=${find.text('2 个批号').evaluate().isNotEmpty}');
      expect(compact(order), findsOneWidget);
      expect(ts, findsOneWidget);
      expect(
          find.descendant(of: plain, matching: find.text('TS')), findsNothing);
      expect(find.descendant(of: plain, matching: find.text('20149')),
          findsOneWidget);
      expect(t.widget<Text>(batchCount(order)).data, '2');
      expect(t.getTopLeft(batchCount(order)).dx,
          greaterThan(t.getTopRight(plain).dx));
      expect(find.descendant(of: card(order), matching: find.text('2 个批号')),
          findsNothing);
      expect(find.descendant(of: card(order), matching: find.text('拣货 1/3 项')),
          findsNothing);
      expect(find.descendant(of: card(order), matching: find.text('3号')),
          findsOneWidget);
      final bars = progress(order);
      expect(bars, findsNWidgets(2));
      final bar = t.widget<LinearProgressIndicator>(bars.first);
      // ignore: avoid_print
      print('greenProgress=${bar.color == const Color(0xFF15803D)}');
      expect(bar.color, const Color(0xFF15803D));
      double? value(Finder node) => t
          .widget<LinearProgressIndicator>(find.descendant(
              of: node, matching: find.byType(LinearProgressIndicator)))
          .value;
      expect(value(segment(batchIds[0])), 0.5);
      expect(value(plain), 0);
      final orderScroll = find.descendant(
          of: keyed('desktop-order-list'), matching: find.byType(Scrollable));
      await t.scrollUntilVisible(card(done), 120, scrollable: orderScroll);
      expect(t.widget<LinearProgressIndicator>(progress(done)).value, 1);
      await t.scrollUntilVisible(card(empty), -120, scrollable: orderScroll);
      expect(t.widget<Text>(batchCount(empty)).data, '0');
      expect(progress(empty), findsNothing);
      if (width == 1440 || width == 1920) {
        await captureDesktopUi(t, 'compact-picking-${width.toInt()}');
      }
      await press(find.text('全部展开'));
      await t.pumpAndSettle();
      expect(find.text('全部收起'), findsOneWidget);
      if (width >= 1440) expect(sources(), findsNWidgets(2));
      await press(find.text('全部收起'));
      await t.pumpAndSettle();
      expect(sources(), findsNothing);
      await press(firstCode());
      await t.pumpAndSettle();
      await press(keyed('desktop-right-tab-picked-view'));
      await t.pumpAndSettle();
      expect(sources(), findsNothing);
      await press(firstCode());
      await t.pumpAndSettle();
      expect(keyed('desktop-picked-board'), findsOneWidget);
      expect(sources(), findsOneWidget);
      if (width == 1440) await captureDesktopUi(t, 'picked-inline');
      await press(keyed('desktop-right-tab-unpicked-view'));
      await t.pumpAndSettle();
      expect(sources(), findsOneWidget);
      await (db.update(db.orderItems)..where((i) => i.id.equals(itemIds.first)))
          .write(const OrderItemsCompanion(isPicked: drift.Value(true)));
      await t.pumpAndSettle();
      expect(value(segment(batchIds[0])), 1);
      expect(value(plain), 0);
      expect(first, findsNothing);
      // ignore: avoid_print
      print('size=${t.getSize(compact(order))}; tail=2; '
          'first batch 0.5 -> 1; second batch 0; TS on first node only');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
