// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';

void main() {
  testWidgets(
      'editor saves multiple photos, removes one, clears all and reloads',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = ProductDao(db);
    final image = img.Image(width: 1, height: 1);
    final first = base64Encode(img.encodePng(image));
    img.fill(image, color: img.ColorRgb8(200, 100, 50));
    final second = base64Encode(img.encodePng(image));
    final p = await dao.createProduct(
        code: 'PHOTO', name: '测试成品', boxesPerBoard: 40, piecesPerBox: 12);
    final id = await dao.createBatch(
        productId: p,
        actualBatch: 'B1',
        dateBatch: 'D1',
        initialBoxes: 10,
        location: '4楼 A01',
        locationImages: [first, second]);
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pumpAndSettle();
      }
    }

    Future<void> open(int revision) async {
      final entry = (await dao.getBaseInfoEntry(id))!;
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: DesktopBaseEditor(
                  key: ValueKey(revision),
                  database: db,
                  task: DesktopTaskContext(),
                  entry: entry,
                  onSaved: (_, __) {},
                  onCancel: () {}))));
      await settle();
    }

    Future<void> save() async {
      final button = find.byKey(const Key('base-save'));
      await t.ensureVisible(button);
      await t.tap(button);
      await settle();
    }

    Future<List<String>> stored() async => decodeLocationPhotos(
        (await dao.getBaseInfoEntry(id))!.batch.locationImages);
    await open(1);
    expect(t.widget<LocationPhotos>(find.byType(LocationPhotos)).images,
        [first, second]);
    t.widget<LocationPhotos>(find.byType(LocationPhotos)).onChanged!([second]);
    await t.pumpAndSettle();
    await save();
    expect(await stored(), [second]);
    await open(2);
    expect(
        t.widget<LocationPhotos>(find.byType(LocationPhotos)).images, [second]);
    t
        .widget<LocationPhotos>(find.byType(LocationPhotos))
        .onChanged!([second, first]);
    await t.pumpAndSettle();
    await save();
    expect(await stored(), [second, first]);
    await open(3);
    t.widget<LocationPhotos>(find.byType(LocationPhotos)).onChanged!([]);
    await t.pumpAndSettle();
    await save();
    expect(await stored(), isEmpty);
    final entry = (await dao.getBaseInfoEntry(id))!;
    expect(entry.currentBoxes, 10);
    expect(entry.batch.location, '4楼 A01');
    print(
        'LOCATION_EDITOR_SAVE=2->1->2->0;RELOAD=true;STOCK=10;LOCATION_UNCHANGED=true');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    // Let Drift complete its deferred query-stream cancellation on unmount.
    await t.pumpAndSettle();
  });
}
