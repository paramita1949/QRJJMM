import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/attendance_dao.dart';
import 'package:qrscan_flutter/features/attendance/attendance_account_resolver.dart';
import 'package:qrscan_flutter/features/transfer/backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_auto_backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';

void main() {
  late AppDatabase database;
  late Directory tempDir;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    tempDir = await Directory.systemTemp.createTemp('cloud-auto-backup-');
  });

  tearDown(() async {
    await database.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('switching A B A keeps an independent daily business clock', () async {
    final backup = _FakeBackupService(tempDir);
    final cloud = _FakeCloudBackupService(
        session: const CloudBackupSession(
            email: 'a@example.test',
            role: CloudBackupRole.admin,
            accessToken: 'a'));
    final service = CloudAutoBackupService(
        database: database,
        backupService: backup,
        cloudBackupService: cloud,
        documentsDirectoryProvider: () async => tempDir,
        nowProvider: () => DateTime(2026, 12, 29));
    expect((await service.runIfDue()).businessUploaded, isTrue);
    cloud.session = const CloudBackupSession(
        email: 'b@example.test', role: CloudBackupRole.admin, accessToken: 'b');
    expect((await service.runIfDue()).businessUploaded, isTrue);
    cloud.session = const CloudBackupSession(
        email: 'a@example.test', role: CloudBackupRole.admin, accessToken: 'a');
    expect((await service.runIfDue()).businessUploaded, isFalse);
    expect(cloud.uploadPackageCalls, 2);
  });

  test('uploads business and attendance once per interval', () async {
    final backupService = _FakeBackupService(tempDir);
    final cloudService = _FakeCloudBackupService(
      session: const CloudBackupSession(
        email: 'admin@jiemei.com',
        role: CloudBackupRole.admin,
        accessToken: 'token-admin',
      ),
    );
    final service = CloudAutoBackupService(
      database: database,
      backupService: backupService,
      cloudBackupService: cloudService,
      attendanceAccountResolver:
          AttendanceAccountResolver(cloudBackupService: cloudService),
      documentsDirectoryProvider: () async => tempDir,
      nowProvider: () => DateTime(2026, 6, 10, 9, 30),
    );

    await AttendanceDao(database, accountKey: 'admin@jiemei.com')
        .checkInOrOut(now: DateTime(2026, 6, 10, 9));
    final first = await service.runIfDue();
    final second = await service.runIfDue();

    expect(first.ran, isTrue);
    expect(first.businessUploaded, isTrue);
    expect(first.attendanceUploaded, isTrue);
    expect(second.ran, isFalse);
    expect(backupService.createSharePackageCalls, 1);
    expect(cloudService.uploadPackageCalls, 1);
    expect(cloudService.uploadAttendanceCalls, 1);
    expect(cloudService.attendanceAccountKeys, ['admin@jiemei.com']);
  });

  test('skips within interval and runs again after 24h', () async {
    final backupService = _FakeBackupService(tempDir);
    final cloudService = _FakeCloudBackupService(
      session: const CloudBackupSession(
        email: 'admin@jiemei.com',
        role: CloudBackupRole.admin,
        accessToken: 'token-admin',
      ),
    );
    var now = DateTime(2026, 6, 10, 9, 0);
    final service = CloudAutoBackupService(
      database: database,
      backupService: backupService,
      cloudBackupService: cloudService,
      attendanceAccountResolver:
          AttendanceAccountResolver(cloudBackupService: cloudService),
      documentsDirectoryProvider: () async => tempDir,
      nowProvider: () => now,
    );

    await AttendanceDao(database, accountKey: 'admin@jiemei.com')
        .checkInOrOut(now: now);
    final first = await service.runIfDue();
    expect(first.ran, isTrue);

    // 11 小时后，未满间隔，跳过。
    now = DateTime(2026, 6, 10, 20, 0);
    final second = await service.runIfDue();
    expect(second.ran, isFalse);

    // 距首次满 24 小时后，再次上传。
    now = DateTime(2026, 6, 11, 9, 0);
    final third = await service.runIfDue();
    expect(third.ran, isTrue);

    expect(backupService.createSharePackageCalls, 2);
    expect(cloudService.uploadPackageCalls, 2);
    expect(cloudService.uploadAttendanceCalls, 2);
  });
}

class _FakeBackupService extends BackupService {
  _FakeBackupService(this.tempDir) : super(databaseFileName: 'jiemei.sqlite');

  final Directory tempDir;
  int createSharePackageCalls = 0;

  @override
  Future<SharePackageResult> createSharePackage({String? snapshotPath}) async {
    createSharePackageCalls += 1;
    final file = File(p.join(tempDir.path, 'auto.jiemei'));
    await file.writeAsBytes([1, 2, 3], flush: true);
    return SharePackageResult(
      fileName: 'auto.jiemei',
      filePath: file.path,
      createdAt: DateTime(2026, 6, 10, 0, 1),
    );
  }
}

class _FakeCloudBackupService extends CloudBackupService {
  _FakeCloudBackupService({required this.session})
      : super(api: SupabaseCloudBackupApi());

  CloudBackupSession? session;
  int uploadPackageCalls = 0;
  int uploadAttendanceCalls = 0;
  final attendanceAccountKeys = <String>[];

  @override
  Future<CloudBackupSession?> loadSavedSession() async => session;

  @override
  Future<void> uploadPackage({
    required CloudBackupSession session,
    required File packageFile,
  }) async {
    uploadPackageCalls += 1;
  }

  @override
  Future<void> uploadAttendanceBackup({
    required CloudBackupSession session,
    required String accountKey,
    required String jsonText,
  }) async {
    uploadAttendanceCalls += 1;
    attendanceAccountKeys.add(accountKey);
  }
}
