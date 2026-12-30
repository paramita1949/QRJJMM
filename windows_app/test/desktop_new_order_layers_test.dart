import 'desktop_ui_capture.dart';
// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_new_order.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';

class _ConfiguredModels extends FileAiConfigStore {
  @override
  Future<AiOcrConfig> load() async => AiOcrConfig.fromJson({
        'geminiApiKey': 'fixture-not-a-real-key',
        'modelscopeToken': 'fixture-not-a-real-token',
        'modelscopeModel': 'fixture/vision',
      });
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'clipboard preview and inline model selection preserve order draft',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1024, 768);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final task = DesktopTaskContext();
    final imgBytes = img.encodePng(img.fill(img.Image(width: 160, height: 80),
        color: img.ColorRgb8(61, 110, 150)));
    Uint8List? clipboard;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'WB-TEXT'};
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    var pickerCalls = 0;
    var scale = 1.0;
    late StateSetter update;
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        debugShowCheckedModeBanner: false,
        builder: (context, child) => StatefulBuilder(builder: (context, set) {
              update = set;
              return MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!);
            }),
        home: Scaffold(
            body: DesktopNewOrderWorkspace(
          database: db,
          task: task,
          onCreated: (_) {},
          readClipboardImage: () async => clipboard,
          imagePicker: (_) async {
            pickerCalls++;
            return null;
          },
          configStore: _ConfiguredModels(),
        )))));
    await t.pumpAndSettle();
    final number = find.byKey(const ValueKey('new-order-number'));
    await t.tap(number);
    Future<void> paste() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyV);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
    }

    await paste();
    expect(t.widget<TextField>(number).controller!.text, 'WB-TEXT');
    final preview = find.byKey(const ValueKey('new-order-image-preview'));
    final add = find.byKey(const ValueKey('new-order-image-add'));
    expect(preview, findsNothing);
    clipboard = imgBytes;
    await paste();
    expect(preview, findsOneWidget);
    expect(pickerCalls, 0);
    expect(t.widget<TextField>(number).controller!.text, 'WB-TEXT');
    expect(await db.select(db.orders).get(), isEmpty);
    final dropdown = find.byKey(const ValueKey('new-order-model'));
    expect(dropdown, findsOneWidget);
    await t.tap(dropdown);
    await t.pumpAndSettle();
    await t.tap(find.text('魔搭 · fixture/vision').last);
    await t.pumpAndSettle();
    expect(find.text('魔搭 · fixture/vision').hitTestable(), findsOneWidget);
    expect((task.drafts['new-order-model'] as Map)['model'], 'fixture/vision');
    expect(number, findsOneWidget);
    await captureDesktopUi(t, 'order-image-preview-model');
    final form = find.byKey(const ValueKey('desktop-new-order'));
    final tools = find.byKey(const ValueKey('desktop-new-order-context'));
    for (final (width, height, textScale) in [
      (800.0, 600.0, 1.5),
      (887.0, 768.0, 1.25),
      (888.0, 768.0, 1.25),
      (1024.0, 768.0, 1.0),
      (1366.0, 600.0, 1.25),
      (1440.0, 768.0, 1.5),
      (1920.0, 768.0, 1.0),
    ]) {
      t.view.physicalSize = Size(width, height);
      update(() => scale = textScale);
      await t.pumpAndSettle();
      print(
          'IMAGE_LAYOUT width=$width height=$height scale=$scale form=${t.getSize(form).width} tools=${t.getSize(tools).width}');
      expect(t.getSize(form).width, lessThanOrEqualTo(640));
      expect(t.getSize(tools).width, 280);
      if (width < 888) {
        expect(t.getTopLeft(tools).dx, t.getTopLeft(form).dx);
        expect(t.getTopLeft(tools).dy, greaterThan(t.getBottomLeft(form).dy));
      } else {
        expect(t.getTopLeft(tools).dy, t.getTopLeft(form).dy);
        expect(t.getTopLeft(tools).dx, t.getTopRight(form).dx + 16);
      }
      expect(t.widget<TextField>(number).controller!.text, 'WB-TEXT');
      expect(preview, findsOneWidget);
      expect(find.text('魔搭 · fixture/vision'), findsWidgets);
      expect(t.takeException(), isNull);
    }
    await t.tap(find.byTooltip('移除图片'));
    await t.pumpAndSettle();
    expect(preview, findsNothing);
    await t.tap(add);
    await t.pumpAndSettle();
    expect(preview, findsOneWidget);
    expect(pickerCalls, 0);
    await t.tap(find.byTooltip('移除图片'));
    await t.pumpAndSettle();
    clipboard = null;
    await t.tap(add);
    await t.pumpAndSettle();
    expect(pickerCalls, 1);
    expect(preview, findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
  testWidgets(
      'one page merchant dropdown continue same order and next resets safely',
      (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final p = await db.into(db.products).insert(ProductsCompanion.insert(
        code: 'P001', name: '产品一', boxesPerBoard: 40, piecesPerBox: 12));
    final b = await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: p,
        actualBatch: 'B001',
        dateBatch: '2029.9.25',
        initialBoxes: 100,
        boxesPerBoard: 40));
    await db.into(db.orders).insert(OrdersCompanion.insert(
        waybillNo: 'HISTORY',
        merchantName: '历史商家',
        orderDate: DateTime(2026, 1, 1)));
    final task = DesktopTaskContext();
    var navigations = 0;
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        debugShowCheckedModeBanner: false,
        home: Scaffold(
            body: DesktopNewOrderWorkspace(
                database: db, task: task, onCreated: (_) => navigations++)))));
    await t.pumpAndSettle();
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await db.close();
    });
    await captureDesktopUi(t, 'new-order-layers');
    final hasPaste = find.text('Ctrl+V 粘贴图片').evaluate().isNotEmpty;
    final hasPicker = find.text('选择订单图片').evaluate().isNotEmpty;
    print('ORDER_IMAGE: paste=$hasPaste; picker=$hasPicker');
    expect(hasPaste, isTrue);
    expect(hasPicker, isFalse);
    final merchant = find.byKey(const ValueKey('new-order-merchant'));
    print(
        'MERCHANT_DROPDOWNS=${find.byType(DropdownMenu<String>).evaluate().length}');
    expect(find.byType(DropdownMenu<String>), findsOneWidget);
    expect(find.text('填写订单'), findsNothing);
    expect(find.text('产品明细'), findsOneWidget);
    final menu = t.widget<DropdownMenu<String>>(merchant);
    expect(menu.dropdownMenuEntries.any((e) => e.value == '历史商家'), true);
    await t.enterText(
        find.byKey(const ValueKey('new-order-number')), 'NEW-001');
    await t.enterText(
        find.descendant(of: merchant, matching: find.byType(TextField)),
        '历史商家');
    final productInput = find.descendant(
        of: find.byKey(const ValueKey('new-order-product')),
        matching: find.byType(TextField));
    await t.ensureVisible(productInput);
    await t.enterText(productInput, 'P001');
    await t.pumpAndSettle();
    await t.tap(find.text('P001 · 产品一').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('new-order-batch-row-$b')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('new-order-boxes')), '10');
    final keep = find.byKey(const ValueKey('new-order-continue'));
    await t.ensureVisible(keep);
    await t.tap(keep);
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'new-order-continue');
    final orders = await db.select(db.orders).get();
    expect(orders.length, 2);
    expect(orders.last.waybillNo, 'NEW-001');
    expect((await db.select(db.orderItems).get()).single.boxes, 10);
    expect(navigations, 0);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('new-order-number')))
            .controller!
            .text,
        'NEW-001');
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('new-order-boxes')))
            .controller!
            .text,
        '');
    await t.ensureVisible(find.byKey(ValueKey('new-order-batch-row-$b')));
    await t.tap(find.byKey(ValueKey('new-order-batch-row-$b')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('new-order-boxes')), '1000');
    await t.ensureVisible(keep);
    await t.tap(keep);
    await t.pumpAndSettle();
    expect((await db.select(db.orderItems).get()).single.boxes, 10);
    expect(find.textContaining('库存不足'), findsWidgets);
    await t.enterText(find.byKey(const ValueKey('new-order-boxes')), '5');
    final next = find.byKey(const ValueKey('new-order-save'));
    await t.ensureVisible(next);
    await t.tap(next);
    await t.pumpAndSettle();
    expect((await db.select(db.orderItems).get()).single.boxes, 15);
    expect((await db.select(db.orderItems).get()).single.batchId, b);
    expect((await db.select(db.orders).get()).length, 2);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('new-order-number')))
            .controller!
            .text,
        '');
    expect(task.drafts, isEmpty);
    expect(navigations, 0);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
