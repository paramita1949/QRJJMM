import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/features/base_info/base_info_edit_screen.dart';
import 'package:qrscan_flutter/features/calendar/outbound_calendar_screen.dart';
import 'package:qrscan_flutter/features/orders/order_completion_service.dart';
import 'package:qrscan_flutter/features/orders/order_detail_screen.dart';
import 'package:qrscan_flutter/features/orders/order_list_screen.dart';
import 'package:qrscan_flutter/shared/search/search_preference_store.dart';

class _Preferences implements SearchPreferenceStore {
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
      List<SearchRecordPreference> records) async {}
  @override
  Future<void> saveOutboundSearchType(String value) async {}
}

void main() {
  for (final width in [360.0, 600.0]) {
    for (final scale in [1.0, 1.5]) {
      for (final path in [
        'live-detail',
        'history-search',
        'history-calendar',
        'order-info-card'
      ]) {
        testWidgets(
            'backfill old batch layer path=$path width=$width scale=$scale',
            (t) async {
          t.view.physicalSize = Size(width, 1600);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final products = ProductDao(db);
          final orders = OrderDao(db);
          final oldDate = DateTime(2026, 6, 4);
          final product = await products.createProduct(
              code: '20148', name: '历史产品', boxesPerBoard: 40, piecesPerBox: 30);
          final batch = await products.createBatch(
              productId: product,
              actualBatch: 'FBLAFEX',
              dateBatch: '2029.8.11',
              initialBoxes: 100);
          final order = await orders.createOrder(
              waybillNo: '1699762', merchantName: '图源日用', orderDate: oldDate);
          await orders.addOrderItem(
              orderId: order,
              productId: product,
              batchId: batch,
              boxes: 57,
              boxesPerBoard: 40,
              piecesPerBox: 30);
          await OrderCompletionService(db)
              .updateStatus(orderId: order, target: OrderStatus.done);
          await db
              .update(db.stockMovements)
              .write(StockMovementsCompanion(movementDate: Value(oldDate)));
          final oldItems = await db.select(db.orderItems).get();
          final oldMovements = await db.select(db.stockMovements).get();
          final oldOrders = await db.select(db.orders).get();
          final nav = GlobalKey<NavigatorState>();
          Widget app(Widget home) => MaterialApp(
              navigatorKey: nav,
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: home);
          await t.pumpWidget(app(path == 'live-detail'
              ? OrderDetailScreen(orderId: order, database: db)
              : const Scaffold(body: Text('历史订单已存在'))));
          await t.pumpAndSettle();
          // The completed order existed BEFORE the layer specification was entered.
          nav.currentState!.push(MaterialPageRoute(
              builder: (_) =>
                  BaseInfoEditScreen(database: db, editingBatchId: batch)));
          await t.pumpAndSettle();
          final layer = find.descendant(
              of: find.byKey(const Key('boxesPerLayerField')),
              matching: find.byType(TextFormField));
          await t.ensureVisible(layer);
          await t.pumpAndSettle();
          await t.enterText(layer, '8');
          await t.pumpAndSettle();
          final save = find.byKey(const Key('saveBaseInfoButton'));
          await t.ensureVisible(save);
          await t.pumpAndSettle();
          await t.tap(save);
          await t.pumpAndSettle();
          final entry = await products.getBaseInfoEntry(batch);
          expect(entry!.batch.boxesPerLayer, 8);
          expect(entry.currentBoxes, 43);
          expect(entry.batch.initialBoxes, 100);
          final reread = await orders.orderDetail(order);
          expect(reread.lines.single.batch.boxesPerLayer, 8);
          final summaries = await orders.searchCompletedOrderSummaries(
              mode: OrderSearchMode.waybill,
              query: '1699762',
              offset: 0,
              limit: 10);
          expect(summaries.orders.single.restockSummaryText,
              contains('17箱（2层+1箱）'));
          if (path == 'live-detail') {
            expect(find.text('57箱＝1板＋17箱（2层+1箱）'), findsOneWidget);
          } else if (path == 'order-info-card') {
            nav.currentState!.push(MaterialPageRoute(
                builder: (_) => OrderListScreen(
                    database: db,
                    dateRange: DateTimeRange(start: oldDate, end: oldDate),
                    searchPreferenceStore: _Preferences())));
            await t.pumpAndSettle();
            expect(find.textContaining('20148 2029.8.11 需1板＋17箱（2层+1箱）'),
                findsOneWidget);
            await t.tap(find
                .byWidgetPredicate((w) => w is Text && w.data == '1699762'));
            await t.pumpAndSettle();
            expect(find.text('57箱＝1板＋17箱（2层+1箱）'), findsOneWidget);
          } else if (path == 'history-search') {
            nav.currentState!.push(MaterialPageRoute(
                builder: (_) => OrderListScreen(
                    database: db, searchPreferenceStore: _Preferences())));
            await t.pumpAndSettle();
            await t.tap(find.byKey(const Key('orderSearchButton')));
            await t.pumpAndSettle();
            await t.tap(find.byKey(const Key('orderSearchWaybillMode')));
            await t.enterText(
                find.byKey(const Key('orderHistorySearchField')), '1699762');
            await t.pump(const Duration(milliseconds: 500));
            await t.pumpAndSettle();
            expect(find.textContaining('20148 2029.8.11 需1板＋17箱（2层+1箱）'),
                findsOneWidget);
            await t.tap(find
                .byWidgetPredicate((w) => w is Text && w.data == '1699762'));
            await t.pumpAndSettle();
            expect(find.text('57箱＝1板＋17箱（2层+1箱）'), findsOneWidget);
          } else {
            nav.currentState!.push(MaterialPageRoute(
                builder: (_) => OutboundCalendarScreen(
                    database: db,
                    initialRange: DateTimeRange(
                        start: DateTime(2026, 12, 27),
                        end: DateTime(2026, 12, 27)),
                    searchPreferenceStore: _Preferences())));
            await t.pumpAndSettle();
            await t.ensureVisible(
                find.byKey(const ValueKey('outboundSearchType-waybill')));
            await t
                .tap(find.byKey(const ValueKey('outboundSearchType-waybill')));
            await t.enterText(find.byType(TextField).first, '1699762');
            await t.pump(const Duration(milliseconds: 500));
            await t.pumpAndSettle();
            expect(find.textContaining('运单 1699762 · 图源日用 · 57箱＝1板＋17箱（2层+1箱）'),
                findsOneWidget);
            // Product/batch aggregate headers must stay concise (no new specs).
            expect(find.textContaining('箱/层'), findsNothing);
            nav.currentState!.pop();
            await t.pumpAndSettle();
            nav.currentState!.push(MaterialPageRoute(
                builder: (_) => OutboundCalendarScreen(
                    database: db,
                    initialRange: DateTimeRange(start: oldDate, end: oldDate),
                    searchPreferenceStore: _Preferences())));
            await t.pumpAndSettle();
            expect(find.text('57箱＝1板＋17箱（2层+1箱）'), findsOneWidget);
          }
          expect(await db.select(db.orderItems).get(), oldItems);
          expect(await db.select(db.stockMovements).get(), oldMovements);
          expect(await db.select(db.orders).get(), oldOrders);
          expect(t.takeException(), isNull);
          // ignore: avoid_print
          print(
              'HISTORY_BACKFILL path=$path oldOrder=1699762 layerSavedAfterCompletion=8 stock=43 initial=100 rowsUnchanged=true');
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpAndSettle();
        });
      }
    }
  }
}
