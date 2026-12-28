// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_picking_summary.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final picked in [false, true]) {
    for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('outer plain inner layered picked=$picked $width/$scale',
            (t) async {
          final height = scale == 1.0 ? 600.0 : 768.0;
          await t.binding.setSurfaceSize(Size(width, height));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final opened = <int>[];
          final row = DesktopPickingRow(
              productCode: '72067',
              productName: '六神花露水195ML',
              batchId: 1,
              actualBatch: 'FCKBPEZ',
              dateBatch: '2029.9.10',
              boxes: 50,
              pieces: 1500,
              orderIds: const [1],
              boxesPerBoard: 40,
              boxesPerLayer: 8,
              sources: [
                DesktopPickingSource(1, '1699760', '杰煌百货配送仓长商家名称',
                    DateTime(2026, 6, 4), OrderStatus.pending, '4号', 50,
                    boxesPerBoard: 40, boxesPerLayer: 8),
              ]);
          Widget board() => captureUi(MaterialApp(
              theme: desktopCaptureTheme,
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(
                  body: DesktopPickingSummary(
                      picked: picked, rows: [row], onOpenOrder: opened.add))));
          await t.pumpWidget(board());
          await t.pumpAndSettle();
          final header = find.byKey(
              const ValueKey('desktop-summary-row-72067|FCKBPEZ|2029.9.10'));
          Finder outer(Finder child) =>
              find.descendant(of: header, matching: child);
          expect(outer(find.text('1板＋10箱')), findsOneWidget);
          expect(outer(find.textContaining('层')), findsNothing);
          expect(find.byKey(const ValueKey('desktop-source-orders')),
              findsNothing);
          expect(find.text('50 箱'), findsNWidgets(2));
          await t.tap(outer(find.text('72067')));
          await t.pumpAndSettle();
          final detail = find.byKey(const ValueKey('desktop-source-orders'));
          expect(detail, findsOneWidget);
          expect(
              find.descendant(
                  of: detail, matching: find.text('1板＋10箱（1层+2箱）')),
              findsOneWidget);
          expect(outer(find.text('1板＋10箱')), findsOneWidget);
          expect(outer(find.textContaining('层')), findsNothing);
          expect(t.getSize(detail).width, lessThanOrEqualTo(640));
          expect(t.getRect(detail).left, greaterThanOrEqualTo(0));
          expect(t.getRect(detail).right, lessThanOrEqualTo(width));
          final size = t.getSize(detail);
          print(
              'OUTER_INNER picked=$picked width=$width height=$height scale=$scale '
              'sourceWidth=${size.width} sourceHeight=${size.height} outer=1板＋10箱 inner=1板＋10箱(1层+2箱)');
          if (width == 1440 && scale == 1.0) {
            await captureDesktopUi(
                t, picked ? 'picked-outer-inner' : 'unpicked-outer-inner');
          }
          await t.tap(find.byKey(const ValueKey('desktop-source-quantity-1')));
          expect(opened, [1]);
          await t.tap(outer(find.text('72067')));
          await t.pumpAndSettle();
          expect(detail, findsNothing);
          expect(outer(find.textContaining('层')), findsNothing);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpAndSettle();
        });
      }
    }
  }
}
