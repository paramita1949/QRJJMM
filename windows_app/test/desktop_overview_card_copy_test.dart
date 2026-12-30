// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/drift.dart' hide Column, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_widgets.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  setUpAll(() async {
    for (final font in [
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      (
        'MaterialIcons',
        'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
      ),
    ]) {
      await (FontLoader(font.$1)
            ..addFont(File(font.$2).readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });
  for (final scale in [1.0, 1.5]) {
    testWidgets('metric cards show only quantities at text scale $scale',
        (t) async {
      t.view.physicalSize = const Size(2048, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final workspace =
          await DesktopWorkspace.load(store: MemoryDesktopStore());
      addTearDown(workspace.dispose);
      addTearDown(db.close);
      final day = DateTime(2026, 8, 18);
      final range = DateTimeRange(
          start: scale == 1 ? day : DateTime(2026, 8, 17), end: day);
      final task = DesktopTaskContext()..overviewDateRange = range;
      await t.runAsync(() async {
        for (final (index, status) in OrderStatus.values.indexed) {
          await db.into(db.orders).insert(OrdersCompanion.insert(
              waybillNo: 'day-$index',
              merchantName: '测试客户',
              orderDate: day,
              createdAt: Value(day),
              status: Value(status)));
        }
        for (final status in [OrderStatus.pending, OrderStatus.picked]) {
          await db.into(db.orders).insert(OrdersCompanion.insert(
              waybillNo: 'old-${status.index}',
              merchantName: '测试客户',
              orderDate: DateTime(2025, 1, 1),
              createdAt: Value(DateTime(2025, 1, 1)),
              status: Value(status)));
        }
      });
      String? opened;
      final boundary = GlobalKey();
      await t.pumpWidget(MaterialApp(
          theme: ThemeData(fontFamily: 'Microsoft YaHei UI'),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: Scaffold(
              body: RepaintBoundary(
                  key: boundary,
                  child: DesktopDashboard(
                      database: db,
                      workspace: workspace,
                      taskContext: task,
                      onNewOrder: () {},
                      onOpenModule: (module) => opened = module)))));
      Future<void> settle() async {
        for (var i = 0; i < 3; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)));
          await t.pumpAndSettle();
        }
      }

      await settle();
      const expected = {
        'inventory': '0 件',
        'pending-orders': '2 单',
        'picked-orders': '2 单',
        'new-orders': '3 单',
        'done-orders': '1 单',
      };
      final actual = <String, List<String?>>{};
      for (final type in expected.keys) {
        final card = find.byKey(ValueKey('canvas-card-$type'));
        expect(
            find.descendant(
                of: card, matching: find.text(desktopWidgetTitles[type]!)),
            findsOneWidget);
        final metric = find.byKey(ValueKey('desktop-overview-value-$type'));
        final body =
            find.ancestor(of: metric, matching: find.byType(InkWell)).first;
        actual[type] = t
            .widgetList<Text>(
                find.descendant(of: body, matching: find.byType(Text)))
            .map((text) => text.data)
            .toList();
        print('CARD_COPY scale=$scale type=$type texts=${actual[type]}');
      }
      final output = Platform.environment['QRSCAN_COPY_EVIDENCE'];
      if (output != null) {
        await t.runAsync(() async {
          final rendered = boundary.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
          final picture = await rendered.toImage();
          final png = await picture.toByteData(format: ui.ImageByteFormat.png);
          final file = File('$output/cards-$scale.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(png!.buffer.asUint8List());
          picture.dispose();
        });
      }
      expect(actual, expected.map((key, value) => MapEntry(key, [value])));
      expect(
          t
              .widget<DesktopDateControl>(find.byType(DesktopDateControl).first)
              .value,
          range);
      for (final type in expected.keys) {
        task.dateRange = range;
        await t.tap(find.byKey(ValueKey('desktop-overview-value-$type')));
        await settle();
        final allDates = type == 'pending-orders' || type == 'picked-orders';
        expect(task.overviewDateRange, range);
        expect(task.dateRange, range);
        expect(opened, type == 'inventory' ? 'inventory' : 'order-list');
        if (type != 'inventory') {
          expect(
              task.orderStatus,
              switch (type) {
                'pending-orders' => 0,
                'picked-orders' => 1,
                'done-orders' => 2,
                _ => null,
              });
        }
        print('CARD_LINK type=$type allDates=$allDates module=$opened');
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    });
  }
}
