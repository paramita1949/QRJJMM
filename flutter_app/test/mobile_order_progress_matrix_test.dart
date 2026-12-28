// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/features/orders/order_list_screen.dart';
import 'package:qrscan_flutter/shared/theme/app_theme.dart';
import 'mobile_order_progress_test.dart' as fixture;

final captureDir = Platform.environment['MOBILE_PROGRESS_CAPTURE_DIR'];
final captureKey = GlobalKey();
Widget app(Widget child, double scale) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: captureDir == null
        ? AppTheme.light()
        : AppTheme.light().copyWith(
            textTheme: AppTheme.light()
                .textTheme
                .apply(fontFamily: 'ProgressChinese')),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: RepaintBoundary(key: captureKey, child: child!)),
    home: Scaffold(
        body: Align(
            alignment: Alignment.topLeft,
            child: Padding(padding: const EdgeInsets.all(14), child: child))));
Future<void> capture(WidgetTester t, String name) async {
  if (captureDir == null) return;
  await t.runAsync(() async {
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(captureDir!).create(recursive: true);
    await File('$captureDir/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    if (captureDir == null) return;
    for (final family in ['ProgressChinese', 'Roboto']) {
      await (FontLoader(family)
            ..addFont(File('C:/Windows/Fonts/msyh.ttc')
                .readAsBytes()
                .then(ByteData.sublistView)))
          .load();
    }
  });
  for (final width in [220.0, 320.0, 390.0, 600.0]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      for (final count in [4, 12]) {
        testWidgets('segmented mobile progress $width/$scale batches=$count',
            (t) async {
          await t.binding.setSurfaceSize(Size(width, 1800));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final (o, ids) =
              await fixture.seedProgress(db, extraBatches: count - 4);
          final summary = (await OrderDao(db).orderSummaries()).single;
          expect(summary.batchPickingProgress.map((b) => b.batchId), ids);
          await t.pumpWidget(app(OrderPickProgress(order: summary), scale));
          await t.pumpAndSettle();
          final track = find.byKey(ValueKey('mobile-order-progress-$o'));
          for (final batch in summary.batchPickingProgress) {
            final segment =
                find.byKey(ValueKey('mobile-order-batch-${batch.batchId}'));
            final text = find.descendant(
                of: segment,
                matching: find.text(
                    batch.productCode + (batch.requiresTs ? ' · TS' : '')));
            expect(text, findsOneWidget);
            final bar = find.descendant(
                of: segment, matching: find.byType(LinearProgressIndicator));
            expect(t.getRect(text).left,
                greaterThanOrEqualTo(t.getRect(track).left));
            expect(t.getRect(text).right,
                lessThanOrEqualTo(t.getRect(track).right));
            expect(
                t.getRect(text).bottom, lessThanOrEqualTo(t.getRect(bar).top));
            expect(t.getCenter(text).dx, closeTo(t.getCenter(bar).dx, 0.1));
            expect(
                t.widget<LinearProgressIndicator>(bar).value, batch.fraction);
          }
          expect(find.textContaining('拣货进度 '), findsNothing);
          expect(t.takeException(), isNull);
          print(
              'MOBILE_TRACK width=$width scale=$scale batches=$count size=${t.getSize(track)}');
          if (width == 320 && scale == 1) await capture(t, 'progress-$count');
        });
      }
    }
  }
  test('live, paged and historical summaries preserve each batch and TS flag',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (o, ids) = await fixture.seedProgress(db);
    final dao = OrderDao(db);
    final initial =
        (await dao.orderSummariesPage(offset: 0, limit: 50)).orders.single;
    expect(initial.batchPickingProgress.map((b) => b.fraction),
        [0.5, 0.0, 1.0, 0.0]);
    expect(initial.batchPickingProgress.map((b) => b.requiresTs),
        [true, false, true, false]);
    final item = (await dao.orderDetail(o))
        .lines
        .firstWhere((l) => l.batch.id == ids[1])
        .item;
    await dao.updateOrderItemPicked(itemId: item.id, isPicked: true);
    expect(
        (await dao.orderSummaries())
            .single
            .batchPickingProgress
            .map((b) => b.fraction),
        [0.5, 1.0, 1.0, 0.0]);
    for (final status in [OrderStatus.picked, OrderStatus.done]) {
      await (db.update(db.orders)..where((r) => r.id.equals(o)))
          .write(OrdersCompanion(status: Value(status)));
      expect(
          (await dao.orderSummaries())
              .single
              .batchPickingProgress
              .map((b) => b.fraction),
          everyElement(1.0));
    }
    final history = await dao.searchCompletedOrderSummaries(
        mode: OrderSearchMode.waybill, query: 'WB1', offset: 0, limit: 50);
    expect(
        history.orders.single.batchPickingProgress.map((b) => b.batchId), ids);
    expect(history.orders.single.batchPickingProgress.map((b) => b.fraction),
        everyElement(1.0));
    expect(history.orders.single.totalBoxes, 45);
    expect((await db.select(db.orderItems).get()).length, 5);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    print(
        'MOBILE_PROGRESS live/paged/history: same four batches, flags and original status completion preserved; boxes45 lines5');
  });
  testWidgets('empty order has no false completion or aggregate counter',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await OrderDao(db).createOrder(
        waybillNo: 'EMPTY',
        merchantName: '空订单',
        orderDate: DateTime(2026, 12, 28));
    final summary = (await OrderDao(db).orderSummaries()).single;
    await t.pumpWidget(app(OrderPickProgress(order: summary), 1));
    expect(
        t
            .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .value,
        0);
    expect(find.textContaining('拣货进度 '), findsNothing);
    expect(t.takeException(), isNull);
  });
}
