// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      for (final height in [600.0, 768.0]) {
        testWidgets(
            'receipt date anchored nullable and saved $width/$scale/$height',
            (t) async {
          await t.binding.setSurfaceSize(Size(width, height));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final dao = ProductDao(db);
          final p = await dao.createProduct(
              code: '20148',
              name: '六神喷雾花露水180ml',
              boxesPerBoard: 70,
              piecesPerBox: 30);
          final b = await dao.createBatch(
              productId: p,
              actualBatch: 'FBAADEZ',
              dateBatch: '2029.7.31',
              initialBoxes: 100);
          await (db.update(db.batches)..where((r) => r.id.equals(b)))
              .write(const BatchesCompanion(receivedAt: Value(null)));
          await db.into(db.stockMovements).insert(
              StockMovementsCompanion.insert(
                  batchId: b,
                  type: StockMovementType.orderOut,
                  boxes: 20,
                  movementDate: DateTime(2026, 12, 1)));
          final entry = (await dao.getBaseInfoEntry(b))!;
          final task = DesktopTaskContext();
          var saved = 0;
          Widget app() => captureUi(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: desktopCaptureTheme,
              builder: (c, child) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: Align(
                      alignment: Alignment.topRight,
                      child: SizedBox(
                          width: 440,
                          child: DesktopBaseEditor(
                              database: db,
                              task: task,
                              entry: entry,
                              onSaved: (_, __) => saved++,
                              onCancel: () {}))))));
          await t.pumpWidget(app());
          await t.pumpAndSettle();
          final button = find.byKey(const ValueKey('base-receivedAt'));
          final popup = find.byKey(const ValueKey('desktop-single-date-popup'));
          expect(find.text('入库日期：未填写'), findsOneWidget);
          Future<void> open() async {
            await t.ensureVisible(button);
            await t.tap(button);
            await t.pumpAndSettle();
          }

          await open();
          expect(popup, findsOneWidget);
          expect(find.byType(Dialog), findsNothing);
          expect(find.text('开始日期'), findsNothing);
          expect(find.text('结束日期'), findsNothing);
          expect(find.text('近7天'), findsNothing);
          final anchor = t.getRect(button), rect = t.getRect(popup);
          expect(rect.left, closeTo(anchor.left, 1));
          expect(rect.top - anchor.bottom, inInclusiveRange(0, 12));
          expect(rect.width, lessThanOrEqualTo(368));
          expect(rect.right, lessThanOrEqualTo(width));
          expect(rect.bottom, lessThanOrEqualTo(height));
          for (final barrier
              in t.widgetList<ModalBarrier>(find.byType(ModalBarrier))) {
            expect(barrier.color, isNull);
          }
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect(find.text('入库日期：未填写'), findsOneWidget);
          expect((await db.select(db.batches).get()).single.receivedAt, isNull);
          await open();
          await t.tapAt(const Offset(1, 1));
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect(find.text('入库日期：未填写'), findsOneWidget);
          await open();
          final picker = find.byType(CalendarDatePicker);
          final initial = t.widget<CalendarDatePicker>(picker).initialDate!;
          final expected = DateTime(initial.year, initial.month, 17);
          if (width == 1440 && scale == 1 && height == 768) {
            await captureDesktopUi(t, 'inbound-mini-calendar');
          }
          await t.tap(find
              .descendant(of: picker, matching: find.text('17'))
              .hitTestable());
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect((task.drafts['base-editor-$b'] as Map)['receivedAt'],
              expected.toIso8601String());
          expect((await db.select(db.batches).get()).single.receivedAt, isNull,
              reason: 'calendar changes draft only until save');
          final codeDate = t
              .widget<TextField>(find.byKey(const ValueKey('base-dateBatch')))
              .controller!
              .text;
          expect(codeDate, '2029.7.31');
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          await t.pumpWidget(app());
          await t.pumpAndSettle();
          await t.ensureVisible(button);
          expect(
              find.text('入库日期：${expected.toIso8601String().substring(0, 10)}'),
              findsOneWidget);
          await open();
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect((task.drafts['base-editor-$b'] as Map)['receivedAt'],
              expected.toIso8601String());
          final save = find.byKey(const ValueKey('base-save'));
          await t.ensureVisible(save);
          await t.tap(save);
          await t.pumpAndSettle();
          expect(saved, 1);
          final row = (await db.select(db.batches).get()).single;
          expect(row.receivedAt, expected);
          expect(row.dateBatch, '2029.7.31');
          expect(row.initialBoxes, 100);
          expect((await db.select(db.stockMovements).get()).single.boxes, 20);
          print([
            'INBOUND_DATE',
            width,
            scale,
            height,
            'anchor',
            anchor,
            'popup',
            rect,
            'null-cancel',
            'draft17',
            'saved',
            expected,
            'initial100/out20 unchanged'
          ]);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        });
      }
    }
  }
  testWidgets(
      'filled inbound date opens its original month without inferring date batch',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = ProductDao(db);
    final p = await dao.createProduct(
        code: 'P', name: '产品', boxesPerBoard: 40, piecesPerBox: 12);
    final b = await dao.createBatch(
        productId: p,
        actualBatch: 'B',
        dateBatch: '2099.12.31',
        initialBoxes: 100,
        receivedAt: DateTime(2026, 1, 5));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopBaseEditor(
                database: db,
                task: DesktopTaskContext(),
                entry: await dao.getBaseInfoEntry(b),
                onSaved: (_, __) {},
                onCancel: () {}))));
    await t.pumpAndSettle();
    final button = find.byKey(const ValueKey('base-receivedAt'));
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(
        t
            .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
            .initialDate,
        DateTime(2026, 1, 5));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect((await db.select(db.batches).get()).single.receivedAt,
        DateTime(2026, 1, 5));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
