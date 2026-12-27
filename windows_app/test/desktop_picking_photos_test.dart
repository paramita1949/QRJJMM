// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_picking_summary.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';
import 'desktop_ui_capture.dart';

String photo(int red) =>
    base64Encode(img.encodePng(img.fill(img.Image(width: 120, height: 80),
        color: img.ColorRgb8(red, 90, 130))));

void main() {
  setUpAll(loadCaptureFonts);
  late AppDatabase db;
  late DesktopData data;
  late int product, batch;
  late List<String> photos;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    data = DesktopData(db);
    photos = [photo(20), photo(150), photo(220)];
    product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '72067',
        name: '六神花露水195ML',
        piecesPerBox: 30,
        boxesPerBoard: 40));
    batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'FCKBPEZ',
        dateBatch: '2029.9.10',
        initialBoxes: 500,
        boxesPerBoard: 40,
        boxesPerLayer: const Value(8),
        location: const Value('4楼-C-A 4楼-过道'),
        locationImages: Value(encodeLocationPhotos(photos))));
    for (final (id, count, picked) in [(1, 50, false), (2, 205, true)]) {
      await db.into(db.orders).insert(OrdersCompanion.insert(
          id: Value(id),
          waybillNo: '169976$id',
          merchantName: '杰煌百货配送仓长商家名称',
          orderDate: DateTime(2026, 6, 4),
          scannerGun: const Value('4号')));
      await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
          orderId: id,
          productId: product,
          batchId: batch,
          boxes: count,
          piecesPerBox: 30,
          boxesPerBoard: 40,
          isPicked: Value(picked)));
    }
  });
  tearDown(() => db.close());
  Future<void> mount(WidgetTester t,
      {double width = 1024,
      double scale = 1,
      bool picked = false,
      List<int>? opened}) async {
    await t.binding.setSurfaceSize(Size(width, scale == 1 ? 600 : 768));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final rows = await data.watchPickingSummary(picked: picked).first;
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
                onOpenOrder: opened?.add,
                onOpenBatch: (_) {})))));
    await t.pumpAndSettle();
    await t.tap(find.text('72067'));
    await t.pumpAndSettle();
  }

  Future<void> end(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  }

  for (final picked in [false, true]) {
    for (final width in [
      800.0,
      851.0,
      852.0,
      911.0,
      912.0,
      1024.0,
      1366.0,
      1440.0,
      1920.0
    ]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('photos beside sources or below $picked $width/$scale',
            (t) async {
          await mount(t, picked: picked, width: width, scale: scale);
          final preview = find.byType(LocationPhotoPreview);
          expect(preview, findsOneWidget);
          expect(t.widget<LocationPhotoPreview>(preview).images, photos);
          final sources = find.byKey(const ValueKey('desktop-source-orders'));
          final photoRect = t.getRect(preview), sourceRect = t.getRect(sources);
          final side = width >= (scale == 1 ? 852 : 932);
          if (side) {
            expect(photoRect.left - sourceRect.right, closeTo(12, .1));
            expect(photoRect.top, closeTo(sourceRect.top, .1));
          } else {
            expect(photoRect.top, greaterThanOrEqualTo(sourceRect.bottom));
          }
          expect(sourceRect.width, lessThanOrEqualTo(640));
          expect(photoRect.width, lessThanOrEqualTo(280));
          expect(photoRect.left, greaterThanOrEqualTo(0));
          expect(photoRect.right, lessThanOrEqualTo(width));
          print(
              'PHOTO_LAYOUT picked=$picked width=$width scale=$scale source=$sourceRect photo=$photoRect side=$side');
          if (width == 1440 && scale == 1) {
            await t.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 100));
            });
            await captureDesktopUi(t,
                picked ? 'picking-photos-picked' : 'picking-photos-unpicked');
          }
          await end(t);
        });
      }
    }
  }
  testWidgets(
      'mouse swipe arrows enlarge current photo and Escape preserves context',
      (t) async {
    final opened = <int>[];
    await mount(t, opened: opened);
    final pages = find.byKey(const ValueKey('location-preview-pages'));
    expect(pages, findsOneWidget);
    final horizontal = t
        .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('desktop-summary-horizontal')))
        .controller!;
    final before = horizontal.offset;
    final mouse = await t.startGesture(t.getCenter(pages) + const Offset(80, 0),
        kind: PointerDeviceKind.mouse);
    await mouse.moveBy(const Offset(-20, 0));
    await t.pump(const Duration(milliseconds: 30));
    await mouse.moveBy(const Offset(-190, 0));
    await t.pump(const Duration(milliseconds: 150));
    await mouse.up();
    await t.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    expect(horizontal.offset, before);
    await t.tap(find.byTooltip('下一张预览'));
    await t.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    await t.binding.setSurfaceSize(const Size(800, 600));
    await t.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('location-preview-main')));
    await t.pumpAndSettle();
    expect(find.text('库位图片 3/3'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsWidgets);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('库位图片 3/3'), findsNothing);
    expect(find.text('3 / 3'), findsOneWidget);
    expect(opened, isEmpty);
    await t.tap(find.byKey(const ValueKey('desktop-source-quantity-1')));
    expect(opened, [1]);
    await end(t);
  });
  testWidgets(
      'photo association deduplicates matching batches and reacts to edits',
      (t) async {
    final duplicate = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'FCKBPEZ',
        dateBatch: '2029.9.10',
        initialBoxes: 5,
        boxesPerBoard: 40,
        locationImages: Value(encodeLocationPhotos([photos[1], photo(240)]))));
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: 1,
        productId: product,
        batchId: duplicate,
        boxes: 5,
        piecesPerBox: 30,
        boxesPerBoard: 40));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'OTHER',
        dateBatch: '2029.9.10',
        initialBoxes: 5,
        boxesPerBoard: 40,
        locationImages: Value(encodeLocationPhotos([photo(250)]))));
    await mount(t);
    expect(
        t
            .widget<LocationPhotoPreview>(find.byType(LocationPhotoPreview))
            .images,
        [...photos, photo(240)]);
    final next = data.watchPickingSummary(picked: false).firstWhere(
        (rows) => (rows.single as dynamic).locationPhotos.length == 2);
    await (db.update(db.batches)..where((b) => b.id.equals(batch)))
        .write(const BatchesCompanion(locationImages: Value('bad-json')));
    final rows = await next;
    expect((rows.single as dynamic).locationPhotos, [photos[1], photo(240)]);
    expect(rows.single.boxes, 55);
    await end(t);
  });
  testWidgets(
      'single photo has no paging controls and missing photos reserve no space',
      (t) async {
    await (db.update(db.batches)..where((b) => b.id.equals(batch))).write(
        BatchesCompanion(
            locationImages: Value(encodeLocationPhotos([photos.first]))));
    await mount(t);
    expect(find.byType(LocationPhotoPreview), findsOneWidget);
    expect(find.byTooltip('下一张预览'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await (db.update(db.batches)..where((b) => b.id.equals(batch)))
        .write(const BatchesCompanion(locationImages: Value('[]')));
    await mount(t);
    expect(find.byType(LocationPhotoPreview), findsNothing);
    expect(t.getSize(find.byKey(const ValueKey('desktop-source-orders'))).width,
        640);
    await end(t);
  });
}
