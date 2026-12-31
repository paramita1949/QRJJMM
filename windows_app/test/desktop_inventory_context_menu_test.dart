// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_inventory.dart';
import 'desktop_ui_capture.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1920.0]) {
    testWidgets(
        'right down opens name and switches A to B without modal barrier $width',
        (t) async {
      t.view.physicalSize = Size(width, 768);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: '00123', name: '测试品名', boxesPerBoard: 40, piecesPerBox: 30));
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'AB',
          dateBatch: '2029.1.8',
          initialBoxes: 298,
          boxesPerBoard: 40));
      await t.pumpWidget(captureUi(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: desktopCaptureTheme,
          home: Scaffold(
              body: DesktopInventory(
                  database: db, layoutStore: MemoryDesktopStore())))));
      await t.pumpAndSettle();
      final initial =
          t.getRect(find.byKey(const ValueKey('inventory-header-initial')));
      final physical =
          t.getRect(find.byKey(const ValueKey('inventory-header-total')));
      expect(physical.left, initial.right);
      expect(find.text('实物件'), findsOneWidget);
      expect(find.text('总数'), findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('inventory-cell-boards-1')),
              matching: find.text('7板')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('inventory-cell-loose-1')),
              matching: find.text('18箱')),
          findsOneWidget);
      final barriers = find.byType(ModalBarrier).evaluate().length;
      final name = find.byKey(const ValueKey('inventory-header-name'));
      final old = t.getRect(name);
      final press = await t.startGesture(old.topLeft + const Offset(10, 10),
          buttons: kSecondaryMouseButton);
      await t.pump();
      expect(
          find.byKey(const ValueKey('inventory-context-menu')), findsOneWidget);
      expect(find.text('品名 · 列操作'), findsOneWidget);
      expect(find.byType(ModalBarrier).evaluate().length, barriers);
      await press.up();
      await t.pump();
      final date = find.byKey(const ValueKey('inventory-header-date'));
      final switchTo = await t.startGesture(
          t.getRect(date).topLeft + const Offset(10, 10),
          buttons: kSecondaryMouseButton);
      await t.pump();
      expect(find.text('失效日期 · 列操作'), findsOneWidget);
      expect(find.text('品名 · 列操作'), findsNothing);
      expect(
          find.byKey(const ValueKey('inventory-context-menu')), findsOneWidget);
      await switchTo.up();
      await t.pump();
      final back = await t.startGesture(old.topLeft + const Offset(10, 10),
          buttons: kSecondaryMouseButton);
      await t.pump();
      await back.up();
      final bounds =
          t.getRect(find.byKey(const ValueKey('inventory-context-menu')));
      expect(bounds.width, lessThanOrEqualTo(216));
      expect(bounds.left, greaterThanOrEqualTo(8));
      expect(bounds.right, lessThanOrEqualTo(width - 8));
      expect(bounds.bottom, lessThanOrEqualTo(768 - 8));
      if (width == 1920) {
        await captureDesktopUi(t, 'inventory-polished-context-menu');
      }
      await t.tap(find.text('折叠此列'));
      await t.pumpAndSettle();
      expect(t.getSize(name).width, 28);
      expect(
          t.getRect(find.byKey(const ValueKey('inventory-expand-name'))).bottom,
          lessThanOrEqualTo(t.getRect(name).top));
      await t.tap(find.byKey(const ValueKey('inventory-expand-name')));
      await t.pumpAndSettle();
      expect(t.getRect(name), old);
      final again = await t.startGesture(old.topLeft + const Offset(10, 10),
          buttons: kSecondaryMouseButton);
      await again.up();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(
          find.byKey(const ValueKey('inventory-context-menu')), findsNothing);
      final outside = await t.startGesture(old.topLeft + const Offset(10, 10),
          buttons: kSecondaryMouseButton);
      await outside.up();
      await t.pump();
      await t.tap(find.byKey(const ValueKey('desktop-inventory-search')));
      await t.pump();
      expect(
          find.byKey(const ValueKey('inventory-context-menu')), findsNothing);
      expect(t.takeException(), isNull);
      print(
          'CONTEXT_MENU width=$width pointerDownOneFrame=true nameWholeHeader=true switchAtoBOneClick=true noBarrier=true compact216=true foldRestore=true escapeOutsideClose=true');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
