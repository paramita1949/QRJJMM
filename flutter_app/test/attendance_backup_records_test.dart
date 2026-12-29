import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/attendance_dao.dart';
import 'package:qrscan_flutter/features/attendance/attendance_rule_screen.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';

class _Cloud extends CloudBackupApi {
  List<CloudBackupRemoteBackup> rows = [];
  String? requestedAccount;

  // This method is also callable dynamically against the baseline.
  @override
  Future<List<CloudBackupRemoteBackup>> listAttendanceBackups({
    required CloudBackupSession session,
    required String accountKey,
  }) async {
    requestedAccount = accountKey;
    return rows;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RealHttp extends HttpOverrides {}

class _SavedCloud extends CloudBackupService {
  _SavedCloud({required super.api, required this.session});
  final CloudBackupSession session;
  @override
  Future<CloudBackupSession?> loadSavedSession() async => session;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const account = 'worker@example.test';
  const session = CloudBackupSession(
    email: account,
    role: CloudBackupRole.viewer,
    accessToken: 'fixture',
  );
  late Directory root;
  late AppDatabase database;
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('attendance-records-');
    database = AppDatabase.forTesting(NativeDatabase.memory());
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
  });

  tearDown(() async {
    await database.close();
    await root.delete(recursive: true);
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('local names are short and repeated backups retain both snapshots',
      () async {
    final dao = AttendanceDao(database, accountKey: account);
    final first = await dao.createAttendanceBackup();
    final second = await dao.createAttendanceBackup();
    // ignore: avoid_print
    print('LOCAL_NAMES=${first.fileName}|${second.fileName}');
    expect(
        first.fileName,
        matches(RegExp(
            r'^打卡记录-[0-9]{4}[.][0-9]{2}[.][0-9]{2}[.]attendance[.]json$')));
    expect(second.fileName, isNot(first.fileName));
    expect(await File(first.filePath).exists(), isTrue);
    expect(await dao.listAttendanceBackups(), hasLength(2));
    await File(p.join(File(first.filePath).parent.path,
            'attendance-backup-20261220-080000.attendance.json'))
        .writeAsString('{}');
    expect(await dao.listAttendanceBackups(), hasLength(3));
  });

  test('cloud records are fetched for the account and exclude business backups',
      () async {
    final api = _Cloud()
      ..rows = [
        CloudBackupRemoteBackup(
            objectPath: CloudBackupService.attendanceObjectPath(account),
            fileName: 'latest.attendance.json',
            createdAt: DateTime(2026, 12, 26),
            sizeBytes: 123),
        CloudBackupRemoteBackup(
            objectPath: 'history/business.jiemei',
            fileName: 'business.jiemei',
            createdAt: DateTime(2026, 12, 26)),
        CloudBackupRemoteBackup(
            objectPath: CloudBackupService.attendanceObjectPath('other'),
            fileName: 'latest.attendance.json',
            createdAt: DateTime(2026, 12, 26)),
      ];
    final dynamic service = CloudBackupService(api: api);
    final List<CloudBackupRemoteBackup> rows = await service
        .listAttendanceBackups(session: session, accountKey: account);
    expect(api.requestedAccount, account);
    expect(rows, hasLength(1));
    expect(rows.single.fileName, '打卡记录-2026.12.26');
    expect(rows.single.sizeBytes, 123);
    // ignore: avoid_print
    print('CLOUD_RECORD=${rows.single.fileName}|${rows.single.objectPath}');
  });

  test(
      'server listing uses the exact attendance prefix and remote updated time',
      () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      Map? body;
      final listener = server.listen((request) async {
        body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode([
          {
            'name': 'latest.attendance.json',
            'created_at': '2026-12-20T08:00:00Z',
            'updated_at': '2026-12-26T08:00:00Z',
            'metadata': {'size': 321}
          },
          {'name': 'business.jiemei', 'updated_at': '2026-12-26T08:00:00Z'},
        ]));
        await request.response.close();
      });
      final client = HttpClient();
      try {
        final dynamic api = SupabaseCloudBackupApi(
            projectUrl: 'http://127.0.0.1:${server.port}', httpClient: client);
        final List<CloudBackupRemoteBackup> rows = await api
            .listAttendanceBackups(session: session, accountKey: account);
        expect(
            body!['prefix'],
            p.posix.dirname(Uri.decodeComponent(
                CloudBackupService.attendanceObjectPath(account))));
        expect(rows, hasLength(1));
        expect(rows.single.createdAt, DateTime.utc(2026, 12, 26, 8));
        expect(rows.single.sizeBytes, 321);
        // ignore: avoid_print
        print(
            'REMOTE_PREFIX=${body!['prefix']}|UPDATED=${rows.single.createdAt.toIso8601String()}');
      } finally {
        client.close(force: true);
        await listener.cancel();
        await server.close(force: true);
      }
    }, _RealHttp());
  });

  for (final email in [account, 'worker+shift@example.test']) {
    test('real HTTP upload then list preserves storage path for $email',
        () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final ownSession = CloudBackupSession(
            email: email, role: session.role, accessToken: session.accessToken);
        final objects = <String, List<int>>{};
        String? queriedPrefix;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final listener = server.listen((request) async {
          // Supabase's HTTP router decodes object URL components before storage.
          final path = Uri.decodeComponent(request.uri.path);
          if (path == '/storage/v1/object/list/qrscan-backups') {
            final body =
                jsonDecode(await utf8.decoder.bind(request).join()) as Map;
            queriedPrefix = body['prefix'] as String;
            final rows = objects.entries
                .where((entry) => entry.key.startsWith('$queriedPrefix/'))
                .map((entry) => {
                      'name': p.posix.basename(entry.key),
                      'updated_at': '2026-12-26T04:24:27Z',
                      'metadata': {'size': entry.value.length}
                    })
                .toList();
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode(rows));
          } else if (request.method == 'POST') {
            final key =
                path.substring('/storage/v1/object/qrscan-backups/'.length);
            final bytes = <int>[];
            await for (final chunk in request) {
              bytes.addAll(chunk);
            }
            objects[key] = bytes;
            request.response.write('{}');
          } else {
            final key = path.substring(
                '/storage/v1/object/authenticated/qrscan-backups/'.length);
            final bytes = objects[key];
            if (bytes == null) {
              request.response.statusCode = 404;
            } else {
              request.response.add(bytes);
            }
          }
          await request.response.close();
        });
        final client = HttpClient();
        try {
          final api = SupabaseCloudBackupApi(
              projectUrl: 'http://127.0.0.1:${server.port}',
              httpClient: client);
          final logicalPath = CloudBackupService.attendanceObjectPath(email);
          final file = File(p.join(root.path, 'http-upload-fixture'));
          final payload = utf8.encode('existing-attendance-fixture');
          await file.writeAsBytes(payload);
          await api.uploadPackage(
              session: ownSession, packageFile: file, objectPath: logicalPath);
          expect(objects.keys.single, Uri.decodeComponent(logicalPath));
          final rows = await api.listAttendanceBackups(
              session: ownSession, accountKey: email);
          // ignore: avoid_print
          print(
              'HTTP_STORAGE_PATH=${objects.keys.single}|LIST_PREFIX=$queriedPrefix|ROWS=${rows.length}');
          expect(queriedPrefix, p.posix.dirname(objects.keys.single));
          expect(rows, hasLength(1));
          expect(rows.single.objectPath, logicalPath);
          expect(rows.single.sizeBytes, payload.length);
          expect(
              await api.downloadPackage(
                  session: ownSession, objectPath: rows.single.objectPath),
              payload);
        } finally {
          client.close(force: true);
          await listener.cancel();
          await server.close(force: true);
        }
      }, _RealHttp());
    });
  }

  for (final config in [(360.0, 1.0), (360.0, 1.5), (600.0, 1.0)]) {
    testWidgets(
        'separate local and cloud records at ${config.$1} scale ${config.$2}',
        (tester) async {
      tester.view.physicalSize = Size(config.$1, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(config.$2)),
          child: child!,
        ),
        home: AttendanceRuleScreen(database: database, accountKey: account),
      ));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('数据备份'), 180,
          scrollable: find
              .descendant(
                  of: find.byType(ListView), matching: find.byType(Scrollable))
              .first);
      expect(find.text('本地备份记录'), findsOneWidget);
      expect(find.text('云端备份记录'), findsOneWidget);
      await tester.ensureVisible(find.text('本地备份记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本地备份记录'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pumpAndSettle();
      expect(find.text('暂无本地备份记录'), findsOneWidget);
      await tester.ensureVisible(find.text('云端备份记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('云端备份记录'));
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump(const Duration(milliseconds: 16));
        if (find.text('请先在数据备份里登录云账号').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      expect(find.text('请先在数据备份里登录云账号'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // ignore: avoid_print
      print('UI_RECORDS=local/cloud|WIDTH=${config.$1}|SCALE=${config.$2}');
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets(
      'different logged-in account cannot display attendance backup records',
      (tester) async {
    final api = _Cloud()
      ..rows = [
        CloudBackupRemoteBackup(
            objectPath: CloudBackupService.attendanceObjectPath(account),
            fileName: 'must-not-be-displayed',
            createdAt: DateTime(2026))
      ];
    final service = _SavedCloud(
        api: api,
        session: const CloudBackupSession(
            email: 'another@example.test',
            role: CloudBackupRole.admin,
            accessToken: 'fixture'));
    await tester.pumpWidget(MaterialApp(
        home: AttendanceRuleScreen(
            database: database,
            accountKey: account,
            cloudBackupService: service)));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('数据备份'), 180,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    await tester.ensureVisible(find.text('云端备份记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('云端备份记录'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pumpAndSettle();
    expect(api.requestedAccount, isNull);
    expect(find.text('must-not-be-displayed'), findsNothing);
    expect(find.textContaining('仅允许访问当前登录账号'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'fetching cloud records is read-only and restore can be cancelled',
      (tester) async {
    await database.into(database.attendanceRecords).insert(
        AttendanceRecordsCompanion.insert(
            day: DateTime(2026, 12, 25), accountKey: const Value(account)));
    final api = _Cloud()
      ..rows = [
        CloudBackupRemoteBackup(
          objectPath: CloudBackupService.attendanceObjectPath(account),
          fileName: 'latest.attendance.json',
          createdAt: DateTime(2026, 12, 26),
          sizeBytes: 123,
        )
      ];
    final service = _SavedCloud(api: api, session: session);
    // Dynamic construction keeps the same regression runnable on pristine source.
    final screen = Function.apply(AttendanceRuleScreen.new, [], {
      #database: database,
      #accountKey: account,
      #cloudBackupService: service,
    }) as Widget;
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('数据备份'), 180,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    await tester.ensureVisible(find.text('云端备份记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('云端备份记录'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });
    await tester.pumpAndSettle();
    expect(api.requestedAccount, account);
    expect(find.text('打卡记录-2026.12.26'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('恢复'));
    await tester.pumpAndSettle();
    expect(find.text('恢复云端打卡记录？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    final records = await database.select(database.attendanceRecords).get();
    expect(records.single.day, DateTime(2026, 12, 25));
    expect(tester.takeException(), isNull);
    // ignore: avoid_print
    print(
        'CLOUD_UI=remote-record-fetched|RESTORE_CANCEL=local-record-unchanged');
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });
}
