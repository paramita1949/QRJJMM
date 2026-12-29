import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';

void main() {
  test(
      'business upload reserves per-account sequence and never overwrites shared latest',
      () async {
    final requests = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final root = await Directory.systemTemp.createTemp('account-backup-');
    addTearDown(() async {
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    server.listen((req) async {
      requests.add(req.uri.path);
      await req.drain<void>();
      req.response.headers.contentType = ContentType.json;
      if (req.uri.path.contains('reserve')) {
        req.response.write(jsonEncode(
            {'object_path': 'accounts/BC12AB34CD56/2026.12.29/000001.jiemei'}));
      } else {
        req.response.write('{}');
      }
      await req.response.close();
    });
    final api = SupabaseCloudBackupApi(
        projectUrl: 'http://127.0.0.1:${server.port}',
        publishableKey: 'fixture');
    final file =
        await File('${root.path}/fixture.jiemei').writeAsBytes([1, 2, 3]);
    await api.uploadPackage(
        session: const CloudBackupSession(
            email: 'a@example.test',
            role: CloudBackupRole.admin,
            accessToken: 'fixture'),
        packageFile: file);
    expect(requests, [
      '/rest/v1/rpc/qrscan_reserve_backup',
      '/storage/v1/object/qrscan-backups/accounts/BC12AB34CD56/2026.12.29/000001.jiemei'
    ]);
  });
}
