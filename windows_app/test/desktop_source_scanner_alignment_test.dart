// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart' show OrderStatus;
import 'package:qrscan_windows/features/desktop/desktop_data.dart';
import 'package:qrscan_windows/features/desktop/desktop_source_orders.dart';
import 'package:qrscan_windows/features/desktop/desktop_status_badge.dart';
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  for (final width in [320.0, 420.0, 640.0, 800.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('source rows align scanner present/absent at $width/$scale',
          (t) async {
        await t.binding.setSurfaceSize(const Size(1024, 768));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final opened = <int>[];
        final sources = [
          for (var i = 0; i < 3; i++)
            DesktopPickingSource(
                i + 1,
                '169976$i',
                ['杰煌百货', '图源日用', '宝敏瑞贸易'][i],
                DateTime(2026, 6, 4),
                OrderStatus.done,
                ['4号', null, ''][i],
                10,
                boxesPerBoard: 40),
        ];
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                        width: width,
                        child: DesktopInlineSourceOrders(
                            row: DesktopPickingRow(
                                productCode: '20148',
                                productName: '六神喷雾花露水180ml',
                                batchId: 1,
                                actualBatch: 'FBLAFEX',
                                dateBatch: '2029.8.11',
                                boxes: 30,
                                pieces: 900,
                                orderIds: const [1, 2, 3],
                                location: '4楼-E',
                                sources: sources),
                            picked: true,
                            showLayers: false,
                            onOpenOrder: opened.add)))))));
        await t.pumpAndSettle();
        final tiles = [
          for (final source in sources)
            find.ancestor(
                of: find.text(source.merchant), matching: find.byType(ListTile))
        ];
        final statuses = [
          for (final tile in tiles)
            find.descendant(of: tile, matching: find.byType(DesktopStatusBadge))
        ];
        final first = t.getRect(statuses.first);
        final height = t.getSize(tiles.first).height;
        for (var i = 0; i < tiles.length; i++) {
          final rect = t.getRect(statuses[i]);
          expect(rect.left, closeTo(first.left, 0.1),
              reason: 'No scanner must not move the status badge left');
          expect(rect.top - t.getRect(tiles[i]).top,
              closeTo(first.top - t.getRect(tiles.first).top, 0.1));
          expect(t.getSize(tiles[i]).height, closeTo(height, 0.1));
          final quantity =
              find.byKey(ValueKey('desktop-source-quantity-${i + 1}'));
          expect(
              t.getRect(quantity).right,
              closeTo(
                  t
                      .getRect(find
                          .byKey(const ValueKey('desktop-source-quantity-1')))
                      .right,
                  0.1));
          await t.tapAt(t.getRect(tiles[i]).centerRight - const Offset(8, 0));
          await t.pump();
        }
        expect(opened, [1, 2, 3]);
        expect(find.byIcon(Icons.qr_code_scanner_rounded), findsOneWidget);
        expect(find.text('4号'), findsOneWidget);
        expect(find.text('未分配'), findsNothing);
        expect(t.takeException(), isNull);
        print('SCANNER_ALIGN width=$width scale=$scale rowHeight=$height '
            'statusLeft=${first.left} nullAndEmptyAligned=true quantities=true rowTap=true');
        if (width == 640 && scale == 1) {
          await captureDesktopUi(t, 'source-scanner-aligned');
        }
      });
    }
  }
}
