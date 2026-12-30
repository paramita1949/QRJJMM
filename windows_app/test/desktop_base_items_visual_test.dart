import 'desktop_navigation_helper.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  setUpAll(() async {
    for (final entry in [
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      (
        'MaterialIcons',
        'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
      )
    ]) {
      final loader = FontLoader(entry.$1);
      loader.addFont(File(entry.$2).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
  testWidgets('base and item desktop fixture scenes', (t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory()),
        store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store),
        c = await DesktopWorkspaceCollection.load(store: store);
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'LS-195',
        name: '六神花露水 · 测试品',
        piecesPerBox: 12,
        boxesPerBoard: 40));
    final batch = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'JM261218',
        dateBatch: '261218',
        initialBoxes: 150,
        boxesPerBoard: 40,
        location: const Value('一号库 · A03'),
        remark: const Value('测试样本，非云端业务数据')));
    for (var i = 0; i < 8; i++) {
      final order = await db.into(db.orders).insert(OrdersCompanion.insert(
          waybillNo: 'JM-20261218-00$i',
          merchantName: i % 2 == 0 ? '华东日化门店' : '城市便利仓',
          orderDate: DateTime(2026, 12, 17 + i % 2),
          isUrgent: Value(i == 0)));
      await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
          orderId: order,
          productId: product,
          batchId: batch,
          boxes: 2 + i,
          boxesPerBoard: 40,
          piecesPerBox: 12,
          isPicked: Value(i % 2 == 0)));
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          batchId: batch,
          type: StockMovementType.orderOut,
          boxes: 2 + i,
          orderId: Value(order),
          movementDate: DateTime(2026, 12, 18, 9 + i)));
    }
    c.active.task.dateRange = DateTimeRange(
        start: DateTime(2026, 12, 17), end: DateTime(2026, 12, 18));
    final key = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
        key: key,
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
    Future<void> capture(String name) async {
      if (Platform.environment['BASEITEM_CAPTURE'] == '1') {
        await t.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
                  '../artifacts/windows-preparation-20261217-235247/windows-product/desktop-base-items/$name.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    }

    await t.tap(find.byKey(const ValueKey('desktop-nav-base')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('base-batch-$batch')));
    await t.pumpAndSettle();
    await capture('base-workspace');
    await t.tap(find.text('关联运单'));
    await t.pumpAndSettle();
    await navigateDesktop(t, 'orders');
    await t.tap(find.ancestor(
        of: find
            .byWidgetPredicate((w) => w is Icon && w.semanticLabel == '编辑商品数量'),
        matching: find.byType(IconButton)));
    await t.pumpAndSettle();
    await capture('item-workspace');
    expect(t.takeException(), null);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    c.dispose();
    prefs.dispose();
    await db.close();
  });
}
