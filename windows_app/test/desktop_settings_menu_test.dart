// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  late AppDatabase db;
  late DesktopPreferences prefs;
  late DesktopWorkspaceCollection workspaces;
  late WindowsUpdateController updates;
  setUp(() async {
    debugDisableShadows = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final store = MemoryDesktopStore();
    prefs = await DesktopPreferences.load(store: store);
    workspaces = await DesktopWorkspaceCollection.load(store: store);
    updates = WindowsUpdateController(
        WindowsUpdateService(lineStore: store, jsonLoader: (_) async => []));
  });
  tearDown(() async {
    debugDisableShadows = true;
    updates.dispose();
    workspaces.dispose();
    prefs.dispose();
    await db.close();
  });
  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> mount(WidgetTester t, Size size, double scale,
      {bool dark = false, bool withUpdates = true}) async {
    await t.binding.setSurfaceSize(size);
    if (dark) await prefs.setAppearance(choice: DesktopThemeChoice.dark);
    await t.pumpWidget(captureUi(MaterialApp(
        theme: dark ? prefs.darkTheme : prefs.theme,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: DesktopShell(
            database: db,
            preferences: prefs,
            workspaces: workspaces,
            updateController: withUpdates ? updates : null,
            moduleBuilders: {
              for (final m in [
                'orders',
                'inventory',
                'calendar',
                'delivery',
                'qr',
                'base',
                'transfer',
                'ai'
              ])
                m: (_) => Text(m)
            },
            onPrepareImport: () async {},
            onImportCompleted: ({bool seedIfEmpty = false}) async {}))));
    await t.pumpAndSettle();
  }

  Future<void> captureMenu(WidgetTester t, String name) async {
    final previous = debugDisableShadows;
    try {
      debugDisableShadows = false;
      await t.pump();
      await captureDesktopUi(t, name);
    } finally {
      debugDisableShadows = previous;
      await t.pump();
    }
  }

  Future<void> close(WidgetTester t) async {
    debugDisableShadows = true;
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    await t.binding.setSurfaceSize(null);
  }

  for (final dark in [false, true]) {
    for (final width in [
      800.0,
      1024.0,
      1099.0,
      1100.0,
      1366.0,
      1440.0,
      1920.0
    ]) {
      testWidgets('update icon normal color at $width dark=$dark', (t) async {
        await mount(t, Size(width, 768), 1, dark: dark);
        final button = t.widget<IconButton>(key('desktop-check-update'));
        final icon = find.descendant(
            of: key('desktop-check-update'), matching: find.byType(Icon));
        expect(t.widget<Icon>(icon).icon, Icons.autorenew_rounded);
        expect(t.widget<Icon>(icon).size, 20);
        expect(button.onPressed, isNotNull);
        final colors =
            Theme.of(t.element(key('desktop-check-update'))).colorScheme;
        expect(IconTheme.of(t.element(icon)).color, colors.onSurfaceVariant);
        expect(button.style!.foregroundColor!.resolve({}),
            colors.onSurfaceVariant);
        expect(t.getSize(key('desktop-check-update')), const Size.square(48));
        if (width == 1440) {
          await captureMenu(t, dark ? 'update-icon-dark' : 'update-icon-light');
        }
        await t.tap(key('desktop-check-update'));
        await t.pumpAndSettle();
        expect(find.byType(WindowsUpdateDialog), findsOneWidget);
        expect(t.takeException(), isNull);
        print('UPDATE_ICON width=$width dark=$dark icon=autorenew_rounded '
            'foreground=onSurfaceVariant enabled=true opensUpdate=true');
        await close(t);
      });
    }
  }
  testWidgets(
      'update icon retains new-version badge and genuine disabled state',
      (t) async {
    updates.release = WindowsRelease(
        version: '99.0.0',
        notes: '更新说明',
        name: 'package.zip',
        size: 1,
        page: Uri.parse('https://example.invalid/release'),
        url: Uri.parse('https://example.invalid/package.zip'));
    await mount(t, const Size(1440, 768), 1);
    expect(t.widget<IconButton>(key('desktop-check-update')).tooltip, '发现新版本');
    final badge = find.descendant(
        of: key('desktop-check-update'), matching: find.byType(Badge));
    expect(t.widget<Badge>(badge).isLabelVisible, true);
    await close(t);
    await mount(t, const Size(1440, 768), 1, withUpdates: false);
    final button = t.widget<IconButton>(key('desktop-check-update'));
    expect(button.onPressed, isNull);
    expect(t.widget<Badge>(badge).isLabelVisible, false);
    final icon = find.descendant(
        of: key('desktop-check-update'), matching: find.byType(Icon));
    final colors = Theme.of(t.element(icon)).colorScheme;
    expect(IconTheme.of(t.element(icon)).color, isNot(colors.onSurfaceVariant));
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets(
      'settings transaction: three tools and three settings destinations',
      (t) async {
    await mount(t, const Size(1440, 768), 1);
    final tools = find.descendant(
        of: key('desktop-sidebar-tools'), matching: find.byType(IconButton));
    expect(tools, findsNWidgets(3));
    final search = t.getCenter(key('desktop-global-search'));
    final update = t.getCenter(key('desktop-check-update'));
    final settings = t.getCenter(key('desktop-settings'));
    expect(search.dx, lessThan(update.dx));
    expect(update.dx, lessThan(settings.dx));
    expect(search.dy, closeTo(settings.dy, 0.1));
    await t.tap(key('desktop-settings'));
    await t.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNWidgets(3));
    expect(find.text('主题'), findsOneWidget);
    expect(find.text('线路管理'), findsOneWidget);
    expect(find.text('关于作者'), findsOneWidget);
    expect(find.text('检查更新'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    await t.tap(key('desktop-settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('主题'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('清朗蓝'), findsOneWidget);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    await t.tap(key('desktop-settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('线路管理'));
    await t.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pumpAndSettle();
    expect(find.byType(WindowsUpdateLinesDialog), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tap(key('desktop-settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('关于作者'));
    await t.pumpAndSettle();
    expect(key('desktop-about-author'), findsOneWidget);
    expect(find.text('作者资料尚未配置'), findsNothing);
    expect(find.text('洁美管家 · 电脑版'), findsNothing);
    expect(find.textContaining('项目主页'), findsNothing);
    expect(find.textContaining('版本 4.'), findsNothing);
    expect(find.text('微信扫码联系作者'), findsOneWidget);
    expect((t.widget<Image>(find.byType(Image)).image as AssetImage).assetName,
        'WECHAT.png');
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    await t.tap(key('desktop-check-update'));
    await t.pumpAndSettle();
    expect(find.byType(WindowsUpdateDialog), findsOneWidget);
    expect(t.takeException(), isNull);
    print('SETTINGS tools=search/update/settings entries=theme/lines/author '
        'escape=true theme=true lines=true author=true update=true');
    await close(t);
  });

  for (final size in [
    const Size(800, 600),
    const Size(1024, 768),
    const Size(1366, 600),
    const Size(1440, 768),
    const Size(1920, 600)
  ]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('author WeChat only at $size/$scale', (t) async {
        await mount(t, size, scale);
        await t.tap(key('desktop-settings'));
        await t.pumpAndSettle();
        await t.tap(find.text('关于作者'));
        await t.pumpAndSettle();
        final dialog = key('desktop-about-author');
        expect(dialog, findsOneWidget);
        expect(find.text('微信扫码联系作者'), findsOneWidget);
        expect(find.text('作者资料尚未配置'), findsNothing);
        expect(find.text('洁美管家 · 电脑版'), findsNothing);
        expect(find.textContaining('项目主页'), findsNothing);
        expect(find.textContaining('版本 4.'), findsNothing);
        final qr = find.descendant(of: dialog, matching: find.byType(Image));
        final image = t.widget<Image>(qr);
        expect((image.image as AssetImage).assetName, 'WECHAT.png');
        expect(image.semanticLabel, '作者微信二维码');
        expect(image.fit, BoxFit.contain);
        final rect = t.getRect(qr);
        expect(rect.width, 220);
        expect(rect.height, 220);
        expect(rect.center.dx, closeTo(size.width / 2, 0.1));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));
        expect(rect.bottom, lessThanOrEqualTo(size.height));
        expect(t.takeException(), isNull);
        if (size.width == 1440 && scale == 1) {
          await captureMenu(t, 'author-wechat-only');
        }
        print('AUTHOR_WECHAT window=$size scale=$scale qr=$rect '
            'asset=WECHAT.png oldInfoRemoved=true');
        await t.tap(find.text('关闭'));
        await t.pumpAndSettle();
        expect(dialog, findsNothing);
        await close(t);
      });
    }
  }

  for (final size in [
    const Size(800, 600),
    const Size(1024, 768),
    const Size(1099, 600),
    const Size(1100, 768),
    const Size(1366, 600),
    const Size(1440, 768),
    const Size(1920, 600)
  ]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('settings bounded at $size scale $scale', (t) async {
        await mount(t, size, scale);
        final wide = size.width >= 1100;
        final search = t.getCenter(key('desktop-global-search'));
        final update = t.getCenter(key('desktop-check-update'));
        final settings = t.getCenter(key('desktop-settings'));
        if (wide) {
          expect(search.dx, lessThan(update.dx));
          expect(update.dx, lessThan(settings.dx));
        } else {
          expect(search.dy, lessThan(update.dy));
          expect(update.dy, lessThan(settings.dy));
        }
        final original =
            workspaces.active.layout.widgets.map((c) => c.toJson()).toList();
        await t.tap(key('desktop-settings'));
        await t.pumpAndSettle();
        final rect = t.getRect(find.byType(MenuItemButton).first);
        expect(rect.width, inInclusiveRange(180, 300));
        for (final item in ['主题', '线路管理', '关于作者']) {
          final r = t.getRect(find.text(item));
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(size.width));
          expect(r.bottom, lessThanOrEqualTo(size.height));
          expect(r.top, greaterThanOrEqualTo(0));
        }
        final anchor = t.getRect(key('desktop-settings'));
        expect(rect.left, lessThanOrEqualTo(anchor.right + 8));
        expect(rect.bottom, lessThanOrEqualTo(anchor.bottom + 8));
        if (size.width == 1440 && scale == 1) {
          await captureMenu(t, 'settings-light');
        }
        await t.tapAt(Offset(size.width - 20, 100));
        await t.pumpAndSettle();
        expect(find.byType(MenuItemButton), findsNothing);
        expect(workspaces.active.layout.widgets.map((c) => c.toJson()).toList(),
            original);
        expect(t.takeException(), isNull);
        print('SETTINGS_LAYOUT window=$size scale=$scale wide=$wide '
            'item=$rect anchor=$anchor outsideClose=true layoutPreserved=true');
        await close(t);
      });
    }
  }
  testWidgets('settings dark menu and keyboard navigation', (t) async {
    await mount(t, const Size(1440, 768), 1.5, dark: true);
    t.widget<IconButton>(key('desktop-settings')).focusNode!.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'desktop-settings-theme');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        isNot('desktop-settings-theme'));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        'desktop-settings-theme');
    await captureMenu(t, 'settings-dark');
    expect(find.byType(MenuItemButton), findsNWidgets(3));
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('清朗蓝'), findsOneWidget);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    await t.tap(key('desktop-settings'));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    expect(t.takeException(), isNull);
    await close(t);
  });
}
