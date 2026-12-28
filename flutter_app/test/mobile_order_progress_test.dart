// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/features/orders/order_list_screen.dart';
import 'package:qrscan_flutter/features/orders/order_detail_screen.dart';
import 'package:qrscan_flutter/shared/search/search_preference_store.dart';
import 'package:qrscan_flutter/shared/theme/app_theme.dart';

class Preferences implements SearchPreferenceStore {
  @override
  Future<String?> loadOrderSearchMode() async => null;
  @override
  Future<List<SearchRecordPreference>> loadOrderSearchRecords() async => [];
  @override
  Future<String?> loadOutboundSearchType() async => null;
  @override
  Future<void> saveOrderSearchMode(String value) async {}
  @override
  Future<void> saveOrderSearchRecords(
      List<SearchRecordPreference> value) async {}
  @override
  Future<void> saveOutboundSearchType(String value) async {}
}

Future<(int, List<int>)> seedProgress(AppDatabase db,
    {int extraBatches = 0}) async {
  final o = await OrderDao(db).createOrder(
      waybillNo: 'WB1',
      merchantName: '测试商家',
      orderDate: DateTime(2026, 12, 28));
  final ids = <int>[];
  for (final (code, ts, picked) in [
    ('72067', true, true),
    ('20148', false, false),
    ('72068', true, true),
    ('72067', false, false),
  ]) {
    final old = await (db.select(db.products)
          ..where((p) => p.code.equals(code)))
        .getSingleOrNull();
    final p = old?.id ??
        await db.into(db.products).insert(ProductsCompanion.insert(
            code: code, name: '六神花露水', boxesPerBoard: 40, piecesPerBox: 30));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'B-${ids.length}',
        dateBatch: '2029.9.14',
        initialBoxes: 100,
        boxesPerBoard: 40,
        tsRequired: Value(ts)));
    ids.add(b);
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: o,
        productId: p,
        batchId: b,
        boxes: 10,
        boxesPerBoard: 40,
        piecesPerBox: 30,
        isPicked: Value(picked)));
  }
  final first = (await OrderDao(db).orderDetail(o)).lines.first;
  for (var i = 0; i < extraBatches; i++) {
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: first.product.id,
        actualBatch: 'EXTRA-$i',
        dateBatch: '2029.9.14',
        initialBoxes: 100,
        boxesPerBoard: 40,
        tsRequired: Value(i.isEven)));
    ids.add(b);
    await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
        orderId: o,
        productId: first.product.id,
        batchId: b,
        boxes: 1,
        boxesPerBoard: 40,
        piecesPerBox: 30,
        isPicked: Value(i.isEven)));
  }
  await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
      orderId: o,
      productId: first.product.id,
      batchId: ids.first,
      boxes: 5,
      boxesPerBoard: 40,
      piecesPerBox: 30));
  return (o, ids);
}

Widget mobileApp(Widget home, {double scale = 1}) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    locale: const Locale('zh', 'CN'),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
    home: home);

void main() {
  for (final width in [360.0, 600.0]) {
    testWidgets('real mobile card has per-batch product progress width=$width',
        (t) async {
      await t.binding.setSurfaceSize(Size(width, 1200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final (o, ids) = await seedProgress(db);
      await t.pumpWidget(mobileApp(
          OrderListScreen(database: db, searchPreferenceStore: Preferences())));
      await t.pumpAndSettle();
      final track = find.byKey(ValueKey('mobile-order-progress-$o'));
      expect(track, findsOneWidget);
      expect(find.textContaining('拣货进度 '), findsNothing);
      expect(find.text('TS'), findsNothing);
      for (var i = 0; i < ids.length; i++) {
        final segment = find.descendant(
            of: track,
            matching: find.byKey(ValueKey('mobile-order-batch-${ids[i]}')));
        expect(segment, findsOneWidget);
        expect(
            find.descendant(
                of: segment,
                matching: find
                    .text(['72067 · TS', '20148', '72068 · TS', '72067'][i])),
            findsOneWidget);
        final bar = find.descendant(
            of: segment, matching: find.byType(LinearProgressIndicator));
        expect(t.widget<LinearProgressIndicator>(bar).value,
            [0.5, 0.0, 1.0, 0.0][i]);
      }
      expect((await db.select(db.orderItems).get()).length, 5);
      expect((await OrderDao(db).orderSummaries()).single.totalBoxes, 45);
      expect(t.takeException(), isNull);
      print(
          'REAL_MOBILE_CARD width=$width batches=4 lines=5 boxes=45 partial=0.5 plain=0 complete=1');
      await t.tap(find.text('WB1'));
      await t.pumpAndSettle();
      expect(find.byType(OrderDetailScreen), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(ValueKey('mobile-order-progress-$o')), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
