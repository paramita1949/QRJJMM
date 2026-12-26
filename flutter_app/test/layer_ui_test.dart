import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/features/base_info/base_info_edit_screen.dart';
import 'package:qrscan_flutter/features/inventory/inventory_detail_screen.dart';

void main() {
  for (final width in [360.0, 600.0]) {
    for (final scale in [1.0, 1.5]) {
      testWidgets(
          'mobile layer configuration and physical stock width $width scale $scale',
          (t) async {
        t.view.physicalSize = Size(width, 1000);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final dao = ProductDao(db);
        final p = await dao.createProduct(
            code: '72067',
            name: '点数产品',
            boxesPerBoard: 40,
            piecesPerBox: 12,
            boxesPerLayer: const Value(8));
        final b = await dao.createBatch(
            productId: p,
            actualBatch: 'LAYER-B',
            dateBatch: '2026.12.26',
            initialBoxes: 100);
        Widget app(Widget child) => MaterialApp(
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: child);
        await t.pumpWidget(
            app(BaseInfoEditScreen(database: db, editingBatchId: b)));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(
            find.byKey(const Key('boxesPerLayerField')), 150,
            scrollable: find.byType(Scrollable).first);
        await t.pumpAndSettle();
        final inputs = find.descendant(
            of: find.byKey(const Key('boxesPerLayerField')),
            matching: find.byType(TextFormField));
        expect(t.widget<TextFormField>(inputs).controller!.text, '8');
        expect(find.text('满板规格：40箱（5层）'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(app(InventoryDetailScreen(database: db)));
        await t.pumpAndSettle();
        await t.ensureVisible(find.byKey(const Key('inventory-group-72067')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('inventory-group-72067')));
        await t.pumpAndSettle();
        expect(find.text('现存数量 100箱＝2板＋20箱（2层+4箱）'), findsOneWidget);
        expect(t.takeException(), isNull);
        // ignore: avoid_print
        print(
            'LAYER_MOBILE_UI=width:$width|scale:$scale|physical-quantity:100|layer-config:8');
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        await db.close();
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
