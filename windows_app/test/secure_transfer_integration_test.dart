import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

import 'package:qrscan_windows/data/app_database.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';

import 'package:qrscan_windows/features/transfer/backup_service.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_windows/features/transfer/lan_transfer_service.dart';
import 'package:qrscan_windows/features/transfer/lan_transfer_screen.dart';

class _CloudApi implements CloudBackupApi {
  Uint8List payload = Uint8List(0);
  final uploaded = <Uint8List>[];
  void Function()? beforeDownload;
  @override
  String get sessionScope => 'secure-transfer-test';
  @override
  Future<void> uploadPackage(
      {required CloudBackupSession session,
      required File packageFile,
      String? objectPath}) async {
    final bytes = await packageFile.readAsBytes();
    uploaded.add(bytes);
    payload = bytes;
  }

  @override
  Future<List<int>> downloadPackage(
      {required CloudBackupSession session, String? objectPath}) async {
    beforeDownload?.call();
    return payload;
  }

  @override
  Future<List<CloudBackupRemoteBackup>> listBackups(
          {required CloudBackupSession session, int limit = 5}) async =>
      [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Uses SDK's concrete native implementation, not HttpClient()'s current
// Widget binding override. Only this localhost fixture receives this client.
class _NativeFixtureHttp extends HttpOverrides {}

class _DesktopBackupFixture extends BackupService {
  _DesktopBackupFixture(String path, Directory root, this.crypto)
      : super(
            databaseFileName: path,
            documentsDirectoryProvider: () async => root);
  final NativeCrypto crypto;
  @override
  Future<NativeCrypto> Function() get backupCryptoProvider =>
      () async => crypto;
}

class _PromptBackupFixture extends BackupService {
  _PromptBackupFixture() : super(databaseFileName: 'jiemei.sqlite');
  int imports = 0;
  int scheduleReads = 0;
  int autoReads = 0;
  int snapshotReads = 0;
  @override
  Future<List<BackupSnapshot>> listLocalBackups() async {
    snapshotReads++;
    return const [];
  }

  @override
  Future<BackupSchedule> getBackupSchedule() async {
    scheduleReads++;
    return BackupSchedule.off;
  }

  @override
  Future<BackupResult?> runAutoBackupIfDue() async {
    autoReads++;
    return null;
  }

  @override
  Future<ImportResult> importEncryptedBackupPackage(String path,
      {int? expectedGeneration}) async {
    imports++;
    throw StateError('Fixture import rejected without writing');
  }
}

class _PromptCloudFixture extends CloudBackupService {
  _PromptCloudFixture() : super(api: _CloudApi());
  int sessionReads = 0;
  @override
  Future<CloudBackupSession?> loadSavedSession() async {
    sessionReads++;
    return null;
  }
}

class _PromptLanFixture extends LanTransferService {
  _PromptLanFixture(BackupService backup) : super(backupService: backup);
  int starts = 0;
  int stops = 0;
  @override
  bool get hasActiveSendSession => false;
  @override
  Stream<TransferRequest> get transferRequests => const Stream.empty();
  @override
  Future<SendSession> startSendSession() async {
    starts++;
    throw StateError('Credential cancel fixture must never send');
  }

  @override
  Future<void> stopSendSession() async {
    stops++;
  }
}

// Native crypto is a backup test fixture, no longer an app startup gate.
Future<NativeCrypto> initializeSecurityCrypto() async =>
    NativeCrypto(await SodiumSumoInit.init());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeCrypto crypto;
  late Directory directory;
  final vaults = <VaultSession>[];
  setUpAll(() async {
    final library = Platform.environment['JIEMEI_TEST_SODIUM_DLL'];
    crypto = library == null
        ? await initializeSecurityCrypto()
        : await NativeCrypto.open(libraryPath: library);
  });
  setUp(() async {
    VaultSession.active = null;
    directory =
        await Directory.systemTemp.createTemp('jiemei-secure-transfer-test-');
  });
  tearDown(() async {
    for (final vault in vaults) {
      await vault.dispose();
    }
    vaults.clear();
    VaultSession.active = null;
    await directory.delete(recursive: true);
  });

  Future<VaultSession> fixture(String name, int stock,
      {void Function(String)? validateAccess}) async {
    final root = Directory('${directory.path}/$name');
    await root.create();
    final file = File('${root.path}/jiemei.sqlite');
    final db = AppDatabase.forTesting(NativeDatabase(file));
    final product = await db.into(db.products).insert(ProductsCompanion.insert(
        code: name,
        name: '加密库位照片',
        boxesPerBoard: 40,
        piecesPerBox: 12,
        boxesPerLayer: const Value(8)));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: product,
        actualBatch: 'AB',
        dateBatch: 'D',
        initialBoxes: stock,
        boxesPerBoard: 40,
        boxesPerLayer: const Value(8),
        receivedAt: Value(DateTime(2026, 2, 3))));
    await db.customStatement('UPDATE batches SET location_images=?', [
      jsonEncode(['aW1hZ2U='])
    ]);
    await db.close();
    final vault = VaultSession(
        crypto: crypto,
        root: root,
        databasePath: file.path,
        validateAccess: validateAccess);
    vaults.add(vault);
    VaultSession.active = vault;
    await vault.setup(subject: name, password: 'secure-password-123');
    await vault.writeText(
        File('${root.path}/ai_ocr_config.json'),
        jsonEncode({
          'provider': 'gemini',
          'geminiApiKey': 'api-secret',
          'account': 'forged',
          'expiry': '2099'
        }));
    await vault.writeBytes(File('${root.path}/attachments/photo.png'),
        Uint8List.fromList([1, 2, 3, 4]));
    return vault;
  }

  BackupService service(VaultSession vault) => BackupService(
      databaseFileName: vault.databasePath,
      documentsDirectoryProvider: () async => vault.root);
  int stock(VaultSession vault) {
    final db = vault.openDatabase(vault.databasePath, readOnly: true);
    try {
      return db
          .select('SELECT initial_boxes FROM batches')
          .single['initial_boxes'] as int;
    } finally {
      db.close();
    }
  }

  test('desktop without vault restores mobile cloud backup', () async {
    final source = await fixture('mobile_sender', 580);
    final package = await service(source).createLocalBackup();
    final api = _CloudApi()
      ..payload = await File(package.filePath).readAsBytes();
    VaultSession.active = null;
    final root = await Directory('${directory.path}/desktop').create();
    final target = File('${root.path}/jiemei.sqlite');
    final original = AppDatabase.forTesting(NativeDatabase(target));
    await original.into(original.products).insert(ProductsCompanion.insert(
        code: 'old', name: '原有数据', boxesPerBoard: 40, piecesPerBox: 12));
    await original.close();
    final receiver = _DesktopBackupFixture(target.path, root, crypto);
    final cloud = CloudBackupService(
        api: api, documentsDirectoryProvider: () async => root);
    const login = CloudBackupSession(
        email: 'test@example.test',
        role: CloudBackupRole.admin,
        accessToken: 'fixture');
    final downloaded = await cloud.downloadPackage(session: login);
    final result = await receiver.importSharedBackupPackage(downloaded.path);
    final check = AppDatabase.forTesting(NativeDatabase(target));
    expect((await check.select(check.batches).get()).single.initialBoxes, 580);
    expect((await check.select(check.products).get()).single.code,
        'mobile_sender');
    await check.close();
    final old =
        AppDatabase.forTesting(NativeDatabase(File(result.backupFilePath)));
    expect((await old.select(old.products).get()).single.code, 'old');
    await old.close();
    expect(VaultSession.active, isNull);
    expect(
        jsonDecode(
            await File('${root.path}/ai_ocr_config.json').readAsString()),
        {'provider': 'gemini', 'geminiApiKey': 'api-secret'});
    expect(await File('${root.path}/attachments/photo.png').readAsBytes(),
        [1, 2, 3, 4]);
    await cloud.releaseRestoreDownload(downloaded);
    expect(await downloaded.exists(), false);
    final damaged = Uint8List.fromList(api.payload);
    damaged[damaged.length - 1] ^= 1;
    final bad = File('${directory.path}/damaged.jiemei');
    await bad.writeAsBytes(damaged);
    final before = await target.readAsBytes();
    await expectLater(receiver.importSharedBackupPackage(bad.path),
        throwsA(isA<BackupAuthenticationException>()));
    expect(await target.readAsBytes(), before);
    final desktopPackage = await receiver.createCloudPackage();
    expect(
        PortableBackup.isBuiltInEnvelope(
            await File(desktopPackage.filePath).readAsBytes()),
        isTrue);
    final desktopCloud = CloudBackupService(
        api: api,
        documentsDirectoryProvider: () async => root,
        backupCryptoProvider: () async => crypto);
    await desktopCloud.uploadPackage(
        session: login, packageFile: File(desktopPackage.filePath));
    expect(api.uploaded.length, 1);
    final mobile = await fixture('mobile_roundtrip', 99);
    await service(mobile).importSharedBackupPackage(desktopPackage.filePath);
    expect(stock(mobile), 580);
  });

  void checkDestination(VaultSession vault) {
    final db = vault.openDatabase(vault.databasePath, readOnly: true);
    try {
      final row = db
          .select(
              'SELECT initial_boxes,location_images,received_at,boxes_per_layer FROM batches')
          .single;
      expect(row['initial_boxes'], 580);
      expect(row['boxes_per_layer'], 8);
      expect(
          db
              .select('SELECT boxes_per_layer FROM products')
              .single['boxes_per_layer'],
          8);
      expect(jsonDecode(row['location_images'] as String), ['aW1hZ2U=']);
      expect(row['received_at'],
          DateTime(2026, 2, 3).millisecondsSinceEpoch ~/ 1000);
    } finally {
      db.close();
    }
    expect(
        PortableBackup.isPlainSqlite(
            File(vault.databasePath).readAsBytesSync()),
        false);
  }

  test(
      'local/share/send all JMBK3; independent recipient key/config/identity survive file import without backup code',
      () async {
    final source = await fixture('sender', 580);
    final sender = service(source);
    final local = await sender.createLocalBackup();
    final share = await sender.createSharePackage(snapshotPath: local.filePath);
    final send = await sender.createSendPackage();
    for (final path in [
      local.filePath,
      share.filePath,
      send.databaseFilePath
    ]) {
      expect(PortableBackup.isBuiltInEnvelope(await File(path).readAsBytes()),
          true);
    }
    expect(await File(share.filePath).readAsBytes(),
        await File(local.filePath).readAsBytes());
    expect((await sender.listLocalBackups()).single.filePath, local.filePath);
    final manifest =
        jsonDecode(await File(send.manifestPath).readAsString()) as Map;
    expect(manifest['aiConfigPath'], isNull);
    expect(manifest['databasePath'], 'backup.jiemei');
    await source
        .lock(); // The recipient decrypts via the shared application codec.
    final target = await fixture('recipient', 99);
    final metadata = await target.metadataFile.readAsBytes();
    final localCode = target.backupCode;
    final receiver = service(target);
    final imported = await receiver.importSharedBackupPackage(share.filePath);
    checkDestination(target);
    expect(await target.metadataFile.readAsBytes(), metadata);
    expect(target.subjectId, 'recipient');
    expect(target.backupCode, localCode);
    expect(
        await target
            .readBytes(File('${target.root.path}/attachments/photo.png')),
        [1, 2, 3, 4]);
    expect(
        jsonDecode((await target
            .readText(File('${target.root.path}/ai_ocr_config.json')))!),
        {'provider': 'gemini', 'geminiApiKey': 'api-secret'});
    expect(
        PortableBackup.isEnvelope(
            await File(imported.backupFilePath).readAsBytes()),
        true);
    await receiver.importSharedBackupPackage(share.filePath);
  });

  test(
      'JMBK3 snapshot, local encrypted extraction alias, self-import rejection',
      () async {
    final source = await fixture('rescue_sender', 580);
    final db = source.openDatabase(source.databasePath);
    late final Uint8List rescue;
    try {
      rescue = await AppBackupCodec(crypto).encodeSnapshot(db);
    } finally {
      db.close();
    }
    final file = File('${directory.path}/migration-recovery.jiemei');
    await file.writeAsBytes(rescue);
    final target = await fixture('rescue_receiver', 99);
    final receiver = service(target);
    final local = await receiver.extractDatabaseFromSharePackage(
      file.path,
      expectedGeneration: target.generation,
    );
    expect(PortableBackup.isPlainSqlite(await local.readAsBytes()), false);
    await receiver.importDatabaseFromPath(local.path,
        expectedGeneration: target.generation);
    checkDestination(target);
    await expectLater(
        receiver.importDatabaseFromPath(target.databasePath), throwsStateError);
    expect(stock(target), 580);
    final alias = await receiver.extractDatabaseFromSharePackage(local.path);
    await receiver.importDatabaseFromPath(alias.path);
    checkDestination(target);
    await local.parent.delete(recursive: true);
    await alias.parent.delete(recursive: true);
  });

  test('tampered/truncated/forged-inner JMBK3 never overwrites destination',
      () async {
    final source = await fixture('bad_sender', 580);
    final share = await service(source).createSharePackage();
    final bytes = await File(share.filePath).readAsBytes();
    final target = await fixture('bad_receiver', 99);
    final receiver = service(target);
    final metadata = await target.metadataFile.readAsBytes();
    final tampered = Uint8List.fromList(bytes)..[bytes.length - 1] ^= 1;
    for (final data in [
      tampered,
      bytes.sublist(0, bytes.length - 1),
      await AppBackupCodec(crypto)
          .encode(Uint8List.fromList(utf8.encode('not a snapshot')))
    ]) {
      final invalid = File('${directory.path}/invalid.jiemei');
      await invalid.writeAsBytes(data);
      await expectLater(
          receiver.importSharedBackupPackage(invalid.path), throwsA(anything));
      expect(stock(target), 99);
    }
    expect(await target.metadataFile.readAsBytes(), metadata);
    expect(await receiver.listLocalBackups(), isEmpty);
    await target.lock();
    await expectLater(receiver.createLocalBackup(), throwsStateError);
    await expectLater(
        receiver.importSharedBackupPackage(share.filePath), throwsStateError);
    VaultSession.active = null;
    await expectLater(
        receiver.importSharedBackupPackage(share.filePath), throwsStateError);
    await expectLater(
        receiver.createSharePackage(snapshotPath: target.databasePath),
        throwsA(anything));
  });

  test(
      'explicit legacy ZIP uses RAM SQLite then encrypted destination and export',
      () async {
    final root = Directory('${directory.path}/plain');
    await root.create();
    final plain = File('${root.path}/jiemei.sqlite');
    final db = AppDatabase.forTesting(NativeDatabase(plain));
    await db.customSelect('SELECT 1').get();
    await db.close();
    final databaseBytes = await plain.readAsBytes();
    final manifest = utf8.encode(
        jsonEncode({'type': 'jiemei-backup-share', 'sqliteSchemaVersion': 28}));
    final config = utf8.encode(
        jsonEncode({'provider': 'gemini', 'license': true, 'expiry': '2099'}));
    final archive = Archive()
      ..addFile(ArchiveFile('manifest.json', manifest.length, manifest))
      ..addFile(
          ArchiveFile('jiemei.sqlite', databaseBytes.length, databaseBytes))
      ..addFile(ArchiveFile('ai_ocr_config.json', config.length, config));
    final zip = File('${directory.path}/legacy.jiemei');
    await zip.writeAsBytes(ZipEncoder().encode(archive));
    final target = await fixture('legacy_receiver', 99);
    final receiver = service(target);
    await receiver.importSharedBackupPackage(zip.path);
    expect(
        PortableBackup.isPlainSqlite(
            await File(target.databasePath).readAsBytes()),
        false);
    final originalMetadata = await target.metadataFile.readAsBytes();
    final oldSqlite = File('${target.root.path}/backups/internal-old.sqlite');
    await target.writeBytes(oldSqlite, databaseBytes);
    final oldZip = File('${target.root.path}/backups/internal-old.zip');
    await target.writeBytes(oldZip, await zip.readAsBytes());
    expect(VaultSession.isEncryptedFile(await oldSqlite.readAsBytes()), true);
    await receiver.restoreBackupSnapshot(oldSqlite.path);
    await receiver.restoreBackupSnapshot(oldZip.path);
    final protectedShare =
        await receiver.createSharePackage(snapshotPath: oldZip.path);
    expect(
        PortableBackup.isEnvelope(
            await File(protectedShare.filePath).readAsBytes()),
        true);
    expect(await target.metadataFile.readAsBytes(), originalMetadata);
    final migrated =
        await receiver.createSharePackage(snapshotPath: plain.path);
    expect(
        PortableBackup.isEnvelope(await File(migrated.filePath).readAsBytes()),
        true);
    expect(
        jsonDecode((await target
            .readText(File('${target.root.path}/ai_ocr_config.json')))!),
        {'provider': 'gemini'});
  });

  test(
      'cloud transports unchanged encrypted bytes; stale generation and locked saved-session fail closed',
      () async {
    final source = await fixture('cloud_sender', 580);
    final share = await service(source).createSharePackage();
    final api = _CloudApi();
    final cloud = CloudBackupService(
        api: api, documentsDirectoryProvider: () async => source.root);
    const login = CloudBackupSession(
        email: 'admin@example.test',
        role: CloudBackupRole.admin,
        accessToken: 'test-token');
    await cloud.uploadPackage(
        session: login, packageFile: File(share.filePath));
    expect(api.uploaded.length, 1);
    expect(api.uploaded.first, await File(share.filePath).readAsBytes());
    final target = await fixture('cloud_receiver', 99);
    final receiverCloud = CloudBackupService(
        api: api, documentsDirectoryProvider: () async => target.root);
    final downloaded = await receiverCloud.downloadPackage(session: login);
    expect(await downloaded.readAsBytes(), api.payload);
    await service(target).importSharedBackupPackage(downloaded.path);
    checkDestination(target);
    api.beforeDownload = () {
      target.generation++;
    };
    await expectLater(
        receiverCloud.downloadPackage(session: login), throwsStateError);
    final saved = File('${target.root.path}/cloud_backups/session.json');
    await target.writeText(saved,
        jsonEncode({'sessionScope': api.sessionScope, ...login.toJson()}));
    final savedBytes = await saved.readAsBytes();
    await target.lock();
    await expectLater(receiverCloud.loadSavedSession(), throwsStateError);
    expect(await saved.readAsBytes(), savedBytes);
  });

  test('expired authorization and stale import generation fail closed',
      () async {
    var expired = false;
    final vault = await fixture('expired_receiver', 99, validateAccess: (_) {
      if (expired) throw StateError('授权已到期');
    });
    final backup = service(vault);
    expired = true;
    await expectLater(backup.createLocalBackup(), throwsStateError);
    await expectLater(backup.createSharePackage(), throwsStateError);
    await expectLater(backup.createSendPackage(), throwsStateError);
    expired = false;
    final share = await backup.createSharePackage();
    final generation = vault.generation;
    vault.generation++;
    await expectLater(
        backup.importEncryptedBackupPackage(share.filePath,
            expectedGeneration: generation),
        throwsStateError);
    expect(stock(vault), 99);
  });

  test('LAN JMBK3 receive imports without recovery-code prompt', () async {
    debugPrint('LAN_FIXTURE_V2 native HTTP begin');
    final bindingOverride = HttpOverrides.current;
    final source = await fixture('lan_sender', 580);
    final share = await service(source).createSharePackage();
    final bytes = await File(share.filePath).readAsBytes();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/manifest') {
        request.response.write(jsonEncode({
          'type': 'jiemei-transfer',
          'version': 2,
          'databasePath': 'backup.jiemei',
          'aiConfigPath': null
        }));
      } else {
        request.response.add(bytes);
      }
      await request.response.close();
    });
    try {
      final target = await fixture('lan_receiver', 99);
      final lan = LanTransferService(
          backupService: service(target),
          httpClientFactory: () => _NativeFixtureHttp().createHttpClient(null)
            ..connectionTimeout = const Duration(seconds: 5)
            ..findProxy = (_) => 'DIRECT',
          tempDirectoryProvider: () async => directory);
      final result = await lan
          .receiveEncrypted(
              () => lan.receiveFromSender(
                  baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
                  pairingCode: '123456'),
              expectedGeneration: target.generation)
          .timeout(const Duration(seconds: 30));
      expect(HttpOverrides.current, same(bindingOverride));
      checkDestination(target);
      expect(
          PortableBackup.isEnvelope(
              await File(result.importedFromPath).readAsBytes()),
          true);
    } finally {
      await server.close(force: true);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets(
      'file confirmation proceeds without credential prompt and preserves data on failure',
      (tester) async {
    // Native database/crypto/filesystem futures run outside FakeAsync. UI reads
    // use deterministic fixtures, so loading spinners cannot keep settling alive.
    debugPrint('CREDENTIAL_FIXTURE_V2 begin real IO');
    final target = (await tester.runAsync(() =>
        fixture('ui_receiver', 99).timeout(const Duration(seconds: 30))))!;
    debugPrint('CREDENTIAL_FIXTURE_V2 real IO ready');
    final backup = _PromptBackupFixture();
    final cloud = _PromptCloudFixture();
    final lan = _PromptLanFixture(backup);
    var prepared = 0;
    await tester.pumpWidget(MaterialApp(
      home: LanTransferScreen(
        databasePath: target.databasePath,
        backupService: backup,
        cloudBackupService: cloud,
        lanTransferService: lan,
        initialImportPath: 'backup-fixture.jiemei',
        onPrepareImport: () async {
          prepared++;
        },
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('导入备份文件'), findsOneWidget);
    expect(prepared, 0);
    expect(backup.imports, 0);
    await tester.tap(find.text('确认导入'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('backup-recovery-code')), findsNothing);
    expect(find.text('备份恢复码'), findsNothing);
    expect(prepared, 1);
    expect(backup.imports, 1);
    expect(stock(target), 99);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(lan.stops, 1);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
