// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/features/orders/order_list_screen.dart';
import 'package:qrscan_flutter/features/orders/order_edit_screen.dart';
import 'package:qrscan_flutter/shared/search/search_preference_store.dart';
import 'package:qrscan_flutter/shared/theme/app_theme.dart';

class _Preferences implements SearchPreferenceStore {
  @override
  Future<String?> loadOrderSearchMode() async => null;
  @override
  Future<List<SearchRecordPreference>> loadOrderSearchRecords() async => [];
  @override
  Future<String?> loadOutboundSearchType() async => null;
  @override
  Future<void> saveOrderSearchMode(String value) async {}
  @override
  Future<void> saveOrderSearchRecords(
      List<SearchRecordPreference> value) async {}
  @override
  Future<void> saveOutboundSearchType(String value) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final screenshotDir = Platform.environment['QRSCAN_HEADER_SCREENSHOTS'];
  final fontPath = Platform.environment['QRSCAN_HEADER_FONT'];
  setUpAll(() async {
    if (fontPath != null) {
      final bytes = File(fontPath).readAsBytesSync();
      for (final family in ['HeaderChinese', 'Roboto', 'Ahem']) {
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
      await (FontLoader('MaterialIcons')
            ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
          .load();
    }
  });

  for (final width in [320.0, 360.0, 390.0, 600.0]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('integrated order header width=$width scale=$scale',
          (t) async {
        t.view.physicalSize = Size(width, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        if (screenshotDir != null) {
          await OrderDao(db).createOrder(
              waybillNo: '1699760',
              merchantName: '杰煌百货',
              orderDate: DateTime.now());
          await OrderDao(db).createOrder(
              waybillNo: '1699762',
              merchantName: '图源日用',
              orderDate: DateTime.now());
        }
        final beforeOrders = await db.select(db.orders).get();
        final theme = fontPath == null
            ? AppTheme.light()
            : AppTheme.light().copyWith(
                textTheme: AppTheme.light()
                    .textTheme
                    .apply(fontFamily: 'HeaderChinese'));
        await t.pumpWidget(MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          locale: const Locale('zh', 'CN'),
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child:
                RepaintBoundary(key: const Key('captureHeader'), child: child),
          ),
          home: OrderListScreen(
              database: db,
              dateRange: width == 390
                  ? DateTimeRange(
                      start: DateTime(2020, 1, 1), end: DateTime(2026, 12, 27))
                  : null,
              searchPreferenceStore: _Preferences()),
        ));
        await t.pumpAndSettle();
        final title = find.text('订单信息');
        final search = find.byKey(const Key('orderSearchButton'));
        final create = find.byKey(const Key('newWaybillTopButton'));
        final date = find.byTooltip('日期筛选');
        final titleRect = t.getRect(title);
        final createRect = t.getRect(create);
        final searchRect = t.getRect(search);
        final dateRect = t.getRect(date);
        // The primary action always stays beside the title, never below it.
        expect(createRect.center.dy, closeTo(titleRect.center.dy, 1));
        expect(titleRect.right, lessThanOrEqualTo(createRect.left));
        expect(dateRect.center.dy, closeTo(searchRect.center.dy, 1));
        expect(searchRect.right + 8, lessThanOrEqualTo(dateRect.left + 0.1));
        for (final button in [searchRect, dateRect, createRect]) {
          expect(button.width, greaterThanOrEqualTo(44));
          expect(button.height, greaterThanOrEqualTo(44));
          expect(button.left, greaterThanOrEqualTo(18));
          expect(button.right, lessThanOrEqualTo(width - 18));
        }
        if (scale == 1) {
          expect(searchRect.center.dy, closeTo(titleRect.center.dy, 1));
          expect(dateRect.right + 8, lessThanOrEqualTo(createRect.left + 0.1));
        }
        final paragraph = t.renderObject<RenderParagraph>(title);
        final boxes = paragraph.getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 4));
        expect(boxes.map((box) => box.top).toSet(), hasLength(1));
        expect(t.takeException(), isNull);
        print(
            'HEADER width=$width scale=$scale title=$titleRect search=$searchRect date=$dateRect new=$createRect');
        if (screenshotDir != null && width == 360) {
          final boundary = t.renderObject<RenderRepaintBoundary>(
              find.byKey(const Key('captureHeader')));
          await t.runAsync(() async {
            final fullImage = await boundary.toImage(pixelRatio: 2);
            // Preview only the owning header area. Unstyled RichText
            // elsewhere in the test renderer is not a native font test.
            final recorder = ui.PictureRecorder();
            ui.Canvas(recorder)
                .drawImage(fullImage, ui.Offset.zero, ui.Paint());
            final picture = recorder.endRecording();
            final screenshot = await picture.toImage(fullImage.width, 300);
            final data =
                await screenshot.toByteData(format: ui.ImageByteFormat.png);
            await File('$screenshotDir/order-header-$scale.png')
                .writeAsBytes(data!.buffer.asUint8List());
            screenshot.dispose();
            fullImage.dispose();
            picture.dispose();
          });
        }
        // Navigation uses normal scale at 320/360/600. The 390 case separately
        // checks a long date label, not the SDK date picker's range heading.
        if (scale == 1 && width != 390) {
          await t.tap(search);
          await t.pumpAndSettle();
          expect(
              find.byKey(const Key('orderHistorySearchField')), findsOneWidget);
          Navigator.of(
                  t.element(find.byKey(const Key('orderHistorySearchField'))))
              .pop();
          await t.pumpAndSettle();
          await t.tap(date);
          await t.pumpAndSettle();
          expect(find.byType(DateRangePickerDialog), findsOneWidget);
          Navigator.of(t.element(find.byType(DateRangePickerDialog))).pop();
          await t.pumpAndSettle();
          await t.tap(create);
          await t.pumpAndSettle();
          expect(find.byType(OrderEditScreen), findsOneWidget);
          expect(t.takeException(), isNull);
        }
        expect(await db.select(db.orders).get(), beforeOrders);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      });
    }
  }
}
