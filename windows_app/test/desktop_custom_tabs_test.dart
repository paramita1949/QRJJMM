import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  setUpAll(() async {
    if (Platform.environment['TABS_CAPTURE'] == '1') {
      final chinese = FontLoader('Microsoft YaHei UI');
      chinese.addFont(File('C:/Windows/Fonts/msyh.ttc')
          .readAsBytes()
          .then(ByteData.sublistView));
      await chinese.load();
      final icons = FontLoader('MaterialIcons');
      icons.addFont(File(
              'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
          .readAsBytes()
          .then(ByteData.sublistView));
      await icons.load();
    }
  });
  test('new install one named workbench not fixed ABC', () async {
    final collection =
        await DesktopWorkspaceCollection.load(store: MemoryDesktopStore());
    expect(collection.entries.length, 1);
    expect(collection.active.title, '工作台');
    expect(collection.active.layout.preset, DesktopPreset.c);
    collection.dispose();
  });
  test('custom title stable id independent empty canvas and persisted names',
      () async {
    final store = MemoryDesktopStore();
    final c = await DesktopWorkspaceCollection.load(store: store);
    final original = c.active;
    original.layout.beginEdit();
    original.layout.remove('inventory');
    original.task.orderQuery = '历史';
    original.task.drafts['form'] = 'private';
    await c.create('订单复核', empty: true);
    final id = c.active.id;
    expect(c.active.layout.widgets, isEmpty);
    expect(c.active.task.drafts, isEmpty);
    expect(original.layout.dirty, true);
    expect(c.active.task.orderQuery, '');
    await c.rename(id, '发货复核');
    await c.reorder(id, -1);
    expect(c.entries.first.id, id);
    final loaded = await DesktopWorkspaceCollection.load(store: store);
    expect(loaded.activeId, id);
    expect(loaded.active.title, '发货复核');
    expect(loaded.active.layout.widgets, isEmpty);
    expect(
        loaded.entries
            .firstWhere((e) => e.id == original.id)
            .layout
            .widgets
            .any((e) => e.id == 'inventory'),
        true);
    loaded.dispose();
    c.dispose();
  });
  test('default blank and multiple custom names not enum-bound', () async {
    final c =
        await DesktopWorkspaceCollection.load(store: MemoryDesktopStore());
    await c.create('当天订单');
    final first = c.active;
    await c.create('当天订单');
    final second = c.active;
    expect(first.id, isNot(second.id));
    expect(first.title, second.title);
    expect(second.layout.widgets, isEmpty);
    expect(await c.close(first.id), true);
    expect(c.active.id, second.id);
    c.dispose();
  });
  test(
      'invalid and failed creation does not mutate list active or stored bytes',
      () async {
    final store = MemoryDesktopStore();
    final c = await DesktopWorkspaceCollection.load(store: store);
    await c.rename(c.activeId, '主台');
    final before = store.documents['workspaces'];
    final id = c.activeId;
    await expectLater(c.create('  '), throwsFormatException);
    await expectLater(c.create('x' * 25), throwsFormatException);
    store.failWrite = true;
    await expectLater(c.create('待复核'), throwsA(isA<FileSystemException>()));
    expect(c.entries.length, 1);
    expect(c.activeId, id);
    expect(store.documents['workspaces'], before);
    expect(c.saving, false);
    c.dispose();
  });
  testWidgets('create UI retains name on storage failure retry and cancel',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    final c = await DesktopWorkspaceCollection.load(store: store);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final capture = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
        key: capture,
        child: MaterialApp(
            home: DesktopShell(
                database: db,
                preferences: prefs,
                workspaces: c,
                onPrepareImport: () async {},
                onImportCompleted: ({bool seedIfEmpty = false}) async {}))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('desktop-add-workspace')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '创建'));
    await t.pumpAndSettle();
    expect(find.text('请填写名称'), findsOneWidget);
    await t.enterText(
        find.byKey(const ValueKey('desktop-workspace-name')), '仓库盘点');
    expect(find.byType(CheckboxListTile), findsNothing);
    await t.pumpAndSettle();
    store.failWrite = true;
    await t.tap(find.widgetWithText(FilledButton, '创建'));
    await t.pumpAndSettle();
    expect(find.textContaining('创建失败'), findsOneWidget);
    expect(c.entries.length, 1);
    final field = find.descendant(
        of: find.byKey(const ValueKey('desktop-workspace-name')),
        matching: find.byType(EditableText));
    expect(t.widget<EditableText>(field).controller.text, '仓库盘点');
    store.failWrite = false;
    await t.tap(find.widgetWithText(FilledButton, '创建'));
    await t.pumpAndSettle();
    expect(c.active.title, '仓库盘点');
    expect(c.active.layout.widgets, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    await t.tap(find.byKey(const ValueKey('desktop-add-workspace')));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('desktop-workspace-name')), '不创建');
    await t.tap(find.widgetWithText(TextButton, '取消'));
    await t.pumpAndSettle();
    expect(c.entries.length, 2);
    if (Platform.environment['TABS_CAPTURE'] == '1') {
      await t.runAsync(() async {
        final boundary =
            capture.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
                '../artifacts/windows-preparation-20261217-235247/windows-product/console-s1/custom-tabs/custom-tabs-fixture.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    c.dispose();
    prefs.dispose();
    await db.close();
  });
}
