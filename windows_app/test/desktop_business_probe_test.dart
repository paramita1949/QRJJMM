import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/desktop/desktop_dates.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  testWidgets('desktop business interactions matching input', (t) async {
    t.view.physicalSize = const Size(1440, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    final prefs = await DesktopPreferences.load(store: store);
    await t.pumpWidget(MaterialApp(
        home: DesktopShell(
            database: db,
            preferences: prefs,
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {})));
    await t.pumpAndSettle();
    final compact =
        t.widget(find.byKey(const ValueKey('desktop-edit-components')))
            is IconButton;
    await t.tap(find.byKey(const ValueKey('desktop-nav-orders')));
    await t.pumpAndSettle();
    expect(find.text('今日出货'),findsOneWidget);
    await t.pumpAndSettle();
    final dates = find.byType(DesktopDatePanel).evaluate().isNotEmpty;
    await t.tap(find.byKey(const ValueKey('desktop-nav-calendar')));
    await t.pumpAndSettle();
    final native = find
        .byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'OutboundCalendarScreen')
        .evaluate()
        .isEmpty;
    final timePanel = find
        .byKey(const ValueKey('desktop-calendar-time'))
        .evaluate()
        .isNotEmpty;
    // ignore: avoid_print
    print(
        'BUSINESS_PROBE compact=$compact dates=$dates nativeCalendar=$native timePanel=$timePanel');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    prefs.dispose();
    await db.close();
    expect(compact, true);
    expect(dates, true);
    expect(native, true);
    expect(timePanel, true);
  });
}
