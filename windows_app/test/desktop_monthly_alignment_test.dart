// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_monthly_report_test.dart' show seed;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

ScrollController stripController(WidgetTester t, Finder child) => t
    .widget<SingleChildScrollView>(find
        .ancestor(of: child, matching: find.byType(SingleChildScrollView))
        .first)
    .controller!;

void main() {
  setUpAll(loadCaptureFonts);
  Future<(AppDatabase, int)> mount(WidgetTester t) async {
    t.view.physicalSize = const Size(1024, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final batch = (await seed(db, rows: 2)).$1;
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await db.close();
    });
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {})))));
    await t.pumpAndSettle();
    return (db, batch);
  }

  testWidgets('summary centering divider and date weekdays', (t) async {
    await mount(t);
    final label = find.text('每日合计');
    final total = find.byKey(const ValueKey('monthly-day-total-1'));
    final paragraph = t.renderObject<RenderParagraph>(label);
    final glyphBoxes = paragraph.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 4));
    final labelCenter = paragraph.localToGlobal(glyphBoxes
        .map((box) => box.toRect())
        .reduce((a, b) => a.expandToInclude(b))
        .center);
    final totalBox = t.getRect(total);
    final centered = (labelCenter.dy - totalBox.center.dy).abs() < 1 &&
        (labelCenter.dx - 132).abs() < 1;
    final divider = find.byKey(const ValueKey('monthly-summary-divider'));
    final weekdays = find.byKey(const ValueKey('monthly-weekday-1'));
    final weekday = weekdays.evaluate().isNotEmpty &&
        t.widget<Text>(weekdays).data == '星期三' &&
        t.getTopLeft(weekdays).dy >
            t.getTopLeft(find.byKey(const ValueKey('monthly-day-1'))).dy;
    print(
        'SUMMARY_CENTER=$centered;DIVIDER=${divider.evaluate().isNotEmpty};WEEKDAY=$weekday');
    await captureDesktopUi(t, 'monthly-alignment');
    expect(centered, isTrue);
    expect(divider, findsOneWidget);
    expect(weekday, isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('whole date snapping and global absolute realignment', (t) async {
    final (_, batch) = await mount(t);
    final first = find.byKey(ValueKey('monthly-cell-$batch-1'));
    final header = find.byKey(const ValueKey('monthly-day-1'));
    final summary = find.byKey(const ValueKey('monthly-day-total-1'));
    final local = stripController(t, first);
    final global = stripController(t, summary);
    final second =
        stripController(t, find.byKey(ValueKey('monthly-cell-${batch + 1}-1')));
    await t.drag(first, const Offset(-183, 0));
    await t.pumpAndSettle();
    final snapped =
        (local.offset / 112 - (local.offset / 112).round()).abs() < .001;
    final independent =
        stripController(t, header).offset == 0 && second.offset == 0;
    final visibleSummary = find.byKey(const ValueKey('monthly-day-total-3'));
    await t.dragFrom(t.getCenter(visibleSummary), const Offset(-151, 0));
    await t.pumpAndSettle();
    final aligned = (local.offset - global.offset).abs() < 1 &&
        (second.offset - global.offset).abs() < 1;
    final globalSnap =
        (global.offset / 112 - (global.offset / 112).round()).abs() < .001;
    print(
        'LOCAL_SNAP=$snapped;ROW_INDEPENDENT=$independent;GLOBAL_REALIGN=$aligned;GLOBAL_SNAP=$globalSnap');
    expect(snapped, isTrue);
    expect(independent, isTrue);
    expect(aligned, isTrue);
    expect(globalSnap, isTrue);
    local.jumpTo(local.offset + 112);
    await t.pumpAndSettle();
    final bar = t.widget<Scrollbar>(find.byType(Scrollbar)).controller!;
    bar.jumpTo(bar.offset + 173);
    await t.pumpAndSettle();
    print(
        'BOTTOM_REALIGN=${local.offset == bar.offset};BOTTOM_OFFSET=${bar.offset}');
    expect(local.offset, bar.offset);
    expect(bar.offset % 112, closeTo(0, .01));
    bar.jumpTo(bar.position.maxScrollExtent);
    await t.pumpAndSettle();
    expect(bar.offset % 112, closeTo(0, .01));
    expect(find.byKey(const ValueKey('monthly-day-31')).hitTestable(),
        findsOneWidget);
    await captureDesktopUi(t, 'monthly-last-date');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('horizontal wheel snaps without affecting vertical list',
      (t) async {
    await mount(t);
    final summary = find.byKey(const ValueKey('monthly-day-total-2'));
    final controller = stripController(t, summary);
    await t.sendEventToBinding(PointerScrollEvent(
        position: t.getCenter(summary), scrollDelta: const Offset(149, 0)));
    await t.pumpAndSettle(const Duration(milliseconds: 150));
    print(
        'WHEEL_OFFSET=${controller.offset};WHEEL_SNAP=${controller.offset % 112 == 0}');
    expect(controller.offset, greaterThan(0));
    expect(controller.offset % 112, closeTo(0, .01));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets('reopening remembers day 21 and inventory remains live',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final batch = (await seed(db)).$1;
    await (db.update(db.batches)..where((b) => b.id.equals(batch)))
        .write(const BatchesCompanion(frozenBoxes: Value(10)));
    final store = MemoryDesktopStore();
    store.documents['workspace'] = jsonEncode({
      'schemaVersion': 2,
      'preset': 'c',
      'canvasWidths': {'c': 1440},
      'layouts': {
        'c': [
          {
            'id': 'monthly',
            'type': 'monthly-report',
            'rect': {'x': 24, 'y': 24, 'w': 1120, 'h': 720}
          }
        ]
      }
    });
    var workspace = await DesktopWorkspace.load(store: store);
    Widget app() => captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopDashboard(
                database: db,
                workspace: workspace,
                taskContext: DesktopTaskContext()
                  ..overviewDateRange = DateTimeRange(
                      start: DateTime(2026, 7), end: DateTime(2026, 7)),
                onOpenModule: (_) {},
                onNewOrder: () {}))));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      workspace.dispose();
      await db.close();
    });
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    final inventory = find.byKey(const ValueKey('monthly-stock-current'));
    final available = find.byKey(const ValueKey('monthly-stock-available'));
    final stock = inventory.evaluate().isNotEmpty &&
        t.widget<Text>(inventory).data == '实时库存 95 箱 / 2280 件' &&
        t.widget<Text>(available).data == '可用库存 80 箱 / 1920 件';
    print('LIVE_STOCK=$stock');
    final summary = find.byKey(const ValueKey('monthly-day-total-1'));
    stripController(t, summary).jumpTo(20 * 112);
    await t.pumpAndSettle();
    stripController(t, find.byKey(ValueKey('monthly-cell-$batch-21')))
        .jumpTo(22 * 112);
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    workspace.dispose();
    workspace = await DesktopWorkspace.load(store: store);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    final restored = stripController(t, summary).offset;
    final rowRestored =
        stripController(t, find.byKey(ValueKey('monthly-cell-$batch-21')))
            .offset;
    print(
        'REOPEN_DAY=${restored / 112 + 1};REOPEN_ROW_DAY=${rowRestored / 112 + 1}');
    expect(restored, 20 * 112);
    expect(rowRestored, 22 * 112);
    expect(stock, isTrue);
    final record = store.documents['monthly-report-monthly']!;
    await t.runAsync(() async {
      final directory =
          await Directory.systemTemp.createTemp('qrscan-monthly-position-');
      try {
        final fileStore =
            FileDesktopPreferenceStore(directory: () async => directory);
        await fileStore.write('monthly-report-monthly', record);
        final reopenedStore =
            FileDesktopPreferenceStore(directory: () async => directory);
        expect(await reopenedStore.read('monthly-report-monthly'), record);
        print('FILE_POSITION_ROUNDTRIP=true');
      } finally {
        await directory.delete(recursive: true);
      }
    });
    await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
        batchId: batch,
        type: StockMovementType.inAdjust,
        boxes: 2,
        movementDate: DateTime(2026, 12, 23)));
    await t.pumpAndSettle();
    expect(t.widget<Text>(inventory).data, '实时库存 97 箱 / 2328 件');
    expect(t.widget<Text>(available).data, '可用库存 82 箱 / 1968 件');
    print('STOCK_UPDATE=97/2328;AVAILABLE_UPDATE=82/1968');
    final stockBox = t.getRect(
        find.ancestor(of: inventory, matching: find.byType(Wrap)).first);
    final reportBox =
        t.getRect(find.byKey(const ValueKey('desktop-monthly-report')));
    expect(stockBox.center.dx, closeTo(reportBox.center.dx, 1));
    print(
        'STOCK_CENTER=${stockBox.center.dx};REPORT_CENTER=${reportBox.center.dx}');
    await (db.update(db.orders))
        .write(const OrdersCompanion(status: Value(OrderStatus.done)));
    await t.pumpAndSettle();
    expect(t.widget<Text>(available).data, '可用库存 87 箱 / 2088 件');
    print('RESERVATION_RELEASE=87/2088');
    await captureDesktopUi(t, 'monthly-persisted-stock');
    final bar = t.widget<Scrollbar>(find.byType(Scrollbar)).controller!;
    bar.jumpTo(21 * 112);
    await t.pump(const Duration(milliseconds: 150));
    await t.pumpAndSettle();
    expect(
        stripController(t, find.byKey(ValueKey('monthly-cell-$batch-22')))
            .offset,
        21 * 112);
    await t.tap(find.byKey(const ValueKey('monthly-next')));
    await t.pumpAndSettle();
    stripController(t, summary).jumpTo(4 * 112);
    await t.pump(const Duration(milliseconds: 150));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    workspace.dispose();
    workspace = await DesktopWorkspace.load(store: store);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(find.text('2026年 8月'), findsOneWidget);
    expect(stripController(t, summary).offset, 4 * 112);
    await t.tap(find.byKey(const ValueKey('monthly-previous')));
    await t.pumpAndSettle();
    expect(stripController(t, summary).offset, 21 * 112);
    expect(
        stripController(t, find.byKey(ValueKey('monthly-cell-$batch-22')))
            .offset,
        21 * 112);
    print('REOPEN_MONTH=8;AUGUST_DAY=5;JULY_DAY=22;RESET_ROW_MEMORY=true');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
