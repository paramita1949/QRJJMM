// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_source_orders.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final picked in [false, true]) {
    for (final code in ['72068', '20148']) {
      testWidgets('source heading follows product $code picked=$picked',
          (t) async {
        for (final width in [320.0, 640.0]) {
          for (final scale in [1.0, 1.5]) {
            await t.binding.setSurfaceSize(Size(width, 600));
            addTearDown(() => t.binding.setSurfaceSize(null));
            await t.pumpWidget(captureUi(MaterialApp(
              theme: desktopCaptureTheme,
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: DesktopInlineSourceOrders(
                      row: DesktopPickingRow(
                          productCode: code,
                          productName: '六神花露水',
                          batchId: 1,
                          actualBatch: 'FEODOEZ',
                          dateBatch: '2029.11.14',
                          boxes: 265,
                          pieces: 7950,
                          boxesPerBoard: 50,
                          orderIds: const [1],
                          location: '4楼-DEF'),
                      picked: picked,
                      showLayers: true,
                      onOpenBatch: () {})),
            )));
            await t.pumpAndSettle();
            expect(find.text(code), findsOneWidget);
            expect(find.text('已拣来源'), findsNothing);
            expect(find.text('待拣来源'), findsNothing);
            expect(find.text('库位：4楼-DEF'), findsOneWidget);
            expect(find.text('查看库存'), findsOneWidget);
            final rect = t.getRect(find.text(code));
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(width));
            print(
                'heading=$code picked=$picked width=$width scale=$scale rect=$rect');
            expect(t.takeException(), isNull);
            if (width == 640 && scale == 1) {
              await captureDesktopUi(t, 'source-code-$code-$picked');
            }
          }
        }
      });
    }
  }
}
