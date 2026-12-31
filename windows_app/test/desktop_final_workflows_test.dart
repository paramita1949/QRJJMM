import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/qr_preview_history_dao.dart';
import 'package:qrscan_windows/data/daos/qr_range_history_dao.dart';
import 'package:qrscan_windows/data/daos/broken_box_code_dao.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_qr.dart';
import 'package:qrscan_windows/features/desktop/desktop_new_order.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_ocr_matcher.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_ocr_models.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_screen.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';
import 'package:qrscan_windows/services/qr_parser.dart';

class NativeConfigStore extends FileAiConfigStore {
  NativeConfigStore();
  AiOcrConfig current = AiOcrConfig.fromJson({}).copyWith(
      provider: AiOcrConfig.modelscopeProvider,
      modelscopeModel: '',
      modelscopeToken: '');
  bool fail = false;
  @override
  Future<AiOcrConfig> load() async => current;
  @override
  Future<void> save(AiOcrConfig config) async {
    if (fail) throw const FileSystemException('test denied');
    current = config;
  }
}

void main() {
  late AppDatabase db;
  late DesktopTaskContext task;
  late int product;
  int? created;
  String raw(int serial) => '00P${serial.toString().padLeft(10, '0')}BATCH01ZZ';
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    task = DesktopTaskContext();
    created = null;
    product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P', name: '桌面测试品', boxesPerBoard: 40, piecesPerBox: 12));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'BATCH01',
        dateBatch: '261218',
        initialBoxes: 100,
        boxesPerBoard: 40));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            SystemChannels.platform, (call) async => null);
  });
  tearDown(() => db.close());
  Future<void> start(WidgetTester t, Widget child,
      {Size size = const Size(1500, 900)}) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: child)));
    await t.pumpAndSettle();
  }

  Future<void> stop(WidgetTester t) => t.pumpWidget(const SizedBox());
  Widget qr() => DesktopQrWorkspace(database: db, task: task);
  Widget create() => DesktopNewOrderWorkspace(
      database: db, task: task, onCreated: (id) => created = id);
  testWidgets(
      'native QR input generates same parser bytes and history on shared database',
      (t) async {
    await start(t, qr());
    await t.enterText(find.byKey(const ValueKey('qr-count')), '3');
    await t.enterText(find.byKey(const ValueKey('qr-raw')), raw(1));
    await t.tap(find.byKey(const ValueKey('qr-accept')));
    await t.pumpAndSettle();
    final s = task.qrSession as DesktopQrSession;
    expect(s.result!.records.map((r) => r.content), [raw(1), raw(2), raw(3)]);
    expect(await QrPreviewHistoryDao(db).latest(), hasLength(1));
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(task.dirty, false);
    await t.tap(find.byTooltip('下一箱'));
    await t.pumpAndSettle();
    expect(s.index, 1);
    await stop(t);
    await start(t, qr());
    expect((task.qrSession as DesktopQrSession).index, 1);
    await stop(t);
  });
  testWidgets('invalid input and serial overflow preserve prior preview',
      (t) async {
    await start(t, qr());
    await t.enterText(find.byKey(const ValueKey('qr-raw')), 'wrong');
    await t.tap(find.byKey(const ValueKey('qr-accept')));
    await t.pumpAndSettle();
    expect(find.textContaining('格式不匹配'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('qr-raw')), raw(9999999999));
    await t.enterText(find.byKey(const ValueKey('qr-count')), '20');
    await t.tap(find.byKey(const ValueKey('qr-accept')));
    await t.pumpAndSettle();
    expect((task.qrSession as DesktopQrSession).result, isNull);
    expect(await QrPreviewHistoryDao(db).latest(), isEmpty);
    await stop(t);
  });
  testWidgets('range collects same group and original stable cluster rule',
      (t) async {
    await start(t, qr());
    await t.tap(find.byKey(const ValueKey('qr-mode-range')));
    await t.pumpAndSettle();
    for (final i in [1, 3, 800]) {
      await t.enterText(find.byKey(const ValueKey('qr-raw')), raw(i));
      await t.tap(find.byKey(const ValueKey('qr-accept')));
      await t.pumpAndSettle();
    }
    expect(desktopStableQrSerials((task.qrSession as DesktopQrSession).scans),
        [1, 3]);
    await t.tap(find.byKey(const ValueKey('qr-build')));
    await t.pumpAndSettle();
    expect((task.qrSession as DesktopQrSession).result!.records, hasLength(3));
    expect((await QrRangeHistoryDao(db).latest()).single.ignoredCount, 1);
    await stop(t);
  });
  testWidgets('broken register and delete only its own record', (t) async {
    await start(t, qr());
    await t.tap(find.byKey(const ValueKey('qr-mode-broken')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('qr-raw')), raw(7));
    await t.tap(find.byKey(const ValueKey('qr-accept')));
    await t.pumpAndSettle();
    expect(await BrokenBoxCodeDao(db).latest(), hasLength(1));
    await t.tap(find.byTooltip('删除破损记录'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '删除记录'));
    await t.pumpAndSettle();
    expect(await BrokenBoxCodeDao(db).latest(), isEmpty);
    expect((await db.select(db.batches).get()).single.initialBoxes, 100);
    await stop(t);
  });
  testWidgets('autoplay stops at end and unmount pauses session', (t) async {
    await start(t, qr());
    await t.enterText(find.byKey(const ValueKey('qr-count')), '2');
    await t.enterText(find.byKey(const ValueKey('qr-raw')), raw(1));
    await t.tap(find.byKey(const ValueKey('qr-accept')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('qr-play')));
    await t.pump(const Duration(seconds: 1));
    expect((task.qrSession as DesktopQrSession).index, 1);
    await stop(t);
    await t.pump(const Duration(seconds: 3));
    await start(t, qr());
    expect(find.text('自动切换'), findsOneWidget);
    await stop(t);
  });
  testWidgets(
      'new order validates fields retains draft and creates no stock movements',
      (t) async {
    await start(t, create());
    await t.tap(find.byKey(const ValueKey('new-order-save')));
    await t.pumpAndSettle();
    expect(find.text('请填写运单号'), findsOneWidget);
    await t.enterText(
        find.byKey(const ValueKey('new-order-number')), 'WIN-NEW');
    await t.enterText(
        find.descendant(
            of: find.byKey(const ValueKey('new-order-merchant')),
            matching: find.byType(TextField)),
        '测试门店');
    await stop(t);
    await start(t, create());
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('new-order-number')))
            .controller!
            .text,
        'WIN-NEW');
    final productInput = find.descendant(
        of: find.byKey(const ValueKey('new-order-product')),
        matching: find.byType(TextField));
    await t.ensureVisible(productInput);
    await t.tap(productInput);
    await t.enterText(productInput, 'P');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(MenuItemButton, 'P').hitTestable());
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('new-order-batch-row-1')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('new-order-boxes')), '10');
    await t.ensureVisible(find.byKey(const ValueKey('new-order-save')));
    await t.tap(find.byKey(const ValueKey('new-order-save')));
    await t.pumpAndSettle();
    expect(created, isNull);
    expect(await db.select(db.orders).get(), hasLength(1));
    expect(task.drafts, isEmpty);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    await stop(t);
  });
  testWidgets('native OCR review commits matched lines and no out movement',
      (t) async {
    const source = WaybillOcrDraft(
        waybillNo: '000WINOCR',
        merchantName: '识别门店',
        orderDateText: '2026-12-18',
        rows: [
          WaybillOcrRow(
              productCode: 'P',
              productName: '桌面测试品',
              actualBatch: 'BATCH01',
              dateBatch: '261218',
              boxes: 4)
        ],
        warnings: [
          '测试复核'
        ]);
    final matched = await WaybillOcrMatcher(ProductDao(db)).match(source);
    task.drafts['new-order-ocr'] =
        DesktopOrderOcrDraft(matched, 'missing-test.png', []);
    await start(t, create());
    expect(
        find.byKey(const ValueKey('desktop-order-ocr-review')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-ocr-save')));
    await t.pumpAndSettle();
    expect(created, isNotNull);
    expect((await db.select(db.orders).get()).single.waybillNo, 'WINOCR');
    expect((await db.select(db.orderItems).get()).single.boxes, 4);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    await stop(t);
  });
  testWidgets(
      'native AI empty ModelScope saves honestly and failure stays visible',
      (t) async {
    final store = NativeConfigStore();
    await start(t, AiConfigScreen(desktop: true, configStore: store));
    expect(find.byKey(const ValueKey('desktop-ai-workspace')), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, '立即保存'));
    await t.pumpAndSettle();
    expect(store.current.modelscopeModel, '');
    expect(find.text('配置已保存'), findsOneWidget);
    store.fail = true;
    await t.tap(find.widgetWithText(FilledButton, '立即保存'));
    await t.pumpAndSettle();
    expect(find.textContaining('保存失败'), findsOneWidget);
    await stop(t);
  });
  test('stable cluster ties prefer narrow span', () {
    final list = [1, 3, 900, 901].map((i) => QrParser.parse(raw(i))!).toList();
    expect(desktopStableQrSerials(list), [900, 901]);
  });
  testWidgets(
      'random QR history restores exact original sequence without insert',
      (t) async {
    await start(t, qr());
    await t.enterText(find.byKey(const ValueKey('qr-count')), '4');
    await t.tap(find.byType(CheckboxListTile));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('qr-raw')), raw(50));
    await t.tap(find.byKey(const ValueKey('qr-accept')));
    await t.pumpAndSettle();
    final original = (task.qrSession as DesktopQrSession)
        .result!
        .records
        .map((r) => r.content)
        .toList();
    final saved = (await QrPreviewHistoryDao(db).latest()).single;
    expect(saved.generatedCodes, original);
    await t.tap(find.text('BATCH01').last);
    await t.pumpAndSettle();
    expect(
        (task.qrSession as DesktopQrSession)
            .result!
            .records
            .map((r) => r.content)
            .toList(),
        original);
    expect(await QrPreviewHistoryDao(db).latest(), hasLength(1));
    await stop(t);
  });
}
