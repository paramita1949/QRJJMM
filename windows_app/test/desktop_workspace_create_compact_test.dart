// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  test('create defaults blank, retains explicit template and independent clone',
      () async {
    final store = MemoryDesktopStore();
    final c = await DesktopWorkspaceCollection.load(store: store);
    final source = c.active;
    final saved = jsonEncode(source.layout.savedDocument);
    source.task.drafts['order'] = 'private';
    await c.create(' 空白工作台 ');
    final blank = c.active;
    expect(blank.title, '空白工作台');
    expect(blank.layout.widgets, isEmpty);
    expect(blank.task.drafts, isEmpty);
    expect(jsonEncode(source.layout.savedDocument), saved);
    await c.create('明确模板', empty: false);
    expect(c.active.layout.widgets, isNotEmpty);
    await c.clone(source.id);
    expect(c.active.layout.widgets, isNotEmpty);
    expect(c.active.task.drafts, isEmpty);
    final loaded = await DesktopWorkspaceCollection.load(store: store);
    expect(loaded.entries.firstWhere((e) => e.id == blank.id).layout.widgets,
        isEmpty);
    expect(loaded.entries.firstWhere((e) => e.id == source.id).layout.widgets,
        isNotEmpty);
    expect(store.documents['workspaces'], isNot(contains('private')));
    loaded.dispose();
    c.dispose();
    print(
        'CREATE_DEFAULT blank=true explicitTemplateAndCloneRetained=true savedOriginalLayoutUnchanged=true privateDraftNotCopied=true');
  });
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets(
            'compact create defaults blank preserves failure draft $width/$height/$scale',
            (t) async {
          t.view.physicalSize = Size(width, height);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          await t.binding.setSurfaceSize(Size(width, height));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          final store = MemoryDesktopStore();
          final prefs = await DesktopPreferences.load(store: store);
          final c = await DesktopWorkspaceCollection.load(store: store);
          final source = c.active;
          final saved = jsonEncode(source.layout.savedDocument);
          source.task.drafts['draft'] = 'retain';
          final count = c.entries.length;
          try {
            await t.pumpWidget(captureUi(MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: desktopCaptureTheme,
                builder: (ctx, child) => MediaQuery(
                    data: MediaQuery.of(ctx)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!),
                home: DesktopShell(
                    database: db,
                    preferences: prefs,
                    workspaces: c,
                    moduleBuilders: {'home': (_) => const SizedBox.shrink()},
                    onPrepareImport: () async {},
                    onImportCompleted: (
                        {bool seedIfEmpty = false}) async {}))));
            await t.pumpAndSettle();
            final add = find.byKey(const ValueKey('desktop-add-workspace'));
            await t.tap(add);
            await t.pumpAndSettle();
            final dialog = find.byType(AlertDialog);
            expect(find.byType(CheckboxListTile), findsNothing);
            expect(find.byType(Checkbox), findsNothing);
            expect(find.text('从空白画布开始'), findsNothing);
            expect(find.textContaining('不勾选'), findsNothing);
            expect(find.text('0/24'), findsNothing);
            expect(find.byType(TextFormField), findsOneWidget);
            final box = t.getRect(find
                .descendant(of: dialog, matching: find.byType(Material))
                .first);
            expect(box.width, lessThanOrEqualTo(420));
            expect(box.height, lessThan(330));
            expect(box.left, greaterThanOrEqualTo(0));
            expect(box.right, lessThanOrEqualTo(width));
            expect(box.top, greaterThanOrEqualTo(0));
            expect(box.bottom, lessThanOrEqualTo(height));
            final name = find.byKey(const ValueKey('desktop-workspace-name'));
            final field = t.widget<TextField>(
                find.descendant(of: name, matching: find.byType(TextField)));
            expect(field.decoration!.labelText, '名称');
            expect(field.decoration!.hintText, isNull);
            if (width == 1366 && height == 768 && scale == 1) {
              await captureDesktopUi(t, 'workspace-create-compact');
            }
            await t.tap(find.widgetWithText(FilledButton, '创建'));
            await t.pumpAndSettle();
            expect(find.text('请填写名称'), findsOneWidget);
            expect(c.entries.length, count);
            await t.enterText(name, '订单复核');
            await t.pumpAndSettle();
            store.failWrite = true;
            await t.tap(find.widgetWithText(FilledButton, '创建'));
            await t.pumpAndSettle();
            expect(find.textContaining('创建失败'), findsOneWidget);
            expect(c.entries.length, count);
            expect(
                t
                    .widget<EditableText>(find.descendant(
                        of: name, matching: find.byType(EditableText)))
                    .controller
                    .text,
                '订单复核');
            store.failWrite = false;
            await t.tap(find.widgetWithText(FilledButton, '创建'));
            await t.pumpAndSettle();
            expect(dialog, findsNothing);
            expect(c.entries.length, count + 1);
            expect(c.active.title, '订单复核');
            expect(c.active.layout.widgets, isEmpty);
            expect(c.active.task.drafts, isEmpty);
            expect(source.task.drafts['draft'], 'retain');
            expect(jsonEncode(source.layout.savedDocument), saved);
            final loaded = await DesktopWorkspaceCollection.load(store: store);
            expect(loaded.active.title, '订单复核');
            expect(loaded.active.layout.widgets, isEmpty);
            loaded.dispose();
            await t.tap(add);
            await t.pumpAndSettle();
            await t.enterText(name, '取消的名称');
            await t.tap(find.widgetWithText(TextButton, '取消'));
            await t.pumpAndSettle();
            expect(c.entries.length, count + 1);
            expect(await db.select(db.orders).get(), isEmpty);
            expect(t.takeException(), isNull);
            print(
                'WORKSPACE_CREATE $width/$height/$scale dialog=$box onlyNameAnd2Actions noCheckboxHintCounter; blankSavedReloaded=true validationFailureRetryCancel=true originalLayoutAndDraftRetained dataUnchanged');
          } finally {
            await t.pumpWidget(const SizedBox.shrink());
            await t.pumpAndSettle();
            c.dispose();
            prefs.dispose();
            await db.close();
          }
        });
      }
    }
  }
}
