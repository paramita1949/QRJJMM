import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';

class _Api implements CloudBackupApi {
  int reads = 0;
  @override
  Future<List<int>> downloadPackage(
      {required CloudBackupSession session, String? objectPath}) async {
    reads++;
    return utf8.encode('{"records":[]}');
  }

  @override
  Future<List<CloudBackupRemoteBackup>> listAttendanceBackups(
      {required CloudBackupSession session, required String accountKey}) async {
    reads++;
    return [
      CloudBackupRemoteBackup(
          objectPath: CloudBackupService.attendanceObjectPath(accountKey),
          fileName: 'latest',
          createdAt: DateTime(2026))
    ];
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  for (final role in CloudBackupRole.values) {
    test(
        'attendance cannot be listed or downloaded across accounts even by ${role.name}', () async {
      final api = _Api();
      final service = CloudBackupService(api: api);
      final login = CloudBackupSession(
          email: 'a@example.test', role: role, accessToken: 'fixture');
      await expectLater(
          service.listAttendanceBackups(
              session: login, accountKey: 'b@example.test'),
          throwsA(isA<CloudBackupPermissionException>()));
      await expectLater(
          service.downloadAttendanceBackup(
              session: login, accountKey: 'b@example.test'),
          throwsA(isA<CloudBackupPermissionException>()));
      expect(api.reads, 0);
    });
  }
  test('own account list remains available with normalized identity', () async {
    final api = _Api();
    final service = CloudBackupService(api: api);
    const login = CloudBackupSession(
        email: 'A@example.test',
        role: CloudBackupRole.viewer,
        accessToken: 'fixture');
    final rows = await service.listAttendanceBackups(
        session: login, accountKey: 'a@example.test');
    expect(rows.length, 1);
    expect(api.reads, 1);
  });
}
