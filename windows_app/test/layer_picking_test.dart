import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_picking_summary.dart';

void main() {
  testWidgets('205-box summary separates five boards and five loose boxes',
      (t) async {
    for (final picked in [false, true]) {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: DesktopPickingSummary(
        picked: picked,
        rows: const [
          DesktopPickingRow(
              productCode: '72067',
              productName: '产品',
              batchId: 1,
              actualBatch: 'B-1',
              dateBatch: '2026.12.26',
              boxes: 205,
              pieces: 2460,
              boxesPerBoard: 40,
              boxesPerLayer: 4,
              orderIds: [1]),
          DesktopPickingRow(
              productCode: '72068',
              productName: '零箱产品',
              batchId: 2,
              actualBatch: 'B-2',
              dateBatch: '2026.12.26',
              boxes: 30,
              pieces: 360,
              boxesPerBoard: 40,
              orderIds: [1]),
        ],
      ))));
      await t.pumpAndSettle();
      final row = find
          .byKey(const ValueKey('desktop-summary-row-72067|B-1|2026.12.26'));
      final boards = find.descendant(of: row, matching: find.text('5板＋5箱'));
      final boxes = find.descendant(of: row, matching: find.text('205 箱'));
      final looseRow = find
          .byKey(const ValueKey('desktop-summary-row-72068|B-2|2026.12.26'));
      final loose = find.descendant(of: looseRow, matching: find.text('30箱'));
      final total = find.descendant(of: looseRow, matching: find.text('30 箱'));
      final primary = Theme.of(t.element(loose)).colorScheme.primary;
      final blue = t.widget<Text>(loose).style?.color == primary;
      // ignore: avoid_print
      print(
          'picked=$picked dot=${boards.evaluate().isNotEmpty} looseBlue=$blue');
      expect(blue, isTrue);
      expect(t.widget<Text>(total).style?.color, isNull);
      expect(boards, findsOneWidget);
      expect(boxes, findsOneWidget);
      expect(t.getTopRight(boards).dx, lessThan(t.getTopLeft(boxes).dx));
      // ignore: avoid_print
      print('picked=$picked; outer 205 箱 -> 5板＋5箱');
      expect(t.takeException(), isNull);
    }
  });

  for (final quantity in [56, 57]) {
    for (final width in [800.0, 1440.0]) {
      for (final scale in [1.0, 1.5]) {
        testWidgets('picking preparation $quantity at $width scale $scale',
            (t) async {
          t.view.physicalSize = Size(width, 800);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          final products = ProductDao(db);
          final p = await products.createProduct(
              code: '72067',
              name: '点数产品',
              boxesPerBoard: 40,
              piecesPerBox: 12,
              boxesPerLayer: const Value(8));
          final b = await products.createBatch(
              productId: p,
              actualBatch: 'B',
              dateBatch: '2026.12.26',
              initialBoxes: 100,
              boxesPerLayer: const Value(8));
          final orders = OrderDao(db);
          final o = await orders.createOrder(
              waybillNo: 'PICKING-$quantity',
              merchantName: '拣货客户',
              orderDate: DateTime(2026, 12, 26));
          await orders.addOrderItem(
              orderId: o,
              productId: p,
              batchId: b,
              boxes: quantity,
              boxesPerBoard: 40,
              piecesPerBox: 12);
          final rows =
              await DesktopData(db).watchPickingSummary(picked: false).first;
          expect(rows.single.boxesPerLayer, 8);
          expect(rows.single.actualInventoryBoxes, 100);
          expect(rows.single.availableAfterReserveBoxes, 100 - quantity);
          await t.pumpWidget(MaterialApp(
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: DesktopPickingSummary(picked: false, rows: rows))));
          await t.pumpAndSettle();
          final preparation = quantity == 56 ? '1板＋16箱' : '1板＋17箱';
          expect(find.text(preparation), findsOneWidget);
          expect(find.text('$quantity 箱'), findsNWidgets(2));
          await t.ensureVisible(find.text(preparation));
          await t.pumpAndSettle();
          expect(t.getRect(find.text(preparation)).right,
              lessThanOrEqualTo(width));
          expect(find.text('实际余量 2板＋20箱（2层+4箱）'), findsOneWidget);
          expect(find.text(quantity == 56 ? '扣预占后 1板＋4箱' : '扣预占后 1板＋3箱'),
              findsOneWidget);
          expect(t.takeException(), isNull);
          final remaining = 100 - quantity;
          // ignore: avoid_print
          print(
              'PICKING_UI=$preparation|WIDTH=$width|SCALE=$scale|PHYSICAL=100|REMAINING=$remaining');
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpAndSettle();
          await db.close();
        });
      }
    }
  }
}
