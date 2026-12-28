// ignore_for_file: avoid_print
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('ledger date/initial/physical cycle $width/$scale',
          (t) async {
        await t.binding.setSurfaceSize(Size(width, 768));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final dao = ProductDao(db);
        final p = await dao.createProduct(
            code: '72067', name: '六神花露水', boxesPerBoard: 40, piecesPerBox: 30);
        final ids = <int>[];
        for (var i = 0; i < 4; i++) {
          final id = await dao.createBatch(
              productId: p,
              actualBatch: 'SORT-$i',
              dateBatch: '2029.9.${i + 1}',
              initialBoxes: [30, 10, 20, 20][i],
              receivedAt: DateTime(2026, 12, [3, 1, 2, 2][i]));
          ids.add(id);
          if (i == 3) {
            await (db.update(db.batches)..where((b) => b.id.equals(id)))
                .write(const BatchesCompanion(receivedAt: Value(null)));
          }
          if (i == 0 || i == 2) {
            await db.into(db.stockMovements).insert(
                StockMovementsCompanion.insert(
                    batchId: id,
                    movementDate: DateTime(2026, 12, 4),
                    type: StockMovementType.orderOut,
                    boxes: i == 0 ? 25 : 5));
          }
        }
        final task = DesktopTaskContext()
          ..baseBatchId = ids.first
          ..baseProductId = p
          ..baseQuery = 'SORT';
        task.drafts['sort-fixture'] = 'preserve';
        await t.pumpWidget(captureUi(MaterialApp(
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
                    onOpenOrders: (_) {})))));
        await t.pumpAndSettle();
        Finder key(String name) => find.byKey(ValueKey(name));
        List<int> order() {
          final sorted = ids.toList()
            ..sort((a, b) => t
                .getRect(key('base-batch-$a'))
                .top
                .compareTo(t.getRect(key('base-batch-$b')).top));
          return sorted;
        }

        final baseline = order();
        expect(find.text('入库日期'), findsOneWidget);
        expect(find.text('实物箱数'), findsOneWidget);
        for (var i = 0; i < ids.length; i++) {
          final dateCell = key('base-ledger-received-${ids[i]}');
          expect(
              find.descendant(
                  of: dateCell,
                  matching:
                      find.text(i == 3 ? '—' : '2026-12-0${[3, 1, 2, 2][i]}')),
              findsOneWidget);
          expect(
              find.descendant(
                  of: key('base-ledger-boxes-${ids[i]}'),
                  matching: find.text('${[5, 10, 15, 20][i]}')),
              findsOneWidget);
        }
        for (final column in ['received', 'initial', 'boxes']) {
          final heading = key('base-ledger-heading-$column');
          final indicator = find.descendant(
              of: heading, matching: find.byIcon(Icons.swap_vert));
          expect(indicator, findsOneWidget);
          expect(
              t
                  .widget<Tooltip>(find.descendant(
                      of: heading, matching: find.byType(Tooltip)))
                  .message,
              '排序');

          Future<void> click() async {
            await t.ensureVisible(heading);
            await t.tap(heading);
            await t.pumpAndSettle();
          }

          final ascending = switch (column) {
            'received' => [ids[1], ids[2], ids[0], ids[3]],
            'initial' => [
                ids[1],
                ...baseline.where((id) => id == ids[2] || id == ids[3]),
                ids[0]
              ],
            _ => [ids[0], ids[1], ids[2], ids[3]],
          };
          final descending = switch (column) {
            'received' => [ids[0], ids[2], ids[1], ids[3]],
            'initial' => [
                ids[0],
                ...baseline.where((id) => id == ids[2] || id == ids[3]),
                ids[1]
              ],
            _ => [ids[3], ids[2], ids[1], ids[0]],
          };
          await click();
          expect(order(), ascending);
          expect(indicator, findsOneWidget);
          expect(key('base-sort-reset'), findsOneWidget);
          await click();
          expect(order(), descending);
          expect(indicator, findsOneWidget);
          await click();
          expect(order(), baseline);
          expect(indicator, findsOneWidget);
          print('LEDGER_SORT width=$width scale=$scale field=$column '
              'ascending=$ascending descending=$descending default=$baseline');
        }
        await t.ensureVisible(key('base-ledger-heading-boxes'));
        await t.tap(key('base-ledger-heading-boxes'));
        await t.pumpAndSettle();
        await t.tap(key('base-sort-reset'));
        await t.pumpAndSettle();
        expect(order(), baseline);
        expect(task.baseBatchId, ids.first);
        expect(task.baseProductId, p);
        expect(task.baseQuery, 'SORT');
        expect(task.drafts['sort-fixture'], 'preserve');
        final left = t.getRect(key('base-ledger-heading-received')).left;
        expect(left,
            closeTo(t.getRect(key('base-ledger-received-${ids[0]}')).left, .1));
        expect(t.takeException(), isNull);
        if (width == 1440 && scale == 1) {
          await t.ensureVisible(key('base-ledger-heading-code'));
          await captureDesktopUi(t, 'ledger-date-sort');
        }
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      });
    }
  }
}
