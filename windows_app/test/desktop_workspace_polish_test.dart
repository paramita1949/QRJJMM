// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_scanner_manager.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_order_labels_test.dart' as labels;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String s) => find.byKey(ValueKey(s));
void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'transaction: label identity is inside preview and dialog is compact',
      (t) async {
    fixture.viewport(t, 1920);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: labels.fixture(2000),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    readResume: (_) async => null,
                    fontLoader: () async => Uint8List(0)))))));
    await t.pumpAndSettle();
    final area = key('label-studio-preview');
    expect(find.descendant(of: area, matching: find.text('双列订单标签')),
        findsOneWidget);
    expect(find.descendant(of: area, matching: find.text('箱数 2000    组数 1000')),
        findsOneWidget);
    final panel = t.getRect(key('order-label-panel')),
        settings = t.getRect(key('label-studio-settings'));
    expect(panel.height, lessThanOrEqualTo(700));
    expect(t.getRect(key('label-send')).top - settings.bottom, lessThan(90));
    expect(find.text('预览 PDF'), findsNothing);
    expect(find.text('导出 PDF'), findsNothing);
    print(
        'LABEL_IDENTITY_INSIDE=true; COMPACT_HEIGHT=true; NO_LARGE_BOTTOM_VOID=true');
    await captureDesktopUi(t, 'polish-label-compact');
    await fixture.close(t);
  });
  testWidgets('transaction: scanner management edits inline without any dialog',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = OrderDao(db);
    await dao.addScannerGunOption('1号');
    var selected = '';
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (c, set) => DesktopScannerDropdown(
                    database: db,
                    selected: selected,
                    onChanged: (v) => set(() => selected = v))))));
    await t.pumpAndSettle();
    await t.tap(key('desktop-scanner-menu'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('管理扫码枪'));
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await t.tap(find.byTooltip('新增扫码枪'));
    await t.pumpAndSettle();
    await t.enterText(key('desktop-scanner-label'), '仓库A');
    await t.tap(find.text('保存名称'));
    await t.pumpAndSettle();
    expect(await dao.scannerGunOptions(), contains('仓库A'));
    expect(find.byType(AlertDialog), findsNothing);
    await t.tap(find.byTooltip('编辑扫码枪 仓库A'));
    await t.pumpAndSettle();
    await t.enterText(key('desktop-scanner-label'), '仓库B');
    await t.tap(find.text('保存名称'));
    await t.pumpAndSettle();
    expect(await dao.scannerGunOptions(), contains('仓库B'));
    await t.tap(find.byTooltip('删除扫码枪 仓库B'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await t.tap(find.text('确认删除'));
    await t.pumpAndSettle();
    expect(await dao.scannerGunOptions(), isNot(contains('仓库B')));
    await t.tap(find.byTooltip('完成管理'));
    await t.pumpAndSettle();
    await t.tap(find.text('1号'));
    await t.pumpAndSettle();
    expect(selected, '1号');
    print(
        'SCANNER_INLINE_ADD_RENAME_DELETE=true; NO_NESTED_DIALOG=true; DIRECT_SELECTION=true');
    await fixture.close(t);
  });
  testWidgets(
      'transaction: edit order floats right and preserves original header and draft',
      (t) async {
    fixture.viewport(t, 1440);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (o, _) = await fixture.seed(db);
    final task = DesktopTaskContext();
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: o, task: task, onFinished: (_) {})))));
    await t.pumpAndSettle();
    final header = key('desktop-merchant-title');
    final before = t.getRect(header);
    await t.tap(find.byTooltip('编辑订单'));
    await t.pumpAndSettle();
    expect(key('desktop-order-editor-layer'), findsOneWidget);
    expect(t.getRect(header), before);
    expect(t.getRect(key('desktop-order-editor-layer')).width,
        lessThanOrEqualTo(560));
    await t.enterText(key('desktop-header-merchant'), '编辑草稿');
    t.view.physicalSize = const Size(1024, 768);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(key('desktop-header-merchant')).controller!.text,
        '编辑草稿');
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(o)).order.merchantName, '编辑草稿');
    expect(key('desktop-order-editor-layer'), findsNothing);
    print(
        'EDITOR_RIGHT_FLOAT=true; ORIGINAL_HEADER_PRESERVED=true; RESIZE_DRAFT_PRESERVED=true; SAVE=true');
    await fixture.close(t);
  });
  testWidgets(
      'transaction: stock detail uses free space without hiding item controls',
      (t) async {
    fixture.viewport(t, 1920);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (o, _) = await fixture.seed(db);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: o, onFinished: (_) {})))));
    await t.pumpAndSettle();
    await t.tap(key('order-line-cell-0-1'));
    await t.pumpAndSettle();
    final stock = t.getRect(key('desktop-stock-panel')),
        last = t.getRect(key('order-line-cell-8-1'));
    expect(last.right, lessThan(stock.left));
    expect(
        find
            .ancestor(
                of: find.byWidgetPredicate(
                    (w) => w is Icon && w.semanticLabel == '编辑商品数量'),
                matching: find.byType(IconButton))
            .first
            .hitTestable(),
        findsOneWidget);
    expect(key('desktop-order-flow-compact'), findsOneWidget);
    expect(
        t.getRect(key('desktop-revert-outbound')).left -
            t.getRect(key('desktop-picking-progress')).right,
        lessThan(40));
    expect(find.text('待拣货'), findsNothing);
    expect(find.text('已拣货'), findsNothing);
    expect(t.takeException(), isNull);
    print(
        'STOCK_FREE_SPACE=true; ITEM_ACTIONS_VISIBLE=true; FLOW_COMPACT=true; REDUNDANT_STEPS_REMOVED=true');
    await captureDesktopUi(t, 'polish-order-free-space');
    await fixture.close(t);
  });
  testWidgets('transaction: calendar group summary is at top right', (t) async {
    fixture.viewport(t, 1920);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await fixture.seed(db);
    final task = DesktopTaskContext()
      ..calendarDateRange =
          DateTimeRange(start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOutboundCalendar(
                database: db,
                task: task,
                onOpenOrder: (_) {},
                onOpenBatch: (_) {})))));
    await t.pumpAndSettle();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
        location: t.getCenter(key('calendar-cell-waybill-1')));
    await t.pumpAndSettle();
    final summary = t.getRect(key('calendar-order-summary')),
        table = t.getRect(key('calendar-header-waybill'));
    expect(summary.bottom, lessThan(table.top));
    expect(summary.right, greaterThan(1200));
    expect(find.text('运单 1691111 · 4 行 · 合计 400 箱'), findsOneWidget);
    print('CALENDAR_GROUP_SUMMARY_TOP_RIGHT=true; NO_BOTTOM_SUMMARY=true');
    await captureDesktopUi(t, 'polish-calendar-top-summary');
    await mouse.removePointer();
    await fixture.close(t);
  });
}
