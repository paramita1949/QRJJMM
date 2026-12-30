// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_calendar.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_ui_capture.dart';

class DelayedStore extends MemoryDesktopStore {
  final loaded = Completer<String?>();
  final release = Completer<void>();
  final writes = <String>[];
  @override
  Future<String?> read(String name) => loaded.future;
  @override
  Future<void> write(String name, String json) async {
    writes.add(json);
    await release.future;
    await super.write(name, json);
  }
}

void main() {
  setUpAll(loadCaptureFonts);
  late AppDatabase db;
  late int order;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    (order, _) = await fixture.seed(db);
  });
  tearDown(() => db.close());
  Future<void> mount(WidgetTester t, DesktopPreferenceStore store,
      {double width = 1920, double scale = 1}) async {
    t.view.physicalSize = Size(width, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final task = DesktopTaskContext()
      ..calendarDateRange =
          DateTimeRange(start: DateTime(2026, 6, 4), end: DateTime(2026, 6, 4))
      ..calendarSelectedOrderId = order;
    await t.pumpWidget(captureUi(MaterialApp(
      theme: desktopCaptureTheme,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: Scaffold(
          body: DesktopOutboundCalendar(
              database: db,
              task: task,
              preferenceStore: store,
              onOpenOrder: (_) {},
              onOpenBatch: (_) {})),
    )));
    await t.pumpAndSettle();
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
    }
  }

  final panel = fixture.key('calendar-floating-panel');
  Rect saved(DesktopPreferenceStore store, String text) {
    final data = jsonDecode(text) as Map<String, dynamic>;
    return Rect.fromLTWH(
        (data['left'] as num).toDouble(),
        (data['top'] as num).toDouble(),
        (data['width'] as num).toDouble(),
        (data['height'] as num).toDouble());
  }

  testWidgets('disk move and resize survive fresh page task and file reader',
      (t) async {
    final root = (await t
        .runAsync(() => Directory.systemTemp.createTemp('calendar-panel-')))!;
    addTearDown(() => root.delete(recursive: true));
    var store = FileDesktopPreferenceStore(directory: () async => root);
    await mount(t, store);
    await t.drag(fixture.key('calendar-panel-drag'), const Offset(-180, 0));
    await t.pumpAndSettle();
    await t.drag(
        fixture.key('calendar-panel-resize-right'), const Offset(-80, 0));
    await t.pumpAndSettle();
    final moved = t.getRect(panel);
    String? text;
    for (var i = 0; i < 40; i++) {
      // Return to the tester zone between queued file completions.
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
      text = await t.runAsync<String?>(() async {
        try {
          return await store.read('calendar_panel');
        } on FileSystemException {
          // Windows can temporarily lock an atomic rename; retry actual bytes.
          return null;
        }
      });
      if (text != null && (jsonDecode(text) as Map)['width'] == moved.width) {
        break;
      }
    }
    expect(text, isNotNull);
    expect(saved(store, text!).width, moved.width);
    await fixture.close(t);
    store = FileDesktopPreferenceStore(directory: () async => root);
    await mount(t, store);
    expect(t.getRect(panel), moved);
    print(
        'DISK_RESTART panel=$moved persistedWidth=${saved(store, text).width} freshTask=true freshReader=true');
    await captureDesktopUi(t, 'calendar-persisted-position');
    await fixture.close(t);
  });
  testWidgets('late read does not overwrite drag and queued writes keep latest',
      (t) async {
    final store = DelayedStore();
    await mount(t, store);
    final gesture =
        await t.startGesture(t.getCenter(fixture.key('calendar-panel-drag')));
    await gesture.moveBy(const Offset(-100, 0));
    await t.pump();
    expect(store.writes, isEmpty);
    await gesture.up();
    await t.pumpAndSettle();
    expect(store.writes.length, 1);
    await t.drag(fixture.key('calendar-panel-drag'), const Offset(-80, 0));
    await t.pumpAndSettle();
    final latest = t.getRect(panel);
    store.loaded.complete(
        jsonEncode({'left': 12, 'top': 12, 'width': 560, 'height': 400}));
    store.release.complete();
    await t.pumpAndSettle();
    expect(t.getRect(panel), latest);
    expect(store.writes.length, 2);
    expect(store.documents['calendar_panel'], store.writes.last);
    print(
        'QUEUED writes=2 noPointerWrites=true lateReadIgnored=true latest=$latest');
    await fixture.close(t);
  });
  for (final text in [
    '{broken',
    '[]',
    '{"width":-1}',
    '{"left":"bad","top":12,"width":820,"height":628}'
  ]) {
    testWidgets('invalid preferences safely fall back: $text', (t) async {
      final store = MemoryDesktopStore()..documents['calendar_panel'] = text;
      await mount(t, store);
      expect(t.getSize(panel).width, 820);
      expect(t.takeException(), isNull);
      await fixture.close(t);
    });
  }
  testWidgets('failed save is visible and a later gesture retries', (t) async {
    final store = MemoryDesktopStore()..failWrite = true;
    await mount(t, store);
    await t.drag(fixture.key('calendar-panel-drag'), const Offset(-100, 0));
    await t.pumpAndSettle();
    expect(find.text('关联面板位置保存失败，请重新移动后重试'), findsOneWidget);
    store.failWrite = false;
    await t.drag(fixture.key('calendar-panel-drag'), const Offset(40, 0));
    await t.pumpAndSettle();
    expect(find.text('关联面板位置保存失败，请重新移动后重试'), findsNothing);
    expect(store.documents['calendar_panel'], isNotNull);
    expect(t.takeException(), isNull);
    await fixture.close(t);
  });
  for (final width in [800.0, 1024.0, 1099.0, 1100.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('restored bounds $width / $scale preserve stored geometry',
          (t) async {
        final store = MemoryDesktopStore()
          ..documents['calendar_panel'] =
              jsonEncode({'left': 540, 'top': 12, 'width': 740, 'height': 628});
        final original = store.documents['calendar_panel'];
        await mount(t, store, width: width, scale: scale);
        final rect = t.getRect(panel);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(768));
        expect(store.documents['calendar_panel'], original);
        expect(t.takeException(), isNull);
        print(
            'RESTORED_BOUNDS window=$width scale=$scale panel=$rect storedUnchanged=true');
        await fixture.close(t);
      });
    }
  }
}
