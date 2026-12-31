import 'dart:convert';
import 'package:qrscan_windows/features/desktop/outbound_filters.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/features/desktop/outbound_ranking_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_outbound_ranking.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

const merchants = ['华联商贸', '鑫民日化', '嘉诚百货', '永盛贸易', '恒丰日化', '安和超市', '星河百货'];
const products = ['柔顺洗衣液', '青柠洗洁精', '茉莉香皂', '薄荷牙膏', '清爽沐浴露', '洁净洗衣粉', '海盐洗发露'];
final range =
    DateTimeRange(start: DateTime(2026, 12), end: DateTime(2026, 12, 31));
Future<void> seed(AppDatabase db) async {
  await db.transaction(() async {
    for (var i = 0; i < products.length; i++) {
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: '0${80021 + i}',
          name: products[i],
          piecesPerBox: 24,
          boxesPerBoard: 40));
      final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: 'JM-12${10 + i}',
          dateBatch: '2028.12.01',
          initialBoxes: 10000,
          boxesPerBoard: 40));
      for (var j = 0; j < merchants.length; j++) {
        final n = [1440, 980, 780, 540, 310, 230, 160][j] *
                [100, 72, 46, 35, 21, 15, 9][i] ~/
                100 +
            (i == j ? 190 : 0);
        final id = await db.into(db.orders).insert(OrdersCompanion.insert(
            waybillNo: '98210$i$j',
            merchantName: merchants[j],
            orderDate: DateTime(2026, 11),
            status: const Value(OrderStatus.done)));
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: id,
            productId: p,
            batchId: batch,
            boxes: n,
            boxesPerBoard: 40,
            piecesPerBox: i == 1 ? 36 : 12));
        await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            batchId: batch,
            orderId: Value(id),
            type: StockMovementType.orderOut,
            movementDate: DateTime(2026, 12, 31 - j, 23, 59, 59),
            boxes: n));
      }
    }
  });
}

const types = ['merchant-ranking', 'product-ranking'];
Future<DesktopWorkspace> workspace() async {
  final store = MemoryDesktopStore();
  store.documents['workspace'] = jsonEncode({
    'schemaVersion': 2,
    'preset': 'c',
    'canvasWidths': {'c': 1120},
    'layouts': {
      'c': [
        for (var i = 0; i < 2; i++)
          {
            'id': types[i],
            'type': types[i],
            'rect': {'x': 24 + i * 548, 'y': 8, 'w': 524, 'h': 560}
          }
      ]
    }
  });
  return DesktopWorkspace.load(store: store);
}

