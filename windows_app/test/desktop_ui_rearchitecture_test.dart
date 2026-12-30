import 'package:drift/drift.dart' as d;
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  test(
      'legacy ABC defaults are named without deleting saved layouts or custom titles',
      () async {
    final store = MemoryDesktopStore();
    final initial = await DesktopWorkspaceCollection.load(store: store);
    store.documents['workspaces'] = jsonEncode({
      'schemaVersion': 3,
      'activeId': 'c',
      'workspaces': [
        for (final id in ['a', 'b', 'c'])
          {
            'id': id,
            'title': id == 'b' ? '发货复核' : id.toUpperCase(),
            'layout': initial.active.layout.savedDocument,
          }
      ]
    });
    final original = store.documents['workspaces'];
    final loaded = await DesktopWorkspaceCollection.load(store: store);
    expect(loaded.entries.map((e) => e.title), ['工作台 1', '发货复核', '工作台 3']);
    expect(loaded.entries.every((e) => e.layout.widgets.isNotEmpty), true);
    expect(store.documents['workspaces'], original);
    loaded.dispose();
    initial.dispose();
  });
  setUpAll(() async {
    for (final entry in [
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      ('Consolas', 'C:/Windows/Fonts/consola.ttf'),
      (
        'MaterialIcons',
        'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
      )
    ]) {
      await (FontLoader(entry.$1)
            ..addFont(File(entry.$2).readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });
  for (final width in [1024.0, 1440.0]) {
    testWidgets('desktop hierarchy and independent module controls $width',
        (t) async {
      t.view.physicalSize = Size(width, width == 1366 ? 768 : 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final store = MemoryDesktopStore();
      final prefs = await DesktopPreferences.load(store: store);
      final c = await DesktopWorkspaceCollection.load(store: store);
      addTearDown(() async {
        c.dispose();
        prefs.dispose();
        await db.close();
      });
      final order = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'JM-20261219-001',
          merchantName: '华东日化门店',
          orderDate: DateTime.now()));
      for (var i = 0; i < 3; i++) {
        final product = await db.into(db.products).insert(
            ProductsCompanion.insert(
                code: 'LS-${195 + i}',
                name: ['六神花露水 195ml', '清凉喷雾 180ml', '驱蚊花露水 200ml'][i],
                piecesPerBox: 12,
                boxesPerBoard: 40));
        final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
            productId: product,
            actualBatch: 'JM261219-$i',
            dateBatch: '261219',
            initialBoxes: 100,
            boxesPerBoard: 40));
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: order,
            productId: product,
            batchId: batch,
            boxes: 3 + i,
            boxesPerBoard: 40,
            piecesPerBox: 12));
      }
      final capture = GlobalKey();
      await t.pumpWidget(RepaintBoundary(
          key: capture,
          child: MaterialApp(
              locale: const Locale('zh', 'CN'),
              supportedLocales: const [Locale('zh', 'CN')],
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate
              ],
              debugShowCheckedModeBanner: false,
              home: DesktopShell(
                  database: db,
                  preferences: prefs,
                  workspaces: c,
                  onPrepareImport: () async {},
                  onImportCompleted: ({bool seedIfEmpty = false}) async {}))));
      await t.pumpAndSettle();
      final search = find.byKey(const ValueKey('desktop-global-search'));
      final bottomTools =
          t.getTopLeft(search).dy > t.view.physicalSize.height - 120;
      final nav = find.byKey(const ValueKey('desktop-module-navigation'));
      final noTabsInNav = find
          .descendant(
              of: nav,
              matching: find.byKey(const ValueKey('desktop-workspace-c')))
          .evaluate()
          .isEmpty;
      final homeTabs = find
          .byKey(const ValueKey('desktop-workspace-c'))
          .evaluate()
          .isNotEmpty;
      Future<void> screenshot(String name) async {
        if (Platform.environment['UI_HIERARCHY_CAPTURE'] != '1') return;
        await t.runAsync(() async {
          final boundary = capture.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
              'D:/img/QRSCAN/artifacts/windows-separation-20261219/screenshots/$name.png');
          file.parent.createSync(recursive: true);
          file.writeAsBytesSync(data!.buffer.asUint8List());
          image.dispose();
        });
      }

      final overviewDates = find
          .byKey(const ValueKey('desktop-overview-dates'))
          .evaluate()
          .isNotEmpty;
      await screenshot('overview-new-${width.toInt()}');
      if (overviewDates) {
        await t.tap(find.byKey(const ValueKey('desktop-date-calendar')).first);
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('desktop-date-preset-今天')));
        await t.pumpAndSettle();
        final day = DateTime.now();
        expect(c.active.task.dateRange!.start,
            DateTime(day.year, day.month, day.day));
        final metric =
            find.byKey(const ValueKey('desktop-overview-value-新增订单'));
        if (metric.evaluate().isNotEmpty) {
          expect(t.widget<Text>(metric).data, '1');
          await t.runAsync(() => db.into(db.orders).insert(
              OrdersCompanion.insert(
                  waybillNo: 'LIVE-002',
                  merchantName: '新增门店',
                  orderDate: DateTime.now())));
          for (var i = 0; i < 15; i++) {
            await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)));
            await t.pump();
          }
          expect(t.widget<Text>(metric).data, '2');
          print('LIVE_OVERVIEW updatedWithoutRefresh=2');
        }
      }
      await t.ensureVisible(find.byKey(const ValueKey('desktop-nav-orders')));
      await t.tap(find.byKey(const ValueKey('desktop-nav-orders')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(ValueKey('desktop-order-$order')));
      await t.tap(find.byKey(ValueKey('desktop-order-$order')));
      await t.pumpAndSettle();
      final moduleTabs = find
          .byKey(const ValueKey('desktop-workspace-c'))
          .evaluate()
          .isNotEmpty;
      final advancedHidden = find.text('今日出货').evaluate().isNotEmpty &&
          find.text('含已拣商品').evaluate().isNotEmpty;
      final summaryVisible = find
          .byKey(const ValueKey('desktop-order-view-tabs'))
          .evaluate()
          .isNotEmpty;
      final inlineActions = find
          .byKey(const ValueKey('desktop-order-header-inline'))
          .evaluate()
          .isNotEmpty;
      final boxesTotal = find
          .byKey(const ValueKey('desktop-order-total-boxes'))
          .evaluate()
          .isNotEmpty;
      print(
          'REARCHITECTURE overviewDates=$overviewDates summaryVisible=$summaryVisible filtersVisible=$advancedHidden inlineActions=$inlineActions boxesTotal=$boxesTotal');
      final heading = find.byKey(const ValueKey('desktop-order-heading'));
      final orderSearch = find.descendant(
          of: find.byKey(const ValueKey('desktop-order-query-strip')),
          matching: find.byType(TextField));
      expect(orderSearch, findsOneWidget);
      final alignedHeader = heading.evaluate().isNotEmpty &&
          (t.getTopLeft(heading).dx -
                      t.getTopLeft(orderSearch).dx)
                  .abs() <
              1;
      print(
          'UI_HIERARCHY width=$width bottomTools=$bottomTools homeTabs=$homeTabs moduleTabs=$moduleTabs noTabsInNav=$noTabsInNav advancedHidden=$advancedHidden alignedHeader=$alignedHeader');
      await screenshot('orders-new-${width.toInt()}');
      if (boxesTotal) {
        expect(
            t
                .widget<Text>(
                    find.byKey(const ValueKey('desktop-order-total-boxes')))
                .data,
            '12 箱');
        expect(
            t
                .widget<Text>(
                    find.byKey(const ValueKey('desktop-order-total-pieces')))
                .data,
            '144 件');
        final edit = t.getRect(find.byTooltip('编辑订单'));
        final delete = t.getRect(find.byTooltip('删除订单'));
        // The source uses Wrap for actions in a content-bounded card.
        // Each action must fit and remain reachable; equal row Y is obsolete.
        final primary = t.getRect(
            find.byKey(const ValueKey('desktop-order-primary-panel')));
        for (final action in [edit, delete]) {
          expect(action.left, greaterThanOrEqualTo(primary.left));
          expect(action.right, lessThanOrEqualTo(primary.right));
          expect(action.top, greaterThanOrEqualTo(primary.top));
          expect(action.bottom, lessThanOrEqualTo(primary.bottom));
        }
        await t.ensureVisible(find.byTooltip('编辑订单'));
        expect(find.byTooltip('编辑订单').hitTestable(), findsOneWidget);
        expect(find.byTooltip('删除订单'), findsOneWidget);
      }
      // Exercise actual search and view controls, not merely presence checks.
      await t.enterText(orderSearch, '无匹配');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(find.byKey(ValueKey('desktop-order-$order')), findsNothing);
      await t.enterText(orderSearch, '华东');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(find.byKey(ValueKey('desktop-order-$order')), findsOneWidget);
      if (summaryVisible && boxesTotal) {
        await t
            .tap(find.byKey(const ValueKey('desktop-right-tab-unpicked-view')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('desktop-unpicked-board')),
            findsOneWidget);
        expect(
            t
                .widget<Text>(
                    find.byKey(const ValueKey('desktop-picking-total-boxes')))
                .data,
            '12 箱');
        expect(
            t
                .widget<Text>(
                    find.byKey(const ValueKey('desktop-picking-total-pieces')))
                .data,
            '144 件');
        await screenshot('unpicked-new-${width.toInt()}');
        await t
            .tap(find.byKey(const ValueKey('desktop-right-tab-picked-view')));
        await t.pumpAndSettle();
        expect(
            find.byKey(const ValueKey('desktop-picked-board')), findsOneWidget);
        final items = await t.runAsync(() => db.select(db.orderItems).get());
        await t.runAsync(() => (db.update(db.orderItems)
              ..where((i) => i.id.equals(items!.first.id)))
            .write(const OrderItemsCompanion(isPicked: d.Value(true))));
        for (var i = 0; i < 12; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await t.pump();
        }
        expect(
            t
                .widget<Text>(
                    find.byKey(const ValueKey('desktop-picking-total-boxes')))
                .data,
            '3 箱');
        expect(
            t
                .widget<Text>(
                    find.byKey(const ValueKey('desktop-picking-total-pieces')))
                .data,
            '36 件');
        print(
            'PICKING_BOARDS unpicked=12boxes/144pieces picked=3boxes/36pieces; automatic refresh');
        await screenshot('picked-new-${width.toInt()}');
        await t.tap(find.byKey(
            const ValueKey('desktop-summary-row-LS-195|JM261219-0|261219')));
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(ListTile, 'JM-20261219-001'));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('desktop-order-header-inline')),
            findsOneWidget);
      }
      if (width == 1440 && boxesTotal) {
        await prefs.setAppearance(choice: DesktopThemeChoice.dark);
        await t.pumpAndSettle();
        await screenshot('orders-new-dark-1440');
      }
      if (width == 1440 && boxesTotal) {
        await prefs.setAppearance(choice: DesktopThemeChoice.blue);
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('desktop-nav-inventory')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('desktop-inventory-dates')),
            findsOneWidget);
        expect(find.byKey(const ValueKey('desktop-date-calendar')),
            findsOneWidget);
        await screenshot('inventory-new-1440');
      }
      final exception = t.takeException();
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      expect(
          bottomTools &&
              homeTabs &&
              !moduleTabs &&
              noTabsInNav &&
              advancedHidden &&
              alignedHeader &&
              overviewDates &&
              summaryVisible &&
              inlineActions &&
              boxesTotal,
          true);
      expect(exception, isNull);
    });
  }
}
