// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_ui_capture.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      for (final height in [600.0, 768.0]) {
        testWidgets(
            'inbound physical stock and receipt year filters $width/$scale/$height',
            (t) async {
          await t.binding.setSurfaceSize(Size(width, height));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final dao = ProductDao(db);
          final product = await dao.createProduct(
              code: '72067',
              name: '六神花露水',
              boxesPerBoard: 40,
              piecesPerBox: 30);
          final ids = <int>[];
          for (var i = 0; i < 5; i++) {
            ids.add(await dao.createBatch(
                productId: product,
                actualBatch: 'FILTER-$i',
                dateBatch: '2029.9.1',
                initialBoxes: [100, 60, 10, 10, 50][i],
                receivedAt: DateTime([2026, 2027, 2026, 2026, 2027][i], 1, 5)));
          }
          await (db.update(db.batches)..where((b) => b.id.equals(ids[2])))
              .write(const BatchesCompanion(receivedAt: Value(null)));
          await (db.update(db.batches)..where((b) => b.id.equals(ids[4])))
              .write(const BatchesCompanion(frozenBoxes: Value(50)));
          await db.into(db.stockMovements).insert(
              StockMovementsCompanion.insert(
                  batchId: ids[3],
                  movementDate: DateTime(2026),
                  type: StockMovementType.orderOut,
                  boxes: 10));
          final task = DesktopTaskContext()..baseProductId = product;
          task.drafts['unrelated-fixture'] = 'retain';
          Widget page() => captureUi(MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: desktopCaptureTheme,
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: DesktopBaseWorkspace(
                      database: db,
                      task: task,
                      onOpenInventory: (_) {},
                      onOpenOrders: (_) {}))));
          await t.pumpWidget(page());
          await t.pumpAndSettle();
          Finder row(int i) => find.byKey(ValueKey('base-batch-${ids[i]}'));
          Future<void> reveal(int i) async {
            if (row(i).evaluate().isEmpty) {
              final scroll = find
                  .descendant(
                      of: find.byKey(const ValueKey('base-batch-rows')),
                      matching: find.byType(Scrollable))
                  .first;
              final state = t.state<ScrollableState>(scroll);
              state.position.jumpTo(state.position.maxScrollExtent);
              await t.pumpAndSettle();
            }
          }

          expect(row(3), findsNothing,
              reason:
                  'zero physical stock automatically moves out of default list');
          await reveal(4);
          expect(row(4), findsOneWidget,
              reason:
                  'fully frozen but physically present stock is not zero stock');
          Future<void> select(String key, String label) async {
            final f = find.descendant(
                of: find.byKey(ValueKey(key)), matching: find.text(label));
            await t.ensureVisible(f);
            await t.tap(f);
            await t.pumpAndSettle();
          }

          await select('base-stock-filter', '零库存');
          expect(row(3), findsOneWidget);
          expect(row(0), findsNothing);
          await select('base-stock-filter', '全部');
          await select('base-year-filter', '2027年');
          expect(row(1), findsOneWidget);
          expect(row(4), findsOneWidget);
          expect(row(0), findsNothing);
          await select('base-year-filter', '2026年');
          expect(row(0), findsOneWidget);
          expect(row(3), findsOneWidget);
          expect(row(2), findsNothing);
          await select('base-year-filter', '未标记');
          expect(row(2), findsOneWidget);
          expect(row(0), findsNothing);
          await select('base-year-filter', '全部年份');
          await select('base-stock-filter', '有库存');
          await db.into(db.stockMovements).insert(
              StockMovementsCompanion.insert(
                  batchId: ids[1],
                  movementDate: DateTime(2027),
                  type: StockMovementType.orderOut,
                  boxes: 60));
          await t.pumpAndSettle();
          expect(row(1), findsNothing);
          await select('base-stock-filter', '零库存');
          expect(row(1), findsOneWidget);
          expect(row(3), findsOneWidget);
          await db.into(db.stockMovements).insert(
              StockMovementsCompanion.insert(
                  batchId: ids[1],
                  movementDate: DateTime(2027),
                  type: StockMovementType.inAdjust,
                  boxes: 5));
          await t.pumpAndSettle();
          expect(row(1), findsNothing);
          await select('base-stock-filter', '有库存');
          expect(row(1), findsOneWidget);
          expect((await db.select(db.batches).get()).length, 5);
          await select('base-year-filter', '2027年');
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          await t.pumpWidget(page());
          await t.pumpAndSettle();
          expect(row(1), findsOneWidget);
          expect(row(4), findsOneWidget);
          expect(row(0), findsNothing);
          await select('base-year-filter', '全部年份');
          expect(task.baseProductId, product);
          expect(task.drafts['unrelated-fixture'], 'retain');
          print([
            'INBOUND_FILTER',
            width,
            scale,
            'stock-button',
            t.getRect(find.byKey(const ValueKey('base-stock-filter'))),
            'year-button',
            t.getRect(find.byKey(const ValueKey('base-year-filter'))),
            'zero-records-preserved',
            5
          ]);
          if (width == 1440 && scale == 1 && height == 768) {
            await captureDesktopUi(t, 'inbound-stock-years');
          }
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        });
      }
    }
  }
  testWidgets('sidebar labels use inbound details and inventory details',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final prefs = await DesktopPreferences.load(store: MemoryDesktopStore());
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopShell(
                database: db,
                preferences: prefs,
                onPrepareImport: () async {},
                onImportCompleted: ({bool seedIfEmpty = false}) async {},
                moduleBuilders: {
          'base': (_) => const Text('fixture-base'),
          'inventory': (_) => const Text('fixture-inventory')
        }))));
    await t.pumpAndSettle();
    expect(find.text('入库详情'), findsOneWidget);
    expect(find.text('库存明细'), findsOneWidget);
    expect(desktopWidgetTitles['base'], '入库详情');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    prefs.dispose();
    await db.close();
  });
}
