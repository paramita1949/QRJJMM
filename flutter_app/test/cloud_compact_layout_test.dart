// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/features/transfer/backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_groups.dart';
import 'package:qrscan_flutter/features/transfer/lan_transfer_screen.dart';
import 'package:qrscan_flutter/shared/theme/app_theme.dart';

List<CloudBackupRemoteBackup> records() => [
      for (var n = 5; n > 0; n--)
        CloudBackupRemoteBackup(
            objectPath:
                'history/20261229-09500$n-backup.jiemei',
            fileName: '历史共享 2026.12.29 $n',
            createdAt: DateTime(2026, 12, 29, 9, 50),
            sizeBytes: 333506)
    ];

class _Backup extends BackupService {
  const _Backup() : super(databaseFileName: 'fixture');
  @override
  Future<BackupSchedule> getBackupSchedule() async => BackupSchedule.off;
  @override
  Future<BackupResult?> runAutoBackupIfDue() async => null;
  @override
  Future<List<BackupSnapshot>> listLocalBackups() async => [];
}

class _Cloud extends CloudBackupService {
  _Cloud() : super(api: SupabaseCloudBackupApi());
  @override
  Future<List<CloudBackupRemoteBackup>> listBackups(
          {required CloudBackupSession session, int limit = 5}) async =>
      records();
}

void main() {
  for (final width in [320.0, 360.0, 390.0, 440.0, 800.0, 1366.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets(
          'one compact record per line $width $scale', (t) async {
        t.view.physicalSize = Size(width, 768);
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          t.view.resetPhysicalSize();
          t.view.resetDevicePixelRatio();
          t.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final items = records();
        CloudBackupRemoteBackup? selected;
        await t.pumpWidget(MaterialApp(
            home: Scaffold(
                body: Padding(
                    padding: const EdgeInsets.all(16),
                    child: CloudBackupGroups(
                        backups: items,
                        busy: false,
                        scroll: false,
                        onRestore: (b) => selected = b)))));
        await t.pumpAndSettle();
        final buttons = find.widgetWithText(TextButton, '恢复');
        final fallback = find.widgetWithText(OutlinedButton, '恢复');
        final actions = buttons.evaluate().isEmpty ? fallback : buttons;
        expect(actions, findsNWidgets(5));
        final first = t.getRect(actions.at(0)),
            second = t.getRect(actions.at(1));
        print([
          'ROW',
          width,
          scale,
          'pitch',
          second.top - first.top,
          'button',
          first
        ]);
        expect(second.top - first.top, lessThanOrEqualTo(57),
            reason: 'one record must not span multiple button rows');
        expect(first.height, greaterThanOrEqualTo(44));
        expect(first.right, closeTo(t.getRect(actions.at(4)).right, 0.1));
        await t.tap(actions.first);
        expect(selected, same(items.first));
        expect(t.takeException(), isNull);
      });
    }
  }
  testWidgets('Chinese preview of actual mobile backup screen', (t) async {
    const output = String.fromEnvironment('PREVIEW_OUT');
    if (output.isEmpty) return;
    final font = FontLoader('PreviewChinese')
      ..addFont(Future.value(ByteData.sublistView(
          File('C:/Windows/Fonts/msyh.ttc').readAsBytesSync())));
    await font.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(File(
              'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
          .readAsBytesSync())));
    await icons.load();
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final key = GlobalKey();
    final theme = AppTheme.light();
    await t.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'PreviewChinese')),
            home: LanTransferScreen(
                backupService: const _Backup(),
                cloudBackupService: _Cloud(),
                initialCloudSession: const CloudBackupSession(
                    email: 'admin@jiemei.com',
                    role: CloudBackupRole.admin,
                    accessToken: 'fixture')))));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await boundary.toImage(pixelRatio: 2);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      final file = File(output);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      img.dispose();
    });
  });
}
