import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_line_table.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_picking_summary.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_header_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_components.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());
  Future<int> fixture() async {
    final order = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'ORDER-20261222',
        merchantName: '浙江宁波超长中文商家名称用于宽窄验证',
        orderDate: DateTime(2026, 12, 22)));
    for (var i = 0; i < 2; i++) {
      final p = await db.into(db.products).insert(ProductsCompanion.insert(
          code: 'PRODUCT-LONG-CODE-$i',
          name: '六神花露水大瓶长中文品名-$i',
          boxesPerBoard: 40,
          piecesPerBox: 12));
      final b = await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p,
          actualBatch: i == 0 ? 'FDVCZEZ' : 'FDVCZEX',
          dateBatch: '2026.12.22',
          initialBoxes: 2000,
          boxesPerBoard: 40,
          tsRequired: Value(i == 0)));
      await db.into(db.orderItems).insert(OrderItemsCompanion.insert(
          orderId: order,
          productId: p,
          batchId: b,
          boxes: i == 0 ? 1000 : 1,
          boxesPerBoard: 40,
          piecesPerBox: 12,
          isPicked: Value(i == 1)));
    }
    return order;
  }

  Future<void> mount(WidgetTester t, Widget child,
      {double width = 1440, double scale = 1, bool dark = false}) async {
    t.view.physicalSize = Size(width, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        home: MediaQuery(
            data: MediaQueryData(
                size: Size(width, 1000), textScaler: TextScaler.linear(scale)),
            child: Scaffold(body: child))));
    await t.pumpAndSettle();
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  }

  testWidgets('TS与拣货分离', (t) async {
    final id = await fixture();
    final detail = await OrderDao(db).orderDetail(id);
    final picked = <bool>[];
    await mount(
        t,
        DesktopLineTable(
            detail: detail,
            database: db,
            selectedBatch: null,
            busy: false,
            onSelect: (_) {},
            onPicked: (_, value) => picked.add(value),
            onEdit: (_) {}));
    expect(find.text('扫码'), findsOneWidget);
    expect(find.text('TS'), findsOneWidget);
    expect(t.widget<Checkbox>(find.byType(Checkbox).first).value, false);
    expect(t.widget<Checkbox>(find.byType(Checkbox).last).value, true);
    final scroll = find.byKey(const ValueKey('desktop-line-horizontal'));
    await t.drag(scroll, const Offset(1600, 0));
    await t.pumpAndSettle();
    await t.tap(find.byType(Checkbox).first);
    await t.pump();
    expect(picked, [true]);
    expect(find.text('TS'), findsOneWidget);
    await close(t);
  });
  testWidgets('分列表头保持批号日期与板箱独立，整行展开并收起来源', (t) async {
    const row = DesktopPickingRow(
        productCode: 'PRODUCT-CODE',
        productName: '花露水',
        batchId: 1,
        actualBatch: 'FDVCZEZ',
        dateBatch: '2026.12.22',
        boxes: 83,
        pieces: 996,
        boxesPerBoard: 40,
        orderIds: [1, 2]);
    await mount(t, const DesktopPickingSummary(picked: false, rows: [row]));
    for (final title in ['产品码', '品名', '批号', '日期批号', '拣货板数', '拣货箱数', '来源']) {
      expect(find.text(title), findsOneWidget);
      expect(
          t.getTopLeft(find.text(title)).dy, t.getTopLeft(find.text('产品码')).dy);
    }
    // ignore: avoid_print
    print(
        'boardWithLoose=${find.text('2板＋3箱').evaluate().isNotEmpty} oldWholeOnly=${find.text('2 板').evaluate().isNotEmpty}');
    expect(find.text('2板＋3箱'), findsOneWidget);
    expect(find.text('2 板'), findsNothing);
    expect(find.byTooltip('2板＋3箱'), findsOneWidget);
    expect(find.text('83 箱'), findsNWidgets(2));
    await t.tap(find.descendant(
        of: find.byKey(const ValueKey(
            'desktop-summary-row-PRODUCT-CODE|FDVCZEZ|2026.12.22')),
        matching: find.text('PRODUCT-CODE')));
    await t.pump();
    final source = find.byKey(const ValueKey('desktop-source-orders'));
    expect(source, findsOneWidget);
    await t.tap(find.descendant(
        of: find.byKey(const ValueKey(
            'desktop-summary-row-PRODUCT-CODE|FDVCZEZ|2026.12.22')),
        matching: find.text('PRODUCT-CODE')));
    await t.pump();
    expect(source, findsNothing);
    await close(t);
  });
  for (final width in [
    360.0,
    800.0,
    999.0,
    1001.0,
    1024.0,
    1366.0,
    1440.0,
    1920.0
  ]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('宽窄字体明暗布局 $width / $scale', (t) async {
        final id = await fixture();
        final detail = await OrderDao(db).orderDetail(id);
        await mount(
            t,
            Column(children: [
              Expanded(
                  child: DesktopLineTable(
                      detail: detail,
                      database: db,
                      selectedBatch: null,
                      busy: false,
                      onSelect: (_) {},
                      onPicked: (_, __) {},
                      onEdit: (_) {})),
              Expanded(
                  child: DesktopPickingSummary(picked: false, rows: [
                DesktopPickingRow(
                    productCode: detail.lines.first.product.code,
                    productName: detail.lines.first.product.name,
                    batchId: detail.lines.first.batch.id,
                    actualBatch: 'FDVCZEZ',
                    dateBatch: '2026.12.22',
                    boxes: 1000,
                    pieces: 12000,
                    orderIds: [id],
                    boxesPerBoard: 40)
              ]))
            ]),
            width: width,
            scale: scale,
            dark: scale == 1.25);
        final viewport = find.byKey(const ValueKey('desktop-line-horizontal'));
        expect(t.getSize(viewport).width, lessThanOrEqualTo(width));
        final scroll = t.widget<SingleChildScrollView>(viewport);
        expect(scroll.scrollDirection, Axis.horizontal);
        expect(t.getTopLeft(find.text('产品码').first).dy,
            t.getTopLeft(find.text('日期批号').first).dy);
        await t.drag(viewport, const Offset(-2200, 0));
        await t.pumpAndSettle();
        expect(
            find
                .ancestor(
                    of: find.byWidgetPredicate(
                        (w) => w is Icon && w.semanticLabel == '编辑商品数量'),
                    matching: find.byType(IconButton))
                .first
                .hitTestable(),
            findsOneWidget);
        expect(t.takeException(), isNull);
        await close(t);
      });
    }
  }
  testWidgets('进度基于真实项数不是箱数，订单上下文保留', (t) async {
    final id = await fixture();
    final detail = await OrderDao(db).orderDetail(id);
    await mount(
        t, DesktopOrderDetail(database: db, orderId: id, onFinished: (_) {}));
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('desktop-picking-progress')),
            matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget);
    expect(find.textContaining('拣货中'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-order-urgent')));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.isUrgent, true);
    await t.tap(find.byKey(const ValueKey('desktop-order-urgent')));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.isUrgent, false);
    expect(find.byTooltip('打印标签'), findsOneWidget);
    final scroll = find.byKey(const ValueKey('desktop-line-horizontal'));
    await t.drag(scroll, const Offset(2200, 0));
    await t.pumpAndSettle();
    await t.tap(find.byType(Checkbox).first);
    await t.pumpAndSettle();
    expect(
        (await OrderDao(db).orderDetail(id))
            .lines
            .every((l) => l.item.isPicked),
        true);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('desktop-picking-progress')),
            matching: find.byIcon(Icons.check_rounded)),
        findsNWidgets(2));
    expect(find.text('TS'), findsOneWidget);
    expect(detail.order.id,
        t.widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail)).orderId);
    await close(t);
  });
  testWidgets('header扫码枪面板内新增编辑删除选择清除与取消', (t) async {
    final id = await fixture();
    await mount(
        t, DesktopOrderDetail(database: db, orderId: id, onFinished: (_) {}));
    Future<void> open() async {
      await t.tap(find.byKey(const ValueKey('desktop-scanner-menu')));
      await t.pumpAndSettle();
    }

    await open();
    await t.tap(find.text('1号'));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.scannerGun, '1号');
    await open();
    await t.tap(find.byTooltip('管理扫码枪'));
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await t.tap(find.byTooltip('新增扫码枪'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-scanner-label')), '仓库A');
    await t.tap(find.text('保存名称'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('编辑扫码枪 仓库A'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-scanner-label')), '仓库B');
    await t.tap(find.text('保存名称'));
    await t.pumpAndSettle();
    expect(await OrderDao(db).scannerGunOptions(), contains('仓库B'));
    expect(await OrderDao(db).scannerGunOptions(), isNot(contains('仓库A')));
    await t.tap(find.byTooltip('完成管理'));
    await t.pumpAndSettle();
    await t.tap(find.text('仓库B'));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.scannerGun, '仓库B');
    await open();
    await t.tap(find.byTooltip('管理扫码枪'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('删除扫码枪 仓库B'));
    await t.pumpAndSettle();
    await t.tap(find.text('取消').last);
    await t.pumpAndSettle();
    expect(await OrderDao(db).scannerGunOptions(), contains('仓库B'));
    await t.tap(find.byTooltip('删除扫码枪 仓库B'));
    await t.pumpAndSettle();
    await t.tap(find.text('确认删除'));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.scannerGun, isNull);
    expect(await OrderDao(db).scannerGunOptions(), isNot(contains('仓库B')));
    await t.tap(find.byKey(const ValueKey('desktop-scanner-menu')));
    await t.pumpAndSettle();
    await open();
    await t.tap(find.text('3号'));
    await t.pumpAndSettle();
    await open();
    await t.tap(find.byTooltip('清除选择'));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.scannerGun, isNull);
    await close(t);
  });
  testWidgets('header编辑保留草稿及手机同一保存逻辑', (t) async {
    final id = await fixture();
    final task = DesktopTaskContext();
    var saved = false;
    await mount(
        t,
        DesktopOrderHeaderEditor(
            database: db,
            order: (await OrderDao(db).orderDetail(id)).order,
            task: task,
            onSaved: () => saved = true,
            onCancel: () {}),
        width: 560,
        scale: 1.5);
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-number')), 'MANUAL-NEW');
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-note')), '保留备注');
    await t.tap(find.byKey(const ValueKey('desktop-header-urgent')));
    await t.tap(find.descendant(
        of: find.byKey(const ValueKey('desktop-header-scanner')),
        matching: find.byKey(const ValueKey('desktop-scanner-menu'))));
    await t.pumpAndSettle();
    await t.tap(find.text('4号').last);
    await t.pumpAndSettle();
    expect((task.drafts['order-header-$id'] as Map)['scanner'], '4号');
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    final order = (await OrderDao(db).orderDetail(id)).order;
    expect(order.waybillNo, 'MANUAL-NEW');
    expect(order.remark, '保留备注');
    expect(order.isUrgent, true);
    expect(order.scannerGun, '4号');
    expect(saved, true);
    expect(task.drafts, isEmpty);
    expect(t.takeException(), isNull);
    await close(t);
  });
  testWidgets('扫码复用真实解析和DAO，仅定位不伪造完成', (t) async {
    final id = await fixture();
    await mount(
        t, DesktopOrderDetail(database: db, orderId: id, onFinished: (_) {}));
    await t.tap(find.byTooltip('扫码定位产品'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('desktopScannerInput')), 'FDVCZEZ');
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect(find.textContaining('已定位产品'), findsOneWidget);
    expect(
        t.widget<DesktopLineTable>(find.byType(DesktopLineTable)).selectedBatch,
        (await OrderDao(db).orderDetail(id)).lines.first.batch.id);
    expect(
        (await OrderDao(db).orderDetail(id)).lines.first.item.isPicked, false);
    expect(
        (await OrderDao(db).orderDetail(id)).order.status, OrderStatus.pending);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    await t.tap(find.byTooltip('扫码定位产品'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('desktopScannerInput')), 'NOTFOUND');
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect(find.textContaining('未匹配当前订单'), findsOneWidget);
    expect(
        (await OrderDao(db).orderDetail(id)).lines.first.item.isPicked, false);
    await close(t);
  });
  testWidgets('出库撤销确认及原订单上下文', (t) async {
    final id = await fixture();
    await mount(
        t, DesktopOrderDetail(database: db, orderId: id, onFinished: (_) {}));
    await t.tap(find.widgetWithText(OutlinedButton, '完成'));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(
        (await OrderDao(db).orderDetail(id)).order.status, OrderStatus.pending);
    await t.tap(find.widgetWithText(OutlinedButton, '完成'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '确认完成'));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.status, OrderStatus.done);
    expect((await db.select(db.stockMovements).get()).length, 2);
    expect(t.widget<Checkbox>(find.byType(Checkbox).first).onChanged, isNull);
    await t.tap(find.byKey(const ValueKey('desktop-revert-outbound')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '撤销出库'));
    await t.pumpAndSettle();
    expect(
        (await OrderDao(db).orderDetail(id)).order.status, OrderStatus.pending);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(
        t.widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail)).orderId,
        id);
    await close(t);
  });
  testWidgets('空明细进度不显示完成', (t) async {
    final id = await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'EMPTY',
        merchantName: '商家',
        orderDate: DateTime(2026, 12, 22)));
    await mount(
        t, DesktopPickingProgress(detail: await OrderDao(db).orderDetail(id)));
    expect(find.textContaining('暂无明细'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await close(t);
  });
  testWidgets('订单编辑返回保留选中批号及草稿', (t) async {
    final id = await fixture();
    final task = DesktopTaskContext();
    await mount(
        t,
        DesktopOrderDetail(
            database: db, orderId: id, task: task, onFinished: (_) {}));
    final first = (await OrderDao(db).orderDetail(id)).lines.first;
    // The stock side panel repeats the product code; select the order row,
    // not a global text match or the centre of the horizontally wide row.
    final codeCell = find.descendant(
        of: find.byType(DesktopLineTable),
        matching: find.text(first.product.code));
    expect(codeCell, findsOneWidget);
    await t.ensureVisible(codeCell);
    await t.tap(codeCell.hitTestable());
    await t.pumpAndSettle();
    expect(
        t.widget<DesktopLineTable>(find.byType(DesktopLineTable)).selectedBatch,
        first.batch.id);
    await t.tap(find.byTooltip('编辑订单'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-merchant')), '编辑后商家');
    expect((task.drafts['order-header-$id'] as Map)['merchant'], '编辑后商家');
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.merchantName, '编辑后商家');
    expect(
        t.widget<DesktopLineTable>(find.byType(DesktopLineTable)).selectedBatch,
        first.batch.id);
    await t.tap(find.byTooltip('编辑订单'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-header-merchant')), '不保存');
    await t.tap(find.widgetWithText(TextButton, '取消'));
    await t.pumpAndSettle();
    expect((await OrderDao(db).orderDetail(id)).order.merchantName, '编辑后商家');
    expect(task.drafts, isEmpty);
    expect(
        t.widget<DesktopLineTable>(find.byType(DesktopLineTable)).selectedBatch,
        first.batch.id);
    expect(
        t.widget<DesktopOrderDetail>(find.byType(DesktopOrderDetail)).orderId,
        id);
    await close(t);
  });
  for (final width in [360.0, 800.0, 999.0, 1001.0, 1440.0]) {
    for (final height in [600.0, 768.0]) {
      testWidgets('订单实际面板可达操作 $width / $height / 1.5', (t) async {
        final id = await fixture();
        await mount(
            t,
            Center(
                child: SizedBox(
                    width: width,
                    height: height,
                    child: DesktopOrderDetail(
                        database: db, orderId: id, onFinished: (_) {}))),
            width: width,
            scale: 1.5);
        expect(find.byTooltip('打印标签'), findsOneWidget);
        expect(find.byKey(const ValueKey('desktop-order-scanner')),
            findsOneWidget);
        expect(
            find.descendant(
                of: find.byKey(const ValueKey('desktop-picking-progress')),
                matching: find.byIcon(Icons.check_rounded)),
            findsOneWidget);
        final table = find.byType(DesktopLineTable);
        expect(t.getSize(table).height, greaterThanOrEqualTo(240));
        if (width < 500 || height < 780) {
          final cardScroll =
              find.byKey(const ValueKey('desktop-order-content-scroll'));
          expect(cardScroll, findsOneWidget);
          expect(t.getSize(cardScroll).height, lessThanOrEqualTo(height));
          expect(t.getSize(table).height, lessThanOrEqualTo(height));
          await t.ensureVisible(
              find.byKey(const ValueKey('desktop-order-total-boxes')));
          expect(
              find
                  .byKey(const ValueKey('desktop-order-total-boxes'))
                  .hitTestable(),
              findsOneWidget);
          await t.ensureVisible(find.byTooltip('打印标签'));
          expect(find.byTooltip('打印标签').hitTestable(), findsOneWidget);
        }
        await t.ensureVisible(find.widgetWithText(OutlinedButton, '完成'));
        expect(find.widgetWithText(OutlinedButton, '完成').hitTestable(),
            findsOneWidget);
        expect(t.takeException(), isNull);
        await close(t);
      });
    }
  }
}
