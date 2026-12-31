import 'dart:convert';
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
      expect(w.addAt(type), isNotNull);
      expect(w.addAt(type), isNull);
    }
    await w.save();
    final restored = await DesktopWorkspace.load(store: store);
    addTearDown(restored.dispose);
    final cards = restored.widgets
        .where((c) => types.contains(c.type))
        .map(restored.geometry)
        .toList();
    expect(cards, hasLength(2));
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
    final data = await loadOutboundPairs(db, range);
    expect(data, hasLength(2));
    expect(rankOutbound(data, merchants: true, pieces: false).first,
        (id: '嘉诚', name: '', quantity: 16));
    expect(rankOutbound(data, merchants: true, pieces: true).first,
        (id: '', name: '', quantity: 192));
    expect(
        rankOutbound(data, merchants: false, pieces: true, parent: '嘉诚')
            .single
            .quantity,
        128);
    expect(rankOutbound(data, merchants: false, pieces: false).single.quantity,
        24);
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
    Widget app(double width, Future<List<OutboundPair>> pairs) => MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: width,
                height: 480,
                child: DesktopOutboundRanking(
                    database: db,
                    range: range,
                    merchantsFirst: true,
                    pairs: pairs,
                    retry: () => retries++))));
    await t.pumpWidget(app(320, Future.value([])));
    await t.pumpAndSettle();
    expect(find.text('所选日期暂无出库记录'), findsOneWidget);
    final error = Future<List<OutboundPair>>.delayed(
        const Duration(milliseconds: 10), () => throw StateError('error'));
    await t.pumpWidget(app(320, error));
    await t.pump(const Duration(milliseconds: 15));
    await t.pumpAndSettle();
    await t.tap(find.text('读取失败，点击重试'));
    expect(retries, 1);
    final data = Future.value([
      (
        merchant: '很长的商家全称测试日用百货有限公司',
        code: '001',
        name: '样品',
        boxes: 120,
        pieces: 1200
      )
    ]);
    for (final width in [339.0, 340.0, 341.0, 600.0, 740.0]) {
      await t.pumpWidget(app(width, data));
      await t.pumpAndSettle();
      final field = t.getRect(find.byType(TextField));
      final unit = t.getCenter(find.text('箱数'));
      expect(unit.dy > field.bottom, width < 340);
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
      await t.tap(inside(0, find.text('查看全部 7 家商家')));
      await t.pumpAndSettle();
      await t.drag(inside(0, find.byType(ListView)), const Offset(0, -240));
      await t.pumpAndSettle();
      expect(inside(0, find.text('星河百货')), findsOneWidget);
      await t.tap(inside(0, find.text('收起')));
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
}
