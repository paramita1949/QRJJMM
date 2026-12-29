import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/features/transfer/backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_flutter/features/transfer/lan_transfer_screen.dart';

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
  CloudBackupRemoteBackup? selected;
  @override
  Future<List<CloudBackupRemoteBackup>> listBackups(
          {required CloudBackupSession session, int limit = 5}) async =>
      [
        for (final id in ['ABCDEF012345', '123456ABCDEF'])
          CloudBackupRemoteBackup(
              objectPath: 'accounts/$id/2026.12.29/000001.jiemei',
              fileName: id,
              createdAt: DateTime(2026, 12, 29))
      ];
  @override
  Future<File> downloadPackage(
      {required CloudBackupSession session,
      CloudBackupRemoteBackup? backup}) async {
    selected = backup;
    throw StateError('fixture stops before changing data');
  }
}

void main() {
  testWidgets('restore latest follows selected account tab, not global latest',
      (t) async {
    t.view.physicalSize = const Size(440, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final cloud = _Cloud();
    await t.pumpWidget(MaterialApp(
        home: LanTransferScreen(
            backupService: const _Backup(),
            cloudBackupService: cloud,
            initialCloudSession: const CloudBackupSession(
                email: 'a@example.test',
                role: CloudBackupRole.admin,
                accessToken: 'fixture'))));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('123456ABCDEF'));
    await t.tap(find.text('123456ABCDEF'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('恢复最新'));
    await t.tap(find.text('恢复最新'));
    await t.pumpAndSettle();
    await t.tap(find.text('确认恢复'));
    await t.pumpAndSettle();
    expect(cloud.selected?.accountLabel, '123456ABCDEF');
    expect(t.takeException(), isNull);
  });
}
