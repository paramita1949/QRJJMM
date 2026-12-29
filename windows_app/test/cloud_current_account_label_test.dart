// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_groups.dart';

class _RealHttp extends HttpOverrides {}

void main() {
  late List<CloudBackupRemoteBackup> pc;
  late List<CloudBackupRemoteBackup> other;
  setUpAll(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client =
        HttpOverrides.runWithHttpOverrides(() => HttpClient(), _RealHttp());
    final listener = server.listen((r) async {
      await r.drain<void>();
      final owner = r.headers.value('authorization') == 'Bearer pc';
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode([
        {
          'object_path': 'accounts/70A95605C6C2/2026.12.30/000001.jiemei',
          'file_name': '70A95605C6C2 2026.12.30 1',
          'created_at': '2026-12-30T07:35:00Z',
          'size_bytes': 333506,
          'is_current_account': !owner
        },
        {
          'object_path': 'accounts/298870FDA185/2026.12.30/000002.jiemei',
          'file_name': '298870FDA185 2026.12.30 2',
          'created_at': '2026-12-30T07:36:00Z',
          'size_bytes': 333506,
          'is_current_account': owner
        },
        {
          'object_path': 'history/legacy.jiemei',
          'file_name': '历史共享 2026.12.29 1',
          'created_at': '2026-12-29T07:00:00Z',
          'size_bytes': 333506,
          'is_current_account': false
        }
      ]));
      await r.response.close();
    });
    try {
      final api = SupabaseCloudBackupApi(
          projectUrl: 'http://127.0.0.1:${server.port}',
          publishableKey: 'fixture',
          httpClient: client);
      Future<List<CloudBackupRemoteBackup>> list(String token) =>
          api.listBackups(
              session: CloudBackupSession(
                  email: '$token@example.test',
                  role: CloudBackupRole.admin,
                  accessToken: token));
      pc = await list('pc');
      other = await list('other');
    } finally {
      client.close(force: true);
      await listener.cancel();
      await server.close(force: true);
    }
  });
  testWidgets('current login maps own group to 本机, not first or selected group',
      (t) async {
    CloudBackupRemoteBackup? restored;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: CloudBackupGroups(
                backups: pc, busy: false, onRestore: (b) => restored = b))));
    await t.pumpAndSettle();
    expect(find.text('本机'), findsOneWidget);
    expect(find.text('298870FDA185'), findsNothing);
    expect(find.text('70A95605C6C2'), findsOneWidget);
    expect(find.text('历史共享'), findsOneWidget);
    await t.tap(find.text('本机'));
    await t.pumpAndSettle();
    expect(find.text('2026.12.30 · 2'), findsOneWidget);
    await t.tap(find.text('恢复'));
    expect(restored!.objectPath, contains('298870FDA185'));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: CloudBackupGroups(
                backups: other, busy: false, onRestore: (b) => restored = b))));
    await t.pumpAndSettle();
    expect(find.text('本机'), findsOneWidget);
    expect(find.text('298870FDA185'), findsOneWidget);
    expect(find.text('70A95605C6C2'), findsNothing);
    await t.tap(find.text('本机'));
    await t.pumpAndSettle();
    expect(find.text('2026.12.30 · 1'), findsOneWidget);
    print(
        'Own group=本机; other group=ID; historical group unchanged; switching login changes mapping; restore retains object path');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
