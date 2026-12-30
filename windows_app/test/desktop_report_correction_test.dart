// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'package:qrscan_windows/features/desktop/desktop_scanner_manager.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_monthly_report_test.dart' as monthly;
import 'desktop_ui_capture.dart';

Finder key(String s) => find.byKey(ValueKey(s));
Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pumpAndSettle();
}

void viewport(WidgetTester t, double width, double height) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, height);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('correction scanner fits short names without leading icons',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    for (final v in ['1号', '3号', '4号']) {
      await OrderDao(db).addScannerGunOption(v);
    }
    viewport(t, 800, 600);
    for (final scale in [1.0, 1.25, 1.5]) {
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          builder: (c, w) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: w!),
          home: Scaffold(
              body: Align(
                  alignment: Alignment.topLeft,
                  child: DesktopScannerDropdown(
                      database: db, selected: '1号', onChanged: (_) {}))))));
      await t.pumpAndSettle();
      await t.tap(key('desktop-scanner-menu'));
      await t.pumpAndSettle();
      final panel = find.byWidgetPredicate(
          (w) => w is SizedBox && w.width != null && w.child is Padding);
      final width = t.getSize(panel).width;
      print('CORRECTION_SCANNER scale=$scale width=$width');
      if (scale == 1) await captureDesktopUi(t, 'correction-scanner');
      expect(width, lessThanOrEqualTo(152));
      expect(
          find.descendant(of: panel, matching: find.text('扫码枪')), findsNothing);
      expect(find.byTooltip('关闭扫码枪面板'), findsNothing);
      for (final name in ['1号', '3号', '4号']) {
        final label = find.descendant(
            of: key('desktop-scanner-option-$name'), matching: find.text(name));
        expect(t.getCenter(label).dx, closeTo(t.getCenter(panel).dx, .5));
      }
      expect(
          find.descendant(
              of: key('desktop-scanner-option-1号'),
              matching: find.byType(Icon)),
          findsNothing);
      expect(
          find.descendant(
              of: key('desktop-scanner-option-3号'),
              matching: find.byType(Icon)),
          findsNothing);
      expect(find.byTooltip('清除选择'), findsOneWidget);
      expect(find.byTooltip('管理扫码枪'), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    }
  });
  testWidgets('correction daily columns and source opens beside visible card',
      (t) async {
    viewport(t, 1366, 768);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await monthly.seed(db, rows: 2);
    final store = MemoryDesktopStore();
    store.documents['workspace'] = jsonEncode({
      'schemaVersion': 2,
      'preset': 'c',
      'canvasWidths': {'c': 1366},
      'layouts': {
        'c': [
          {
            'id': 'daily-report',
            'type': 'daily-report',
            'rect': {'x': 24, 'y': 24, 'w': 336, 'h': 620}
          },
          {
            'id': 'date-range',
            'type': 'date-range',
            'rect': {'x': 1000, 'y': 24, 'w': 320, 'h': 560}
          }
        ]
      }
    });
    final w = await DesktopWorkspace.load(store: store);
    addTearDown(w.dispose);
    final original = jsonEncode(w.savedDocument);
    final task = DesktopTaskContext()
      ..overviewDateRange =
          DateTimeRange(start: DateTime(2026, 7, 1), end: DateTime(2026, 7, 1));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopDashboard(
                database: db,
                workspace: w,
                taskContext: task,
                onOpenModule: (_) {},
                onNewOrder: () {})))));
    await t.pumpAndSettle();
    final card = key('canvas-card-daily-report');
    final bounds = t.getRect(card);
    final header = find.descendant(of: card, matching: find.text('箱数'));
    final boxes = find.descendant(of: card, matching: find.text('5')).first;
    print(
        'CORRECTION_DAILY headerCenter=${t.getCenter(header).dx} boxesCenter=${t.getCenter(boxes).dx}');
    expect(t.getCenter(header).dx, closeTo(t.getCenter(boxes).dx, 1));
    await t.tap(boxes);
    await t.pumpAndSettle();
    expect(card.hitTestable(), findsOneWidget);
    expect(t.getRect(card), bounds);
    expect(find.text('返回工作台'), findsNothing);
    final panel = key('desktop-daily-right-panel');
    expect(panel, findsOneWidget);
    expect(t.getRect(panel).left - bounds.right, closeTo(8, 1));
    expect(t.getRect(panel).top, closeTo(bounds.top, 1));
    print(
        'ADJACENT_DAILY gap=${t.getRect(panel).left - bounds.right} top=${t.getRect(panel).top - bounds.top}');
    expect(t.getSize(panel).width, lessThanOrEqualTo(560));
    expect(find.text('WB-LONG-001'), findsOneWidget);
    await captureDesktopUi(t, 'correction-daily-right');
    await t.tap(find.text('WB-LONG-001'));
    await t.pumpAndSettle();
    expect(find.text('订单详情'), findsOneWidget);
    expect(card.hitTestable(), findsOneWidget);
    await t.tap(find.byTooltip('返回订单来源'));
    await t.pumpAndSettle();
    expect(find.text('WB-LONG-001'), findsOneWidget);
    await t.tap(key('desktop-daily-back'));
    await t.pumpAndSettle();
    expect(panel, findsNothing);
    expect(jsonEncode(w.savedDocument), original);
    print(
        'CORRECTION_DAILY inlineRight=true originalCardVisible=true geometryUnchanged=true');
    expect(t.takeException(), isNull);
    await close(t);
  });
  testWidgets(
      'correction monthly local row versus whole table drag and contrast',
      (t) async {
    viewport(t, 1366, 768);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ids = await monthly.seed(db, rows: 2);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {})))));
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'correction-monthly-highlight');
    final a = key('monthly-cell-${ids.$1}-1'),
        b = key('monthly-cell-${ids.$1 + 1}-1');
    final header = key('monthly-day-1'), total = key('monthly-day-total-1');
    final ax = t.getTopLeft(a).dx,
        bx = t.getTopLeft(b).dx,
        hx = t.getTopLeft(header).dx,
        tx = t.getTopLeft(total).dx;
    await t.drag(a, const Offset(-160, 0));
    await t.pumpAndSettle();
    print(
        'CORRECTION_MONTHLY local=${t.getTopLeft(a).dx - ax} other=${t.getTopLeft(b).dx - bx} header=${t.getTopLeft(header).dx - hx}');
    expect(t.getTopLeft(a).dx, lessThan(ax - 80));
    expect(t.getTopLeft(b).dx, bx);
    expect(t.getTopLeft(header).dx, hx);
    expect(t.getTopLeft(total).dx, tx);
    final a2 = t.getTopLeft(a).dx;
    await t.drag(total, const Offset(-160, 0));
    await t.pumpAndSettle();
    final delta = t.getTopLeft(header).dx - hx;
    expect(delta, lessThan(-80));
    // A global drag synchronizes absolute columns, including a row that was
    // previously scrolled locally; it does not add the old independent offset.
    expect(t.getTopLeft(a).dx - ax, closeTo(delta, 1));
    expect(t.getTopLeft(b).dx - bx, closeTo(delta, 1));
    expect(t.getTopLeft(total).dx - tx, closeTo(delta, 1));
    final barFinder = find.byWidgetPredicate((w) =>
        w is Scrollbar &&
        w.scrollbarOrientation == ScrollbarOrientation.bottom);
    expect(barFinder, findsOneWidget);
    final bar = t.widget<Scrollbar>(barFinder);
    expect(bar.thumbVisibility, isTrue);
    expect(bar.interactive, isTrue);
    expect(bar.thickness, 15);
    final filled = t.widget<Container>(key('monthly-filled-${ids.$1}-1'));
    expect(
        (filled.decoration as BoxDecoration).color, isNot(Colors.transparent));
    final line = t.widget<Container>(find
        .descendant(
            of: key('monthly-row-${ids.$1}'),
            matching: key('monthly-column-separator-0'))
        .first);
    final border = ((line.decoration as BoxDecoration).border as Border).right;
    expect(border.width, greaterThanOrEqualTo(1));
    print(
        'CORRECTION_MONTHLY global=$delta localBeforeGlobal=${a2 - ax} absoluteColumnsSynchronized=true filled=true separator=${border.width}');
    await captureDesktopUi(t, 'correction-monthly');
    expect(t.takeException(), isNull);
    await close(t);
  });
}