Finder card(int i) => find.byKey(ValueKey('canvas-card-${types[i]}'));
Finder inside(int i, Finder f) => find.descendant(of: card(i), matching: f);
void main() {
  setUpAll(loadCaptureFonts);
  test('both rankings are optional and keep their own saved positions',
      () async {
    final store = MemoryDesktopStore();
    final w = await DesktopWorkspace.load(store: store);
    addTearDown(w.dispose);
    expect(w.widgets.where((c) => types.contains(c.type)), isEmpty);
    w.beginEdit();
    for (final type in types) {
      final first = w.addAt(type);
      expect(first, isNotNull);
      final second = w.addAt(type);
      expect(second, isNotNull);
      expect(second, isNot(first));
    }
    await w.save();
    final restored = await DesktopWorkspace.load(store: store);
    addTearDown(restored.dispose);
    final cards = restored.widgets
        .where((c) => types.contains(c.type))
        .map(restored.geometry)
        .toList();
    expect(cards, hasLength(4));
    expect(cards.first.size, const Size(480, 560));
    expect(cards.first.overlaps(cards.last), isFalse);
  });
  test(
      'movement date, duplicate order lines, multiple batches, missing merchant and unit snapshot',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: '0001', name: '样品', piecesPerBox: 24, boxesPerBoard: 40));
    final o = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: '0000001',
        merchantName: ' 嘉诚 ',
        orderDate: DateTime(2026, 1)));
    for (final batch in ['A', 'B']) {
      final b = await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: batch,
          dateBatch: '2028.01.01',
          initialBoxes: 90,
          boxesPerBoard: 40));
      for (var i = 0; i < 2; i++) {
        await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
            orderId: o,
            productId: p,
            batchId: b,
            boxes: 4,
            boxesPerBoard: 40,
            piecesPerBox: 8));
      }
      for (final e in [
        (range.start, StockMovementType.orderOut, o),
        (DateTime(2026, 12, 31, 23, 59, 59), StockMovementType.orderOut, o),
        (
          range.start.subtract(const Duration(seconds: 1)),
          StockMovementType.orderOut,
          o
        ),
        (DateTime(2027), StockMovementType.orderOut, o),
        (range.start, StockMovementType.transferOut, o),
        (range.start, StockMovementType.orderOut, null)
      ]) {
        await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            batchId: b,
            orderId: Value(e.$3),
            type: e.$2,
            movementDate: e.$1,
            boxes: 4));
      }
    }
    Future<List<OutboundRank>> ranked(bool merchants, RankMetric metric,
            {String? parent}) =>
        loadOutboundRanks(db, range,
            merchants: merchants,
            filter: RankFilter(metric: metric),
            parent: parent);
    final data = await ranked(true, RankMetric.boxes);
    expect(data, hasLength(2));
    expect(data.first, (id: '嘉诚', name: '', quantity: 16));
    expect((await ranked(true, RankMetric.pieces)).first,
        (id: '', name: '', quantity: 192));
    expect(
        (await ranked(false, RankMetric.pieces, parent: '嘉诚')).single.quantity,
        128);
    expect((await ranked(false, RankMetric.boxes)).single.quantity, 24);
    expect((await ranked(true, RankMetric.orders)).first.quantity, 1);
    expect((await ranked(true, RankMetric.days)).first.quantity, 2);
    expect((await ranked(false, RankMetric.average)).single.quantity, 16);
    expect((await loadOutboundRanks(db, null, merchants: true)).first.quantity,
        32);
    expect(await rankYears(db), [2027, 2026]);
    final sources = await loadOutboundSources(db, range, '嘉诚', '0001');
    expect(sources, hasLength(4));
    expect(sources.map((r) => r.batch).toSet(), {'A', 'B'});
    expect(sources.fold<int>(0, (n, r) => n + r.boxes), 16);
  });
  testWidgets('empty, error retry and widths either side of compact mode',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    var retries = 0;
    Widget app(double width, int revision) => MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: width,
                height: 480,
                child: DesktopOutboundRanking(
                    database: db,
                    range: range,
                    merchantsFirst: true,
                    revision: revision,
                    retry: () => retries++))));
    await t.pumpWidget(app(320, 0));
    await t.pumpAndSettle();
    expect(find.text('所选日期暂无出库记录'), findsOneWidget);
    await db
        .customStatement('ALTER TABLE stock_movements RENAME TO unavailable');
    await t.pumpWidget(app(320, 1));
    await t.pumpAndSettle();
    await t.tap(find.text('读取失败，点击重试'));
    expect(retries, 1);
    await db
        .customStatement('ALTER TABLE unavailable RENAME TO stock_movements');
    await seed(db);
    await db.customStatement(
        "UPDATE orders SET merchant_name='很长的商家全称测试日用百货有限公司' WHERE id=1");
    for (final width in [
      339.0,
      340.0,
      341.0,
      432.0,
      433.0,
      434.0,
      600.0,
      740.0
    ]) {
      await t.pumpWidget(app(width, 2));
      await t.pumpAndSettle();
      final field = t.getRect(find.byType(TextField));
      final unit = t.getCenter(find.text('箱数'));
      expect(unit.dy > field.bottom, width < 340);
      expect(find.text('全部记录'), width < 433 ? findsNothing : findsOneWidget);
      expect(t.getSize(find.byType(ListView)).width, width.clamp(0.0, 600.0));
      expect(t.takeException(), isNull);
    }
  });
  testWidgets('two independent outbound rankings, search, reverse and return',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1152, 678);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final w = await workspace();
    await seed(db);
    final task = DesktopTaskContext()..overviewDateRange = range;
    final original = jsonEncode(w.savedDocument);
    Widget app({bool dark = false, double scale = 1}) => captureUi(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? DesktopPreferences().darkTheme : desktopCaptureTheme,
        builder: (c, child) => MediaQuery(
            data:
                MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: Scaffold(
            body: DesktopDashboard(
                database: db,
                workspace: w,
                taskContext: task,
                onOpenModule: (_) {},
                onNewOrder: () {}))));
    try {
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(find.text('商家出库榜'), findsOneWidget);
      expect(find.text('产品码出库榜'), findsOneWidget);
      expect(inside(0, find.text('华联商贸')), findsOneWidget);
      expect(inside(1, find.text('080021')), findsOneWidget);
      await captureDesktopUi(t, 'ranking-overview');
      expect(inside(0, find.text('30.8%')), findsOneWidget);
      expect(find.textContaining('查看全部'), findsNothing);
      expect(find.text('收起'), findsNothing);
      final list = inside(0, find.byType(ListView));
      await t.drag(list, const Offset(0, -300));
      await t.pumpAndSettle();
      expect(inside(0, find.text('星河百货')).hitTestable(), findsOneWidget);
      await t.drag(list, const Offset(0, 350));
      await t.pumpAndSettle();
      await t.tap(inside(0, find.text('华联商贸')));
      await t.pumpAndSettle();
      await t.tap(inside(1, find.text('080021')));
      await t.pumpAndSettle();
      expect(inside(1, find.text('鑫民日化')), findsOneWidget);
      expect(inside(0, find.text('080022')), findsOneWidget);
      await captureDesktopUi(t, 'ranking-detail');
      await t.tap(inside(1, find.text('鑫民日化')));
      await t.pumpAndSettle();
      final panel = find.byKey(const ValueKey('outbound-sources'));
      expect(t.getRect(panel).right, closeTo(t.getRect(card(1)).left - 8, 0.1));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(panel, findsNothing);
      await t.tap(inside(0, find.text('080021')));
      await t.pumpAndSettle();
      expect(find.textContaining('9821000'), findsOneWidget);
      expect(t.getRect(panel).left, closeTo(t.getRect(card(0)).right + 8, 0.1));
      expect(t.getSize(panel).width, 392);
      await captureDesktopUi(t, 'ranking-sources');
      await t.tap(find.text('查看该产品的商家榜'));
      await t.pumpAndSettle();
      expect(inside(0, find.text('鑫民日化')), findsOneWidget);
      await t.tap(inside(0, find.text('总榜')));
      await t.pumpAndSettle();
      await t.enterText(inside(0, find.byType(TextField)), '星河');
      await t.pumpAndSettle();
      expect(inside(0, find.text('星河百货')), findsOneWidget);
      expect(inside(0, find.text('华联商贸')), findsNothing);
      await t.tap(inside(0, find.text('星河百货')));
      await t.pumpAndSettle();
      expect(inside(0, find.text('080021')), findsOneWidget);
      await t.tap(inside(0, find.text('件数')));
      await t.pumpAndSettle();
      expect(t.getTopLeft(inside(0, find.text('080022'))).dy,
          lessThan(t.getTopLeft(inside(0, find.text('080021'))).dy));
      await t.pumpWidget(app(dark: true));
      await t.pumpAndSettle();
      await captureDesktopUi(t, 'ranking-dark');
      for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
        for (final height in [600.0, 768.0]) {
          for (final scale in [1.0, 1.25, 1.5]) {
            t.view.physicalSize = Size(width, height);
            await t.pumpWidget(app(scale: scale));
            await t.pumpAndSettle();
            expect(t.getSize(card(0)).width,
                closeTo(524 * (width - 32) / 1120, .1));
            expect(t.getSize(card(0)).height, 560);
            expect(inside(0, find.textContaining('星河百货')), findsOneWidget);
            expect(t.takeException(), isNull, reason: '$width/$height/$scale');
            if (width == 800 && height == 768 && scale == 1.25) {
              await captureDesktopUi(t, 'ranking-narrow');
            }
          }
        }
      }
      task.overviewDateRange =
          DateTimeRange(start: DateTime(2027), end: DateTime(2027));
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(find.text('所选日期暂无出库记录'), findsNWidgets(2));
      expect(jsonEncode(w.savedDocument), original);
      expect(t.takeException(), isNull);
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      w.dispose();
      await db.close();
    }
  });

  test('relative dates, fixed calendar periods, leap year and rollover', () {
    final now = DateTime(2024, 3, 1, 14);
    DateTimeRange at(RankPeriod p) => RankTime(p).resolve(range, now)!;
    expect(const RankTime().resolve(range, now), range);
    expect(const RankTime(RankPeriod.all).resolve(range, now), isNull);
    expect(at(RankPeriod.lastMonth).end, DateTime(2024, 2, 29));
    expect(at(RankPeriod.lastQuarter).start, DateTime(2023, 10));
    expect(at(RankPeriod.lastYear).start, DateTime(2023));
    expect(at(RankPeriod.lastWeek).end, DateTime(2024, 2, 25));
    expect(at(RankPeriod.week).start, DateTime(2024, 2, 26));
    expect(at(RankPeriod.year).end, DateTime(2024, 3));
    for (final p in RankPeriod.values.where((p) => p.days != null)) {
      expect(at(p).duration.inDays + 1, p.days);
    }
    final fixed = RankTime(RankPeriod.fixedYear, DateTime(2023));
    expect(fixed.resolve(range, now)!.end, DateTime(2023, 12, 31));
    expect(fixed.shift(DateTime(2023), 1).label, '2024年');
    final q = RankTime(RankPeriod.fixedQuarter, DateTime(2024, 10));
    expect(q.shift(DateTime(2024, 10), 1).resolve(range, now)!.end,
        DateTime(2025, 3, 31));
    final custom = RankTime(
        RankPeriod.custom, DateTime(2023, 12, 22), DateTime(2024, 1, 5));
    final f = RankFilter(
        time: custom,
        merchants: const {'甲', '乙'},
        codes: const {'0001'},
        limit: 20,
        minimum: 80);
    expect(RankFilter.decode(f.encode()).encode(), f.encode());
  });

  test('distinct counts, combined selections, minimum and paged details',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await seed(db);
    const f = RankFilter(
        merchants: {'华联商贸', '鑫民日化'},
        codes: {'080021', '080022'},
        batches: {'JM-1210', 'JM-1211'});
    Future<List<OutboundRank>> read(RankFilter filter,
            {bool merchants = true, String? parent}) =>
        loadOutboundRanks(db, null,
            merchants: merchants, filter: filter, parent: parent);
    expect((await read(f)).length, 2);
    expect((await read(f.copy(metric: RankMetric.coverage))).first.quantity, 2);
    expect(
        (await read(f.copy(metric: RankMetric.coverage), merchants: false))
            .first
            .quantity,
        2);
    expect((await read(f.copy(metric: RankMetric.days))).first.quantity, 1);
    expect((await read(f.copy(metric: RankMetric.orders))).first.quantity, 2);
    expect(
        (await read(f.copy(metric: RankMetric.average))).first.quantity, 1333);
    final one = f.copy(batches: {'JM-1210'}, minimum: 1200);
    expect((await read(one)).single.quantity, 1630);
    expect((await read(one, merchants: false, parent: '华联商贸')).single.quantity,
        1630);
    expect(
        (await loadOutboundSources(db, null, '华联商贸', '080021', filter: one))
            .single
            .boxes,
        1630);
    expect(await loadOutboundSources(db, null, '华联商贸', '080022', filter: one),
        isEmpty);
    for (var i = 1; i <= 32; i++) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: 1,
          orderId: const Value(1),
          type: StockMovementType.orderOut,
          movementDate: DateTime(2025, 1, i),
          boxes: i));
    }
    final first = await loadOutboundSources(db, null, '华联商贸', '080021');
    final next = await loadOutboundSources(db, null, '华联商贸', '080021',
        offset: sourcePageSize);
    expect(first.length, sourcePageSize + 1);
    expect(first.last, next.first);
    expect(next.length, 3);
    expect((await read(f.copy(metric: RankMetric.orders))).first.quantity, 2);
    expect((await read(f.copy(metric: RankMetric.days))).first.quantity, 33);
  });

  testWidgets(
      'history, calendar selection, multi-select, restore and scrolling past rank 50',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1152, 678);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final w = await workspace();
    await seed(db);
    for (var i = 0; i < 48; i++) {
      final id = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'L$i',
          merchantName: '门店 ${100 + i}',
          orderDate: DateTime(2025)));
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: 1,
          orderId: Value(id),
          type: StockMovementType.orderOut,
          movementDate: DateTime(2025, 8),
          boxes: 48 - i));
    }
    final task = DesktopTaskContext()..overviewDateRange = range;
    Widget app([double scale = 1]) => captureUi(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: desktopCaptureTheme,
        builder: (c, child) => MediaQuery(
            data:
                MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: Scaffold(
            body: DesktopDashboard(
                database: db,
                workspace: w,
                taskContext: task,
                onOpenModule: (_) {},
                onNewOrder: () {}))));
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    final panel = find.byKey(const ValueKey('rank-popover'));
    Finder option(String text) =>
        find.descendant(of: panel.last, matching: find.text(text));
    try {
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await tap(inside(0, find.text('全部记录')));
      expect(inside(0, find.text('55 家商家')), findsOneWidget);
      expect(inside(1, find.text('14,544 箱')), findsOneWidget);
      final timeButton = inside(
          1,
          find.ancestor(
              of: find.text('跟随工作台'),
              matching: find.byWidgetPredicate((w) => w is TextButton)));
      final buttonBounds = t.getRect(timeButton);
      await tap(timeButton);
      expect(t.getSize(panel).width, 392);
      expect(t.getRect(panel).left, closeTo(buttonBounds.left, .1));
      expect(t.getRect(panel).top, closeTo(buttonBounds.bottom + 6, .1));
      await captureDesktopUi(t, 'ranking-period');
      await tap(option('2026年'));
      await tap(inside(1, find.byTooltip('上一期')));
      expect(inside(1, find.text('2025年')), findsOneWidget);
      expect(inside(1, find.text('1 个产品码')), findsOneWidget);
      await tap(inside(1, find.byTooltip('下一期')));
      await captureDesktopUi(t, 'ranking-history');
      final list = inside(0, find.byType(ListView));
      final before = t.getTopLeft(card(0));
      for (var i = 0; i < 13; i++) {
        await t.drag(list, const Offset(0, -280));
        await t.pumpAndSettle();
      }
      expect(t.getTopLeft(card(0)), before);
      expect(inside(0, find.text('55')).hitTestable(), findsOneWidget);
      expect(inside(0, find.text('全部记录')).hitTestable(), findsOneWidget);
      await captureDesktopUi(t, 'ranking-scroll');
      await tap(inside(0, find.byTooltip('高级筛选')));
      expect(t.getSize(panel).width, 420);
      await tap(option('订单数'));
      await tap(option('商家'));
      await tap(find.text('华联商贸').last);
      await tap(find.text('嘉诚百货').last);
      await tap(option('确定（2）'));
      await captureDesktopUi(t, 'ranking-advanced');
      await tap(option('应用筛选'));
      expect(inside(0, find.text('7 单')), findsWidgets);
      expect(inside(0, find.text('鑫民日化')), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      task.overviewDateRange =
          DateTimeRange(start: DateTime(2020), end: DateTime(2020));
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(inside(0, find.text('7 单')), findsWidgets);
      expect(inside(1, find.text('2026年')), findsOneWidget);
      await tap(inside(0, find.byTooltip('高级筛选')));
      await tap(option('重置筛选'));
      await tap(option('应用筛选'));
      expect(inside(0, find.text('55 家商家')), findsOneWidget);
      await tap(inside(1, find.text('2026年')));
      await tap(option('季度'));
      await tap(option('第4季度'));
      expect(inside(1, find.text('2026年第4季度')), findsOneWidget);
      await tap(inside(1, find.text('2026年第4季度')));
      await tap(option('自定义'));
      await t.enterText(
          find.byKey(const ValueKey('desktop-date-start')), '2025-01-01');
      await t.enterText(
          find.byKey(const ValueKey('desktop-date-end')), '2025-12-31');
      await tap(find.byKey(const ValueKey('desktop-date-apply')));
      expect(inside(1, find.text('1 个产品码')), findsOneWidget);
      await tap(inside(0, find.byTooltip('高级筛选')));
      await tap(option('前10'));
      for (final size in [
        const Size(800, 600),
        const Size(1024, 768),
        const Size(1920, 768)
      ]) {
        t.view.physicalSize = size;
        await t.pumpWidget(app(1.5));
        await t.pumpAndSettle();
        expect(t.getRect(panel).right, lessThanOrEqualTo(size.width));
        expect(t.getRect(panel).bottom, lessThanOrEqualTo(size.height));
        expect(t.takeException(), isNull);
      }
      await tap(option('应用筛选'));
      expect(inside(0, find.text('前 10 名')), findsOneWidget);
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      w.dispose();
      await db.close();
    }
  });
}
