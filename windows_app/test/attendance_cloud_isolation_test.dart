import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';

class _Api implements CloudBackupApi {
  int reads = 0;
  @override
  Future<List<int>> downloadPackage(
      {required CloudBackupSession session, String? objectPath}) async {
    reads++;
    return utf8.encode('{"records":[]}');
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  for (final role in CloudBackupRole.values) {
    test('desktop also refuses cross-account attendance reads: ${role.name}',
        () async {
      final api = _Api();
      final service = CloudBackupService(api: api);
      final login = CloudBackupSession(
          email: 'a@example.test', role: role, accessToken: 'fixture');
      await expectLater(
          service.downloadAttendanceBackup(
              session: login, accountKey: 'b@example.test'),
          throwsA(isA<CloudBackupPermissionException>()));
      expect(api.reads, 0);
      expect(
          await service.downloadAttendanceBackup(
              session: login, accountKey: 'a@example.test'),
          '{"records":[]}');
      expect(api.reads, 1);
    });
  }
}
