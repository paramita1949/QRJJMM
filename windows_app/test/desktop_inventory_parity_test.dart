// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'inventory has stocktake and equal identity hierarchy without tutorial',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '20148', name: '测试品', boxesPerBoard: 40, piecesPerBox: 12));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'ABCDEF',
        dateBatch: '2029.9.25',
        initialBoxes: 20,
        boxesPerBoard: 40));
    await t.pumpWidget(captureUi(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: desktopCaptureTheme,
        home: Scaffold(body: DesktopInventory(database: db)))));
    await t.pumpAndSettle();
    print(
        'STOCKTAKE_ENTRY=${find.byKey(const ValueKey('desktop-inventory-stocktake')).evaluate().length}');
    expect(find.byKey(const ValueKey('desktop-inventory-stocktake')),
        findsOneWidget);
    for (final n in ['code', 'batch', 'date']) {
      expect(find.byKey(ValueKey('inventory-cell-$n-1')), findsOneWidget);
      expect(find.byKey(ValueKey('inventory-header-$n')), findsOneWidget);
    }
    final code = t.getRect(find.byKey(const ValueKey('inventory-cell-code-1')));
    final batch =
        t.getRect(find.byKey(const ValueKey('inventory-cell-batch-1')));
    final date = t.getRect(find.byKey(const ValueKey('inventory-cell-date-1')));
    expect(code.right, lessThanOrEqualTo(batch.left));
    expect(batch.right, lessThanOrEqualTo(date.left));
    expect(find.textContaining('点击批号在右侧'), findsNothing);
    final row = find.byKey(const ValueKey('desktop-inventory-1'));
    final tips = find.descendant(of: row, matching: find.byType(Tooltip));
    expect(t.widgetList<Tooltip>(tips).map((tip) => tip.message), ['测试品']);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final names = find.text('测试品').evaluate().length;
    await mouse.moveTo(code.center);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('测试品'), findsNWidgets(names + 1));
    await captureDesktopUi(t, 'inventory-code-hover');
    final boards = find.byKey(const ValueKey('inventory-cell-boards-1'));
    await t.ensureVisible(boards);
    await t.pumpAndSettle();
    await mouse.moveTo(t.getCenter(boards));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('测试品'), findsNWidgets(names));
    expect(find.text('0板'), findsOneWidget);
    await captureDesktopUi(t, 'inventory-boards-hover');
    await mouse.removePointer();
    await t.tap(boards);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-inventory-context')),
        findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await db.close();
  });
  test('Windows feedback uses desktop notice, never bottom messenger', () {
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    final legacy = files
        .where((f) => f.readAsStringSync().contains('ScaffoldMessenger.of('))
        .map((f) => f.path)
        .toList();
    print('LEGACY_BOTTOM_FEEDBACK=$legacy');
    expect(legacy, isEmpty);
  });
}
