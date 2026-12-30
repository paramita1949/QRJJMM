// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_new_order.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('code only selection and name search $width/$height/$scale',
            (t) async {
          t.view.physicalSize = Size(width, height);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final p = await db.into(db.products).insert(ProductsCompanion.insert(
              code: '19723',
              name: '195mL上海花露水',
              boxesPerBoard: 40,
              piecesPerBox: 30));
          final p2 = await db.into(db.products).insert(ProductsCompanion.insert(
              code: '72067',
              name: '六神花露水195ML',
              boxesPerBoard: 40,
              piecesPerBox: 30));
          final b = await db.into(db.batches).insert(BatchesCompanion.insert(
              productId: p2,
              actualBatch: 'FBZAFEZ',
              dateBatch: '2029.7.31',
              initialBoxes: 100,
              boxesPerBoard: 40));
          final task = DesktopTaskContext()
            ..drafts['new-order'] = <String, Object?>{
              'number': 'CODE-ONLY',
              'merchant': '杜超日化',
              'product': p,
              'search': '19723 · 195mL上海花露水'
            };
          Widget app() => captureUi(MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: desktopCaptureTheme,
              builder: (c, child) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: DesktopNewOrderWorkspace(
                      database: db, task: task, onCreated: (_) {}))));
          final menu = find.byKey(const ValueKey('new-order-product'));
          Finder field() =>
              find.descendant(of: menu, matching: find.byType(TextField));
          await t.pumpWidget(app());
          await t.pumpAndSettle();
          expect(
              t
                  .widget<DropdownMenu<int>>(menu)
                  .dropdownMenuEntries
                  .map((e) => e.label),
              ['19723', '72067']);
          expect(t.widget<TextField>(field()).controller!.text, '19723');
          expect((task.drafts['new-order'] as Map)['product'], p);
          expect(find.text('该产品暂无可用库存批号'), findsOneWidget);
          await t.ensureVisible(menu);
          await t.tap(field());
          await t.enterText(field(), '六神');
          await t.pumpAndSettle();
          expect(find.widgetWithText(MenuItemButton, '72067').hitTestable(),
              findsOneWidget);
          expect(find.widgetWithText(MenuItemButton, '19723').hitTestable(),
              findsNothing);
          expect(find.text('六神花露水195ML'), findsNothing);
          await t
              .tap(find.widgetWithText(MenuItemButton, '72067').hitTestable());
          await t.pumpAndSettle();
          expect(t.widget<TextField>(field()).controller!.text, '72067');
          expect((task.drafts['new-order'] as Map)['product'], p2);
          expect((task.drafts['new-order'] as Map)['batch'], isNull);
          if (width == 1440 && height == 768 && scale == 1) {
            await captureDesktopUi(t, 'new-order-code-only');
          }
          final batch = find.byKey(ValueKey('new-order-batch-row-$b'));
          await t.ensureVisible(batch);
          await t.tap(batch);
          await t.pumpAndSettle();
          final boxes = find.byKey(const ValueKey('new-order-boxes'));
          await t.ensureVisible(boxes);
          await t.enterText(boxes, '10');
          final keep = find.byKey(const ValueKey('new-order-continue'));
          await t.ensureVisible(keep);
          await t.tap(keep);
          await t.pumpAndSettle();
          expect((await db.select(db.orderItems).get()).single.productId, p2);
          expect((await db.select(db.orderItems).get()).single.batchId, b);
          expect((await db.select(db.orderItems).get()).single.boxes, 10);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          await t.pumpWidget(app());
          await t.pumpAndSettle();
          expect(t.widget<TextField>(field()).controller!.text, '72067');
          expect((await db.select(db.products).get()).map((p) => p.name),
              ['195mL上海花露水', '六神花露水195ML']);
          expect(await db.select(db.stockMovements).get(), isEmpty);
          expect(t.takeException(), isNull);
          print([
            'CODE_ONLY',
            width,
            height,
            scale,
            t.getRect(menu),
            'legacy draft19723 normalized; name search selects72067; saved10boxes; nameskept'
          ]);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        });
      }
    }
  }
}
