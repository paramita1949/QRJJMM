import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/attendance_dao.dart';
import 'package:qrscan_flutter/features/security/mobile_backup_session.dart';
import 'package:qrscan_flutter/features/security/security_runtime.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_auto_backup_service.dart';

class _AttendanceCloud implements CloudBackupApi {
  @override
  String get sessionScope => 'attendance-fixture';
  List<int> bytes = [];
  String? downloadedPath;
  int uploads = 0;
  bool failUpload = false;

  @override
  Future<List<int>> downloadPackage({
    required CloudBackupSession session,
    String? objectPath,
  }) async {
    downloadedPath = objectPath;
    return bytes;
  }

  @override
  Future<void> uploadPackage({
    required CloudBackupSession session,
    required File packageFile,
    String? objectPath,
  }) async {
    if (failUpload) {
      throw const CloudBackupRequestException(
          statusCode: 503, message: 'fixture offline');
    }
    uploads++;
    bytes = await packageFile.readAsBytes();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SavedAttendanceCloud extends CloudBackupService {
  _SavedAttendanceCloud(
      {required super.api, required super.documentsDirectoryProvider});
  @override
  Future<CloudBackupSession?> loadSavedSession() async =>
      const CloudBackupSession(
          email: 'attendance-fixture',
          role: CloudBackupRole.viewer,
          accessToken: 'fixture');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeCrypto crypto;
  late Directory root;
  late MobileBackupSession device;
  late _AttendanceCloud api;
  late CloudBackupService cloud;
  late AppDatabase db;
  late AttendanceDao dao;
  const account = 'attendance-fixture';
  const cloudLogin = CloudBackupSession(
    email: account,
    role: CloudBackupRole.admin,
    accessToken: 'fixture',
  );
  final localDate = DateTime(2026, 12, 21);
  final restoreDate = DateTime(2026, 12, 23);
  late String original;
  late String backup;

  setUpAll(() async {
    final library = Platform.environment['JIEMEI_TEST_SODIUM_DLL'];
    crypto = library == null
        ? await initializeSecurityCrypto()
        : await NativeCrypto.open(libraryPath: library);
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('attendance-cloud-compat-');
    device = MobileBackupSession(
      crypto: crypto,
      root: root,
      databasePath: p.join(root.path, 'device.sqlite'),
    );
    await device.load();
    VaultSession.active = device;
    db = AppDatabase.forTesting(
        NativeDatabase.opened(device.openDatabase(device.databasePath)));
    dao = AttendanceDao(db, accountKey: account);
    await db.into(db.attendanceRecords).insert(
        AttendanceRecordsCompanion.insert(
            day: localDate, accountKey: const Value(account)));
    original = await dao.exportAttendanceJson();
    await db.delete(db.attendanceRecords).go();
    await db.into(db.attendanceRecords).insert(
        AttendanceRecordsCompanion.insert(
            day: restoreDate, accountKey: const Value(account)));
    backup = await dao.exportAttendanceJson();
    await dao.importAttendanceJson(original, overwrite: true);
    api = _AttendanceCloud();
    cloud = CloudBackupService(
        api: api, documentsDirectoryProvider: () async => root);
  });

  tearDown(() async {
    await db.close();
    await device.dispose();
    await root.delete(recursive: true);
  });

  File previousKey() =>
      File(p.join(root.path, 'security', 'mobile-backup-code.txt'));

  Future<void> restore() async {
    final text = await cloud.downloadAttendanceBackup(
        session: cloudLogin, accountKey: account);
    await dao.importAttendanceJson(text, overwrite: true);
  }

  test(
      'automatic encrypted attendance and saved state survive a new service instance',
      () async {
    final saved = _SavedAttendanceCloud(
        api: api, documentsDirectoryProvider: () async => root);
    CloudAutoBackupService auto() => CloudAutoBackupService(
        database: db,
        cloudBackupService: saved,
        documentsDirectoryProvider: () async => root,
        nowProvider: () => DateTime(2026, 12, 24));
    expect((await auto().runIfDue()).attendanceUploaded, isTrue);
    expect(PortableBackup.isBuiltInEnvelope(api.bytes), isTrue);
    final state = jsonDecode((await SecurityFiles.readText(
        File(p.join(root.path, 'cloud_auto_backup_state.json'))))!) as Map;
    expect(state['lastAttendanceAccountKey'], account);
    expect(state['lastAttendanceFingerprint'], isNotEmpty);
    expect((await auto().runIfDue()).attendanceUploaded, isFalse);
    expect(api.uploads, 1);
    await restore();
    expect((await db.select(db.attendanceRecords).get()).single.day, localDate);
  });

  test('empty or mismatched upload cannot replace the remote backup', () async {
    api.bytes = utf8.encode(backup);
    final originalRemote = List<int>.of(api.bytes);
    await dao.clearCurrentAccountAttendance();
    await expectLater(
        cloud.uploadAttendanceBackup(
            session: cloudLogin,
            accountKey: account,
            jsonText: await dao.exportAttendanceJson()),
        throwsStateError);
    await expectLater(
        cloud.uploadAttendanceBackup(
            session: cloudLogin, accountKey: 'other-fixture', jsonText: backup),
        throwsA(isA<CloudBackupPermissionException>()));
    expect(api.bytes, originalRemote);
    expect(api.uploads, 0);
  });

  test('attendance upload staging is removed on success and network failure',
      () async {
    await cloud.uploadAttendanceBackup(
        session: cloudLogin, accountKey: account, jsonText: backup);
    final remote = List<int>.of(api.bytes);
    api.failUpload = true;
    await expectLater(
        cloud.uploadAttendanceBackup(
            session: cloudLogin, accountKey: account, jsonText: backup),
        throwsA(isA<CloudBackupRequestException>()));
    expect(await Directory(p.join(root.path, 'cloud_backups')).list().toList(),
        isEmpty);
    expect(api.bytes, remote);
    expect(api.uploads, 1);
  });

  test(
      'old encrypted cloud attendance restores with the key retained by this phone',
      () async {
    final code = crypto.recoveryCode();
    await previousKey().writeAsString('$code\n', flush: true);
    api.bytes = await SecureBackupCodec(crypto)
        .encode(Uint8List.fromList(utf8.encode(backup)), code);
    final remote = List<int>.of(api.bytes);
    await restore();
    final row = (await db.select(db.attendanceRecords).get()).single;
    expect(row.day, restoreDate);
    expect(row.accountKey, account);
    expect(
        api.downloadedPath, CloudBackupService.attendanceObjectPath(account));
    expect(api.bytes, remote);
    expect(api.uploads, 0);
  });

  test('old plaintext cloud attendance still restores', () async {
    api.bytes = utf8.encode(backup);
    await restore();
    expect(
        (await db.select(db.attendanceRecords).get()).single.day, restoreDate);
  });

  test('new cloud attendance upload is encrypted and round-trips', () async {
    await cloud.uploadAttendanceBackup(
        session: cloudLogin, accountKey: account, jsonText: backup);
    expect(PortableBackup.isBuiltInEnvelope(api.bytes), isTrue);
    expect(api.uploads, 1);
    await restore();
    expect(
        (await db.select(db.attendanceRecords).get()).single.day, restoreDate);
  });

  test('missing or wrong legacy key does not overwrite local or cloud data',
      () async {
    api.bytes = await SecureBackupCodec(crypto)
        .encode(Uint8List.fromList(utf8.encode(backup)), crypto.recoveryCode());
    await expectLater(restore(),
        throwsA(predicate((Object e) => e.toString().contains('原手机'))));
    expect(await previousKey().exists(), isFalse);
    await previousKey().writeAsString(crypto.recoveryCode(), flush: true);
    await expectLater(restore(),
        throwsA(predicate((Object e) => e.toString().contains('校验'))));
    expect((await db.select(db.attendanceRecords).get()).single.day, localDate);
    expect(api.uploads, 0);
  });

  test('tampered legacy backup and incomplete JSON cannot replace records',
      () async {
    final code = crypto.recoveryCode();
    await previousKey().writeAsString(code, flush: true);
    final encrypted = await SecureBackupCodec(crypto)
        .encode(Uint8List.fromList(utf8.encode(backup)), code);
    api.bytes = encrypted..[encrypted.length - 1] ^= 1;
    await expectLater(restore(),
        throwsA(predicate((Object e) => e.toString().contains('校验'))));
    api.bytes = utf8.encode('{"type":"attendance-backup"}');
    await expectLater(
        restore(),
        throwsA(predicate((Object e) =>
            e.toString().contains('不完整') || e.toString().contains('不是完整'))));
    expect((await db.select(db.attendanceRecords).get()).single.day, localDate);
    expect(api.uploads, 0);
  });
}
