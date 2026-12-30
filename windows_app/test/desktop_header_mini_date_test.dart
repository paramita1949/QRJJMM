// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_header_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets(
            'header mini date anchored draft save $width/$height/$scale',
            (t) async {
          await t.binding.setSurfaceSize(Size(width, height));
          addTearDown(() => t.binding.setSurfaceSize(null));
          t.view.physicalSize = Size(width, height);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);
          final dao = OrderDao(db);
          final id = await dao.createOrder(
              waybillNo: '1711116',
              merchantName: '杜超日化',
              orderDate: DateTime(2026, 7, 21));
          final order = (await dao.orderDetail(id)).order;
          final task = DesktopTaskContext();
          var saved = 0;
          Widget app() => captureUi(MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: desktopCaptureTheme,
              builder: (c, child) => MediaQuery(
                  data: MediaQuery.of(c)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: Align(
                      alignment: Alignment.topRight,
                      child: SizedBox(
                          width: 520,
                          child: SingleChildScrollView(
                              child: DesktopOrderHeaderEditor(
                                  database: db,
                                  order: order,
                                  task: task,
                                  onSaved: () => saved++,
                                  onCancel: () {})))))));
          final field = find.byKey(const ValueKey('desktop-header-date'));
          final icon = find.byKey(const ValueKey('desktop-header-date-picker'));
          final popup = find.byKey(const ValueKey('desktop-single-date-popup'));
          await t.pumpWidget(app());
          await t.pumpAndSettle();
          expect(t.widget<TextField>(field).controller!.text, '2026-07-21');
          Future<void> open() async {
            await t.ensureVisible(icon);
            await t.tap(icon);
            await t.pumpAndSettle();
          }

          await open();
          expect(popup, findsOneWidget);
          expect(find.byType(DatePickerDialog), findsNothing);
          expect(find.text('开始日期'), findsNothing);
          expect(find.text('结束日期'), findsNothing);
          final a = t.getRect(field), r = t.getRect(popup);
          expect(r.left, closeTo(a.left, 1));
          expect(r.top - a.bottom, inInclusiveRange(0, 12));
          expect(r.width, lessThanOrEqualTo(368));
          expect(r.right, lessThanOrEqualTo(width));
          expect(r.bottom, lessThanOrEqualTo(height));
          expect(
              t
                  .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
                  .initialDate,
              DateTime(2026, 7, 21));
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect(t.widget<TextField>(field).controller!.text, '2026-07-21');
          await t.enterText(field, '2027-01-03');
          await t.pumpAndSettle();
          expect(
              t
                  .widget<EditableText>(find.descendant(
                      of: field, matching: find.byType(EditableText)))
                  .focusNode
                  .hasFocus,
              isTrue,
              reason: 'manual typing must retain keyboard focus');
          await open();
          expect(
              t
                  .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
                  .initialDate,
              DateTime(2027, 1, 3));
          await t.tapAt(const Offset(1, 1));
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect(t.widget<TextField>(field).controller!.text, '2027-01-03');
          await open();
          if (width == 1440 && height == 768 && scale == 1) {
            await captureDesktopUi(t, 'header-mini-date');
          }
          await t.tap(find
              .descendant(
                  of: find.byType(CalendarDatePicker),
                  matching: find.text('17'))
              .hitTestable());
          await t.pumpAndSettle();
          expect(popup, findsNothing);
          expect(t.widget<TextField>(field).controller!.text, '2027-01-17');
          expect(
              (task.drafts['order-header-$id'] as Map)['date'], '2027-01-17');
          expect((await dao.orderDetail(id)).order.orderDate,
              DateTime(2026, 7, 21));
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          await t.pumpWidget(app());
          await t.pumpAndSettle();
          expect(t.widget<TextField>(field).controller!.text, '2027-01-17');
          final save = find.widgetWithText(FilledButton, '保存');
          await t.ensureVisible(save);
          await t.tap(save);
          await t.pumpAndSettle();
          final result = (await dao.orderDetail(id)).order;
          expect(result.orderDate, DateTime(2027, 1, 17));
          expect(result.waybillNo, '1711116');
          expect(result.merchantName, '杜超日化');
          expect(result.status, order.status);
          expect(result.isUrgent, order.isUrgent);
          expect(saved, 1);
          expect(task.drafts, isEmpty);
          expect(await db.select(db.stockMovements).get(), isEmpty);
          expect(t.takeException(), isNull);
          print([
            'HEADER_DATE',
            width,
            height,
            scale,
            'field',
            a,
            'popup',
            r,
            'manual+calendar draft-save2027-01-17'
          ]);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        });
      }
    }
  }
  testWidgets('invalid manual date stays editable and calendar repairs it',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = OrderDao(db);
    final id = await dao.createOrder(
        waybillNo: 'INVALID',
        merchantName: '门店',
        orderDate: DateTime(2026, 7, 21));
    final order = (await dao.orderDetail(id)).order;
    var saved = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 520,
                child: DesktopOrderHeaderEditor(
                    database: db,
                    order: order,
                    onSaved: () => saved++,
                    onCancel: () {})))));
    await t.pumpAndSettle();
    final field = find.byKey(const ValueKey('desktop-header-date'));
    await t.enterText(field, '2026-02-31');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    expect(saved, 0);
    expect(find.text('填写运单号、商家和有效运单日期'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('desktop-header-date-picker')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('今天'));
    await t.tap(find.text('今天'));
    await t.pumpAndSettle();
    final now = DateTime.now();
    final expected = DateTime(now.year, now.month, now.day);
    await t.tap(find.widgetWithText(FilledButton, '保存'));
    await t.pumpAndSettle();
    expect((await dao.orderDetail(id)).order.orderDate, expected);
    expect(saved, 1);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
