// ignore_for_file: avoid_print
import 'dart:ui' show PointerDeviceKind;
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_components.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(() async {
    await loadCaptureFonts();
    final font = File('C:/Windows/Fonts/msyh.ttc').existsSync()
        ? 'C:/Windows/Fonts/msyh.ttc'
        : 'C:/Windows/Fonts/segoeui.ttf';
    await (FontLoader('Microsoft YaHei UI')
          ..addFont(File(font)
              .readAsBytes()
              .then(ByteData.sublistView)))
        .load();
  });
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('inbound hover only clipped values $width/$scale', (t) async {
        t.view.physicalSize = Size(width, 768);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final dao = ProductDao(db);
        final p = await dao.createProduct(
            code: '20148', name: '六神花露水', boxesPerBoard: 70, piecesPerBox: 30);
        final id = await dao.createBatch(
            productId: p,
            actualBatch: 'FBZAFEZ',
            dateBatch: '2029.7.31',
            initialBoxes: 10);
        final task = DesktopTaskContext()..baseProductId = p;
        await t.pumpWidget(captureUi(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: desktopCaptureTheme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: DesktopBaseWorkspace(
                    database: db,
                    task: task,
                    onOpenInventory: (_) {},
                    onOpenOrders: (_) {})))));
        await t.pumpAndSettle();
        for (final col in ['code', 'batch', 'date']) {
          final cell = find.byKey(ValueKey('base-ledger-$col-$id'));
          expect(find.descendant(of: cell, matching: find.byType(Tooltip)),
              findsNothing);
        }
        final batch = find.byKey(ValueKey('base-ledger-batch-$id'));
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(1, 1));
        await mouse.moveTo(t.getCenter(batch));
        await t.pump(const Duration(seconds: 1));
        expect(
            find.byWidgetPredicate(
                (w) => w is Tooltip && w.message == 'FBZAFEZ'),
            findsNothing);
        await mouse.removePointer();
        await t.tap(batch);
        await t.pumpAndSettle();
        expect(task.baseBatchId, id);
        if (width == 1440 && scale == 1) {
          await captureDesktopUi(t, 'inbound-no-repeat-hover');
        }
        expect(t.takeException(), isNull);
        print([
          'INBOUND_HOVER',
          width,
          scale,
          t.getRect(batch),
          'no repeating tooltip; row selection preserved'
        ]);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      });
      testWidgets('blue boxes and boards preserve progress $width/$scale',
          (t) async {
        t.view.physicalSize = Size(width, 768);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final theme = desktopCaptureTheme;
        await t.pumpWidget(captureUi(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: const Scaffold(
                body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                        width: 310,
                        child: DesktopOrderBatchTrack(batches: [
                          DesktopOrderBatchProgress(1, 'FBJAAEZ', false, 1, 1,
                              productCode: '20148',
                              dateBatch: '2029.8.9',
                              boxes: 609,
                              boxesPerBoard: 70),
                          DesktopOrderBatchProgress(2, 'FBZAFEZ', false, 0, 1,
                              productCode: '19723',
                              dateBatch: '2029.7.31',
                              boxes: 10,
                              boxesPerBoard: 70),
                        ])))))));
        await t.pumpAndSettle();
        for (final text in ['609箱', '8板+49箱', '10箱']) {
          final label = t.widget<Text>(find.text(text));
          expect(label.style!.color, theme.colorScheme.primary);
          expect(label.style!.fontWeight, FontWeight.w600);
        }
        expect(t.widget<Text>(find.text('20148')).style!.color,
            theme.colorScheme.onSurface);
        final node = find.byKey(const ValueKey('desktop-card-batch-segment-1'));
        expect(t.widget<Tooltip>(node).message, 'FBJAAEZ · 2029.8.9');
        final bar = find.descendant(
            of: node, matching: find.byType(LinearProgressIndicator));
        expect(t.widget<LinearProgressIndicator>(bar).color,
            const Color(0xFF15803D));
        expect(t.widget<LinearProgressIndicator>(bar).value, 1);
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(700, 700));
        await mouse.moveTo(t.getCenter(node));
        await t.pumpAndSettle();
        expect(t.widget<Text>(find.text('609箱')).style!.color,
            theme.colorScheme.primary);
        if (width == 1440 && scale == 1) {
          await captureDesktopUi(t, 'blue-progress-quantities');
        }
        await mouse.removePointer();
        expect(find.textContaining('0板'), findsNothing);
        expect(t.takeException(), isNull);
        print([
          'PROGRESS_BLUE',
          width,
          scale,
          t.getRect(node),
          '609箱 / 8板+49箱 primary600; green progress1 unchanged'
        ]);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      });
    }
  }
  testWidgets('clipped inbound batch retains full value hover', (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = ProductDao(db);
    final p = await dao.createProduct(
        code: '20148', name: '六神花露水', boxesPerBoard: 70, piecesPerBox: 30);
    const long = 'LONG-BATCH-CODE-2026-EXTRA';
    final id = await dao.createBatch(
        productId: p,
        actualBatch: long,
        dateBatch: '2029.7.31',
        initialBoxes: 10);
    final task = DesktopTaskContext()..baseProductId = p;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopBaseWorkspace(
                database: db,
                task: task,
                onOpenInventory: (_) {},
                onOpenOrders: (_) {}))));
    await t.pumpAndSettle();
    final cell = find.byKey(ValueKey('base-ledger-batch-$id'));
    expect(
        t
            .widget<Tooltip>(
                find.descendant(of: cell, matching: find.byType(Tooltip)))
            .message,
        long);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets(
      'dark theme quantities use primary while completion remains green',
      (t) async {
    final theme = ThemeData.dark();
    await t.pumpWidget(MaterialApp(
        theme: theme,
        home: const Scaffold(
            body: DesktopOrderBatchTrack(batches: [
          DesktopOrderBatchProgress(1, 'B', false, 1, 1,
              productCode: '72067', boxes: 80, boxesPerBoard: 40)
        ]))));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.text('80箱')).style!.color,
        theme.colorScheme.primary);
    expect(t.widget<Text>(find.text('2板')).style!.color,
        theme.colorScheme.primary);
    expect(
        t
            .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .color,
        const Color(0xFF4ADE80));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
