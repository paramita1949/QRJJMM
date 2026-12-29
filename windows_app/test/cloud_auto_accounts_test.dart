import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_windows/features/transfer/cloud_auto_backup_service.dart';

class _Cloud extends CloudBackupService {
  _Cloud() : super(api: SupabaseCloudBackupApi());
  String account = 'a@example.test';
  bool fail = false;
  final uploaded = <String>[];
  @override
  Future<CloudBackupSession?> loadSavedSession() async => CloudBackupSession(
      email: account, role: CloudBackupRole.admin, accessToken: account);
  @override
  Future<void> uploadPackage(
      {required CloudBackupSession session, required File packageFile}) async {
    if (fail) throw const SocketException('offline');
    uploaded.add(session.email);
  }
}

class _Backup extends BackupService {
  _Backup(this.root) : super(databaseFileName: 'fixture');
  final Directory root;
  @override
  Future<SharePackageResult> createCloudPackage() async {
    final file = await File('${root.path}/fixture.jiemei').writeAsBytes([1]);
    return SharePackageResult(
        fileName: 'fixture.jiemei',
        filePath: file.path,
        createdAt: DateTime(2026));
  }
}

void main() {
  test('daily automatic backup is account scoped and retries failure',
      () async {
    final root = await Directory.systemTemp.createTemp('auto-accounts-');
    addTearDown(() => root.delete(recursive: true));
    final cloud = _Cloud();
    var now = DateTime(2026, 12, 29, 9);
    final auto = DesktopCloudAutoBackupService(
        backupService: _Backup(root),
        cloudService: cloud,
        documentsDirectoryProvider: () async => root,
        nowProvider: () => now);
    expect(await auto.runIfDue(), isTrue);
    expect(await auto.runIfDue(), isFalse);
    cloud.account = 'b@example.test';
    expect(await auto.runIfDue(), isTrue);
    cloud.account = 'a@example.test';
    expect(await auto.runIfDue(), isFalse);
    now = now.add(const Duration(days: 1));
    cloud.fail = true;
    await expectLater(auto.runIfDue(), throwsA(isA<SocketException>()));
    cloud.fail = false;
    expect(await auto.runIfDue(), isTrue);
    expect(
        cloud.uploaded, ['a@example.test', 'b@example.test', 'a@example.test']);
  });
}
