// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets(
            'only product code hover; row actions retained $width/$height/$scale',
            (t) async {
          final semantics = t.ensureSemantics();
          t.view.physicalSize = Size(width, height);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          await t.binding.setSurfaceSize(Size(width, height));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          final product = await db.into(db.products).insert(
              ProductsCompanion.insert(
                  code: '20148',
                  name: '六神喷雾花露水180ml',
                  piecesPerBox: 30,
                  boxesPerBoard: 40));
          final batch = await db.into(db.batches).insert(
              BatchesCompanion.insert(
                  productId: product,
                  actualBatch: 'FCZAGEZ',
                  dateBatch: '2029.9.25',
                  initialBoxes: 1000,
                  boxesPerBoard: 40,
                  tsRequired: const Value(true)));
          final order = await db.into(db.orders).insert(OrdersCompanion.insert(
              waybillNo: '20260824',
              merchantName: 'W00',
              orderDate: DateTime(2026, 8, 24)));
          final item = await db.into(db.orderItems).insert(
              OrderItemsCompanion.insert(
                  orderId: order,
                  productId: product,
                  batchId: batch,
                  boxes: 609,
                  piecesPerBox: 30,
                  boxesPerBoard: 40));
          final detail = await OrderDao(db).orderDetail(order);
          final selected = <int>[], edited = <int>[];
          final picked = <bool>[];
          Finder cell(int column) =>
              find.byKey(ValueKey('order-line-cell-$column-$item'));
          Finder header(int column) =>
              find.byKey(ValueKey('order-line-header-$column'));
          try {
            await t.pumpWidget(captureUi(MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: desktopCaptureTheme,
                builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!),
                home: Scaffold(
                    body: DesktopLineTable(
                        detail: detail,
                        database: db,
                        selectedBatch: batch,
                        busy: false,
                        onSelect: selected.add,
                        onPicked: (_, v) => picked.add(v),
                        onEdit: (l) => edited.add(l.item.id))))));
            await t.pumpAndSettle();
            final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
            await mouse.addPointer(location: Offset.zero);
            Future<void> hover(int column) async {
              await mouse.moveTo(Offset.zero);
              await t.pump(const Duration(seconds: 1));
              await t.ensureVisible(cell(column));
              await t.pumpAndSettle();
              await mouse.moveTo(t.getCenter(cell(column)));
              await t.pump(const Duration(seconds: 1));
            }

            await hover(0);
            expect(find.text('六神喷雾花露水180ml'), findsOneWidget);
            expect(find.descendant(of: cell(0), matching: find.byType(Tooltip)),
                findsOneWidget);
            for (final column in [2, 3, 5, 4, 6, 8]) {
              await hover(column);
              expect(
                  find.descendant(
                      of: cell(column), matching: find.byType(Tooltip)),
                  findsNothing);
              expect(find.text('六神喷雾花露水180ml'), findsNothing);
              expect(find.text('需要扫码'), findsNothing);
              expect(find.text('编辑商品数量'), findsNothing);
              final h = t.getRect(header(column)), c = t.getRect(cell(column));
              expect(h.width, closeTo(c.width, .1));
              expect(h.center.dx, closeTo(c.center.dx, .1));
            }
            expect(find.text('FCZAGEZ'), findsOneWidget);
            expect(find.text('2029.9.25'), findsOneWidget);
            expect(find.text('609'), findsOneWidget);
            expect(find.text('18270'), findsOneWidget);
            expect(find.text('TS'), findsOneWidget);
            await mouse.removePointer();
            await t.pumpAndSettle();
            for (final column in [0, 2, 3, 5, 4, 6]) {
              await t.ensureVisible(cell(column));
              await t.pumpAndSettle();
              await t.tap(cell(column));
              await t.pumpAndSettle();
            }
            expect(selected, List.filled(6, batch));
            await t.ensureVisible(cell(7));
            await t.pumpAndSettle();
            await t.tap(
                find.descendant(of: cell(7), matching: find.byType(Checkbox)));
            await t.pumpAndSettle();
            expect(picked, [true]);
            expect(selected, hasLength(6));
            await t.ensureVisible(cell(8));
            await t.pumpAndSettle();
            await t.tap(find.descendant(
                of: cell(8), matching: find.byType(IconButton)));
            await t.pumpAndSettle();
            expect(edited, [item]);
            expect(selected, hasLength(6));
            expect(
                t
                    .getSemantics(find.descendant(
                        of: cell(8), matching: find.byType(IconButton)))
                    .label,
                contains('编辑商品数量'));
            expect(
                (await OrderDao(db).orderDetail(order)).lines.single.item.boxes,
                609);
            expect(await db.select(db.stockMovements).get(), isEmpty);
            if (width == 1366 && height == 768 && scale == 1) {
              await captureDesktopUi(t, 'order-line-quiet-hover');
            }
            expect(t.takeException(), isNull);
            print(
                'ORDER_LINE_HOVER $width/$height/$scale codeNameHover=true other6columnsQuiet=true batchDateQtyTSVisible=true alignment=true rowSelect6 pick=true edit=true accessibleEdit=true boxes609 pieces18270 dataUnchanged');
          } finally {
            semantics.dispose();
            await t.pumpWidget(const SizedBox.shrink());
            await t.pumpAndSettle();
            await db.close();
          }
        });
      }
    }
  }
}
