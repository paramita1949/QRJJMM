import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_picking_summary.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final (width, scale) in [(640.0, 1.0), (420.0, 1.5), (320.0, 1.5)]) {
    for (final picked in [false, true]) {
      testWidgets('source hierarchy $width/$scale picked=$picked', (t) async {
        await t.binding.setSurfaceSize(Size(width, 650));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final p = await db.into(db.products).insert(ProductsCompanion.insert(
            code: '20148', name: '六神花露水', piecesPerBox: 30, boxesPerBoard: 40));
        final b = await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: p,
            actualBatch: 'FBLAFEX',
            dateBatch: '2029.8.11',
            initialBoxes: 500,
            boxesPerBoard: 40,
            boxesPerLayer: const Value(8),
            location: const Value('4楼-E')));
        const merchant = '杰煌百货配送仓';
        final order = await db.into(db.orders).insert(OrdersCompanion.insert(
            waybillNo: '1699760',
            merchantName: merchant,
            orderDate: DateTime(2026, 6, 4),
            scannerGun: const Value('4号')));
        for (final (boxes, isPicked) in [(57, false), (205, true)]) {
          await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
              orderId: order,
              productId: p,
              batchId: b,
              boxes: boxes,
              boxesPerBoard: 40,
              piecesPerBox: 30,
              isPicked: Value(isPicked)));
        }
        final rows =
            await DesktopData(db).watchPickingSummary(picked: picked).first;
        final opened = <int>[];
        await t.pumpWidget(captureUi(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: desktopCaptureTheme,
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: DesktopPickingSummary(
                    picked: picked,
                    rows: rows,
                    onOpenOrder: opened.add,
                    onOpenBatch: (_) {})))));
        await t.pumpAndSettle();
        await t.tap(find.text('20148'));
        await t.pumpAndSettle();
        final source = find.byKey(const ValueKey('desktop-source-orders'));
        Finder inside(Finder matcher) =>
            find.descendant(of: source, matching: matcher);
        final qty =
            inside(find.byKey(ValueKey('desktop-source-quantity-$order')));
        final count = t.widget<Text>(qty);
        final blue =
            count.style?.color == Theme.of(t.element(qty)).colorScheme.primary;
        // ignore: avoid_print
        print(
            'width=$width scale=$scale picked=$picked boxes=${count.data} blue=$blue '
            'scannerIcon=${inside(find.byIcon(Icons.qr_code_scanner_rounded)).evaluate().isNotEmpty}');
        expect(blue, isTrue);
        expect(count.data, picked ? '205 箱' : '57 箱');
        expect(inside(find.text('20148')), findsOneWidget);
        expect(inside(find.text('已拣来源')), findsNothing);
        expect(inside(find.text('待拣来源')), findsNothing);
        expect(inside(find.text(picked ? '5板＋5箱' : '1板＋17箱（2层+1箱）')),
            findsOneWidget);
        final name = inside(find.text(merchant));
        final meta = inside(find.text('1699760'));
        expect(t.getTopLeft(name).dy, lessThan(t.getTopLeft(meta).dy));
        expect(t.getTopLeft(qty).dy, lessThan(t.getTopLeft(meta).dy));
        expect(
            inside(find.byIcon(Icons.qr_code_scanner_rounded)), findsOneWidget);
        expect(inside(find.text('4号')), findsOneWidget);
        expect(inside(find.text('待拣货')), findsOneWidget);
        if (width == 640) {
          expect(t.getTopLeft(qty).dx, greaterThan(t.getTopRight(name).dx));
        } else {
          expect(t.getTopLeft(qty).dy, greaterThan(t.getBottomLeft(name).dy));
        }
        // ignore: avoid_print
        print(
            'sourceWidth=${t.getSize(source).width} quantity=${t.getRect(qty)} merchant=${t.getRect(name)}');
        expect(opened, isEmpty);
        expect(
            t.getRect(qty).right, lessThanOrEqualTo(t.getRect(source).right));
        if (width == 640) {
          await captureDesktopUi(
              t, picked ? 'picked-source' : 'unpicked-source');
        }
        Future<int> addSource(String name, String waybill) async {
          final id = await db.into(db.orders).insert(OrdersCompanion.insert(
              waybillNo: waybill,
              merchantName: name,
              orderDate: DateTime(2026, 6, 4)));
          await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
              orderId: id,
              productId: p,
              batchId: b,
              boxes: 50,
              boxesPerBoard: 40,
              piecesPerBox: 30,
              isPicked: Value(picked)));
          return id;
        }

        Future<void> verifyMerchantRule() async {
          final duplicate = await addSource(merchant, '1699761');
          Widget board(List<DesktopPickingRow> rows) => captureUi(MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: desktopCaptureTheme,
              home: Scaffold(
                  body: DesktopPickingSummary(
                      picked: picked, rows: rows, onOpenOrder: opened.add))));
          final data = DesktopData(db);
          await t.pumpWidget(
              board(await data.watchPickingSummary(picked: picked).first));
          await t.pumpAndSettle();
          if (source.evaluate().isEmpty) {
            await t.tap(find.text('20148'));
            await t.pumpAndSettle();
          }
          expect(inside(find.text('1板＋10箱（1层+2箱）')), findsOneWidget);
          await (db.update(db.orders)..where((o) => o.id.equals(duplicate)))
              .write(const OrdersCompanion(merchantName: Value('另一家商家')));
          await t.pumpWidget(
              board(await data.watchPickingSummary(picked: picked).first));
          await t.pumpAndSettle();
          final plain = inside(find.text('1板＋10箱'));
          final detailed = inside(find.textContaining('层'));
          // ignore: avoid_print
          print(
              'picked=$picked distinctMerchants=2 plain=${plain.evaluate().isNotEmpty} layer=${detailed.evaluate().isNotEmpty}');
          expect(plain, findsOneWidget);
          expect(detailed, findsNothing);
          await captureDesktopUi(
              t, picked ? 'picked-multi-merchant' : 'unpicked-multi-merchant');
          expect(find.text(picked ? '6板＋15箱' : '2板＋27箱'), findsOneWidget);
          expect(find.text(picked ? '6板＋15箱（1层+7箱）' : '2板＋27箱（3层+3箱）'),
              findsNothing);
        }

        await t.tap(name);
        await t.pumpAndSettle();
        expect(opened, [order]);
        if (width == 640) {
          await verifyMerchantRule();
        }
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      });
    }
  }
}
