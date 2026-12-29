// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_groups.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_windows/shared/theme/app_theme.dart';

List<CloudBackupRemoteBackup> fixture() => [
      for (final seq in [3, 2, 1])
        CloudBackupRemoteBackup(
            objectPath: 'accounts/70A95605C6C2/2026.12.29/00000$seq.jiemei',
            fileName: 'fixture.jiemei',
            createdAt: DateTime(2026, 12, 29, 19, 28),
            sizeBytes: seq == 3 ? 575488 : 333506),
      CloudBackupRemoteBackup(
          objectPath: 'history/legacy.jiemei',
          fileName: '历史共享 2026.12.28 1',
          createdAt: DateTime(2026, 12, 28),
          sizeBytes: 333506),
    ];
void main() {
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('desktop actions stay next to record $width $scale',
          (t) async {
        t.view.physicalSize = Size(width, 600);
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          t.view.resetPhysicalSize();
          t.view.resetDevicePixelRatio();
          t.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final records = fixture();
        CloudBackupRemoteBackup? restored;
        await t.pumpWidget(MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
                body: Padding(
                    padding: const EdgeInsets.all(16),
                    child: CloudBackupGroups(
                        backups: records,
                        busy: false,
                        onRestore: (b) => restored = b)))));
        await t.pumpAndSettle();
        final title = t.getRect(find.text('2026.12.29 · 3'));
        final time = t.getRect(find.text('19:28').first);
        final action = t.getRect(
            find.byKey(ValueKey('restore:${records.first.objectPath}')));
        print(['DESKTOP', width, scale, title, time, action]);
        expect(time.left - title.right, lessThanOrEqualTo(18),
            reason:
                'record and metadata cannot be stretched across the window');
        expect(action.right - title.left, lessThanOrEqualTo(400 * scale),
            reason: 'action cluster is bounded by content');
        for (final b in records.take(3)) {
          final r = t.getRect(find.byKey(ValueKey('restore:${b.objectPath}')));
          expect(r.right, closeTo(action.right, 0.1));
          expect(r.height, greaterThanOrEqualTo(44));
        }
        await t.tap(find.byKey(ValueKey('restore:${records[1].objectPath}')));
        expect(restored, same(records[1]));
        await t.tap(find.text('历史共享'));
        await t.pumpAndSettle();
        expect(find.text('2026.12.28 · 1'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  }
  testWidgets('Chinese desktop preview', (t) async {
    const output = String.fromEnvironment('DESKTOP_PREVIEW_OUT');
    if (output.isEmpty) return;
    final font = FontLoader('PreviewChinese')
      ..addFont(Future.value(ByteData.sublistView(
          File('C:/Windows/Fonts/msyh.ttc').readAsBytesSync())));
    await font.load();
    final key = GlobalKey();
    t.view.physicalSize = const Size(1366, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final theme = AppTheme.light();
    await t.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'PreviewChinese')),
            home: Scaffold(
                body: Padding(
                    padding: const EdgeInsets.all(16),
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(color: const Color(0xFFDCE2EA)),
                            borderRadius: BorderRadius.circular(10)),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Text('云端备份',
                                      style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600))),
                              const Divider(height: 1),
                              Expanded(
                                  child: CloudBackupGroups(
                                      backups: fixture(),
                                      busy: false,
                                      onRestore: (_) {},
                                      scroll: true))
                            ])))))));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await boundary.toImage(pixelRatio: 1.5);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      final file = File(output);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      img.dispose();
    });
  });
}
