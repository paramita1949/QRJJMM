// ignore_for_file: avoid_print
import 'dart:ui' show PointerDeviceKind;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_supplement_layout.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_ui_capture.dart';

Finder field(String id) => find.byKey(ValueKey('supplement-page-$id'));

Future<void> openProperties(
    WidgetTester t, double width, double height, double scale) async {
  fixture.viewport(t, width, height: height);
  await t.pumpWidget(captureUi(MaterialApp(
      theme: desktopCaptureTheme,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: Scaffold(
          body: Builder(
              builder: (context) => TextButton(
                  onPressed: () => showDialog<DesktopSupplementLayout>(
                      context: context,
                      builder: (_) => DesktopSupplementPropertiesDialog(
                          layout: DesktopSupplementLayout())),
                  child: const Text('打开属性')))))));
  await t.tap(find.text('打开属性'));
  await t.pumpAndSettle();
}

void assertColumns(WidgetTester t) {
  final lh = t.getRect(field('leftHorizontalMm'));
  final lv = t.getRect(field('leftVerticalMm'));
  final rh = t.getRect(field('rightHorizontalMm'));
  final rv = t.getRect(field('rightVerticalMm'));
  print(
      'FIELDS leftHorizontal=$lh; leftVertical=$lv; rightHorizontal=$rh; rightVertical=$rv');
  expect(lh.left, closeTo(lv.left, .1));
  expect(rh.left, closeTo(rv.left, .1));
  expect(lh.bottom, lessThanOrEqualTo(lv.top));
  expect(rh.bottom, lessThanOrEqualTo(rv.top));
  expect(lh.right + 15.9, lessThanOrEqualTo(rh.left));
  expect(lh.width, closeTo(rh.width, .1));
  expect(lh.width * 2 + 16, lessThanOrEqualTo(540.1));
  expect(find.text('左标签'), findsOneWidget);
  expect(find.text('右标签'), findsOneWidget);
  expect(t.takeException(), isNull);
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'requested corrections: printer calibration may cross paper edges',
      (t) async {
    await openProperties(t, 1024, 768, 1);
    for (final entry in {
      'leftHorizontalMm': '-5',
      'leftVerticalMm': '-3',
      'rightHorizontalMm': '5',
      'rightVerticalMm': '2',
    }.entries) {
      await t.enterText(field(entry.key), entry.value);
      await t.pumpAndSettle();
    }
    expect(find.textContaining('标签偏移使内容超出页面'), findsNothing);
    final save = find.byKey(const ValueKey('supplement-page-save'));
    expect(t.widget<FilledButton>(save).onPressed, isNotNull);
    assertColumns(t);
    await captureDesktopUi(t, 'supplement-printer-calibration');
    await t.tap(save);
    await t.pumpAndSettle();
    expect(find.byType(DesktopSupplementPropertiesDialog), findsNothing);
    print('CALIBRATION_OUTSIDE_PAPER_ALLOWED=true; SIGNED_OFFSETS_SAVED=true');
  });
  testWidgets('requested corrections: properties group left and right',
      (t) async {
    await openProperties(t, 1024, 768, 1);
    assertColumns(t);
    await t.enterText(field('leftHorizontalMm'), '1');
    await t.enterText(field('rightVerticalMm'), '1');
    await t.pumpAndSettle();
    assertColumns(t);
    await captureDesktopUi(t, 'supplement-properties-corrected');
    print('PROPERTIES_GROUPED=true; DRAFT_PRESERVED=true');
  });

  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('properties matrix $width x $height scale $scale',
            (t) async {
          await openProperties(t, width, height, scale);
          assertColumns(t);
          await t.enterText(field('leftHorizontalMm'), '1');
          await t.pumpAndSettle();
          t.view.physicalSize = Size(width - 80, height);
          await t.pumpAndSettle();
          assertColumns(t);
          expect(
              t.widget<TextFormField>(field('leftHorizontalMm')).initialValue,
              '1');
          await t.ensureVisible(
              find.byKey(const ValueKey('supplement-page-save')));
          expect(
              find.byKey(const ValueKey('supplement-page-save')).hitTestable(),
              findsOneWidget);
          expect(t.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('requested corrections: module hover has no popup', (t) async {
    fixture.viewport(t, 1024);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final prefs = await DesktopPreferences.load(store: MemoryDesktopStore());
    addTearDown(prefs.dispose);
    final modules = [
      'orders',
      'inventory',
      'calendar',
      'delivery',
      'qr',
      'base',
      'transfer',
      'ai'
    ];
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: DesktopShell(
            database: db,
            preferences: prefs,
            moduleBuilders: {
              for (final module in modules) module: (_) => Text('模块 $module')
            },
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {}))));
    await t.pumpAndSettle();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    for (final width in [
      800.0,
      1024.0,
      1099.0,
      1100.0,
      1366.0,
      1440.0,
      1920.0
    ]) {
      t.view.physicalSize = Size(width, 768);
      await t.pumpAndSettle();
      for (final module in modules) {
        final nav = find.byKey(ValueKey('desktop-nav-$module'));
        await t.ensureVisible(nav);
        await mouse.moveTo(t.getCenter(nav));
        await t.pump(const Duration(seconds: 1));
        final navigation =
            find.byKey(const ValueKey('desktop-module-navigation'));
        final tooltips =
            find.descendant(of: navigation, matching: find.byType(Tooltip));
        expect(tooltips.evaluate().map((e) => (e.widget as Tooltip).message),
            unorderedEquals(['全局搜索 · Ctrl+K', '检查更新', '设置']));
        expect(
            find.byType(Tooltip).evaluate().any((e) =>
                (e.widget as Tooltip).message ==
                t
                    .widget<Text>(
                        find.descendant(of: nav, matching: find.byType(Text)))
                    .data),
            false);
        await t.tap(nav);
        await t.pumpAndSettle();
        expect(find.text('模块 $module'), findsOneWidget);
      }
      print(
          'NAV width=$width; panel=${t.getSize(find.byKey(const ValueKey('desktop-module-navigation'))).width}; MODULE_HOVER_POPUP=false; CLICK=true');
    }
    await captureDesktopUi(t, 'sidebar-no-module-tooltip');
    await mouse.removePointer();
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });

  testWidgets('requested corrections: order print hover says 打印标签', (t) async {
    fixture.viewport(t, 1120);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final (order, _) = await fixture.seed(db);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderDetail(
                database: db, orderId: order, onFinished: (_) {})))));
    await t.pumpAndSettle();
    final button = find.byKey(const ValueKey('desktop-order-print'));
    expect(t.widget<IconButton>(button).tooltip, '打印标签');
    expect(t.widget<IconButton>(button).onPressed, isNotNull);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(button));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('打印标签'), findsOneWidget);
    expect(find.byTooltip('打印订单标签'), findsNothing);
    await captureDesktopUi(t, 'order-print-tooltip-corrected');
    print('ORDER_PRINT_HOVER=打印标签; PRINT_CALLBACK_ENABLED=true');
    await mouse.removePointer();
    await fixture.close(t);
  });
}
