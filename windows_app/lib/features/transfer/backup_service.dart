import 'dart:convert';
import 'dart:typed_data';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:sodium/sodium_sumo.dart' show SecureKey;
import 'package:qrscan_windows/features/update/windows_version.dart';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

typedef DocumentsDirectoryProvider = Future<Directory> Function();
typedef DatabaseDirectoryProvider = Future<Directory> Function();
typedef NowProvider = DateTime Function();
typedef RandomIntProvider = int Function(int max);

enum BackupReason {
  manual('manual'),
  autoDaily('auto_daily'),
  autoWeekly('auto_weekly'),
  beforeReset('before_reset'),
  beforeImport('before_import'),
  beforeRestore('before_restore');

  const BackupReason(this.value);
  final String value;
}

enum BackupSchedule {
  off('off'),
  daily('daily'),
  weekly('weekly');

  const BackupSchedule(this.value);
  final String value;

  static BackupSchedule fromValue(String? value) {
    return BackupSchedule.values.firstWhere(
      (item) => item.value == value,
      orElse: () => BackupSchedule.off,
    );
  }
}

class BackupService {
  const BackupService({
    required this.databaseFileName,
    this.documentsDirectoryProvider,
    this.databaseDirectoryProvider,
    this.nowProvider,
    this.randomIntProvider,
    this.appVersion = defaultAppVersion,
    this.sqliteSchemaVersion = currentSqliteSchemaVersion,
    this.backupCryptoProvider,
  });

  final String databaseFileName;

  // Local storage may use an absolute desktop path. Portable package entries
  // must contain only the leaf name, never the sender/receiver machine path.
  String get _packageDatabaseName => _portableName(databaseFileName);
  String _portableName(String name) =>
      p.posix.basename(p.windows.basename(name));
  final DocumentsDirectoryProvider? documentsDirectoryProvider;
  final DatabaseDirectoryProvider? databaseDirectoryProvider;
  final NowProvider? nowProvider;
  final RandomIntProvider? randomIntProvider;
  final String appVersion;
  final int sqliteSchemaVersion;
  final Future<NativeCrypto> Function()? backupCryptoProvider;
  static const int maxSnapshotCount = 90;
  static const String aiConfigFileName = 'ai_ocr_config.json';
  static const String defaultAppVersion = windowsVersion;
  static const int currentSqliteSchemaVersion = 29;
  static const Duration dailyAutoBackupInterval = Duration(hours: 24);
  static const Duration weeklyAutoBackupInterval = Duration(days: 7);

  /// One-shot credential for callers that retain the original import API.
  /// Cleared BEFORE import starts; never persisted or substituted with local code.
  Future<File> stageLegacyInputBytes(Uint8List bytes, String outputPath,
      {int? expectedGeneration}) async {
    final session = _activeSession(expectedGeneration: expectedGeneration);
    if (session == null) throw StateError('旧包暂存需要已解锁的安全会话');
    if (bytes.length > PortableBackup.maximumBytes) throw StateError('旧包过大');
    return _reencryptLegacyBytes(bytes, File(outputPath), session);
  }

  VaultSession? _activeSession({int? expectedGeneration}) {
    final session = VaultSession.active;
    if (session == null) {
      if (expectedGeneration != null) throw StateError('安全会话已改变，请重新操作');
      return null; // Existing injected tests / explicit plaintext legacy only.
    }
    session.requireUnlocked();
    if (expectedGeneration != null &&
        session.generation != expectedGeneration) {
      throw StateError('安全会话已改变，请重新操作');
    }
    return session;
  }

  void _guardSession(VaultSession? session, int? generation) {
    if (!identical(VaultSession.active, session) ||
        session?.generation != generation) {
      throw StateError('安全会话已改变，请重新操作');
    }
    session?.requireUnlocked();
  }

  void _requirePlainFixture(File file) {
    final handle = file.openSync();
    try {
      if (!PortableBackup.isPlainSqlite(handle.readSync(16))) {
        throw InvalidImportDatabaseException(file.path);
      }
    } finally {
      handle.closeSync();
    }
  }

  sqlite.Database _openDatabase(File file, {bool readOnly = false}) {
    final session = _activeSession();
    if (session != null) {
      try {
        return session.openDatabase(file.path, readOnly: readOnly);
      } catch (_) {
        throw StateError('加密资料库无法打开');
      }
    }
    _requirePlainFixture(file);
    return sqlite.sqlite3.open(file.path,
        mode: readOnly ? sqlite.OpenMode.readOnly : sqlite.OpenMode.readWrite);
  }

  void _attachIncoming(sqlite.Database db, File incoming) {
    final session = _activeSession();
    try {
      if (session == null) {
        _requirePlainFixture(incoming);
        db.execute('ATTACH DATABASE ? AS incoming;', [incoming.path]);
      } else {
        session.withKey((key) => key.runUnlockedSync((bytes) {
              final hex =
                  bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
              db.execute("ATTACH DATABASE ? AS incoming KEY \"x'$hex'\";",
                  [incoming.path]);
            }));
      }
    } catch (_) {
      // SqliteException.causingStatement may contain KEY; never propagate it.
      throw StateError('导入资料库连接失败');
    }
  }

  Future<bool> _isBuiltInPackage(String path) async {
    final incoming = await _resolveIncomingFile(path);
    if (incoming == null) throw ImportSourceMissingException(path);
    return PortableBackup.isBuiltInEnvelope(await _boundedBytes(incoming));
  }

  Future<Uint8List> _boundedBytes(File file) async {
    if (await file.length() > PortableBackup.maximumBytes + 16 * 1024 * 1024) {
      throw InvalidImportDatabaseException(file.path);
    }
    final output = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (chunk.length >
          PortableBackup.maximumBytes + 16 * 1024 * 1024 - output.length) {
        throw InvalidImportDatabaseException(file.path);
      }
      output.add(chunk);
    }
    final bytes = output.takeBytes();
    if (!VaultSession.isEncryptedFile(bytes)) return bytes;
    final session = _activeSession();
    if (session == null) throw StateError('历史加密备份需要已解锁的安全会话');
    final generation = session.generation;
    final payload = await SecurityFiles.readBytes(
        file); // JMF1 authenticated in memory, path-bound to local vault.
    _guardSession(session, generation);
    if (payload.length > PortableBackup.maximumBytes + 16 * 1024 * 1024) {
      throw StateError('历史备份过大');
    }
    return payload;
  }

  Future<void> _publishEncrypted(File target, Uint8List bytes,
      VaultSession session, int generation) async {
    if (!PortableBackup.isEnvelope(bytes)) throw StateError('拒绝导出非加密备份');
    _guardSession(session, generation);
    await target.parent.create(recursive: true);
    final stage = await target.parent.createTemp('.jiemei-publish-');
    try {
      final file = File(p.join(stage.path, 'package.jiemei'));
      await file.writeAsBytes(bytes, flush: true);
      _guardSession(session, generation);
      CipherDatabase.publishNoReplace(file, target.path);
    } finally {
      await stage.delete(recursive: true);
    }
  }

  Future<Map<String, Uint8List>> _readPortableAttachments(
      VaultSession session, int generation) async {
    final directory = Directory(p.join(session.root.path, 'attachments'));
    if (await FileSystemEntity.type(directory.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw StateError('附件目录不能是链接');
    }
    if (!await directory.exists()) {
      return const {};
    }
    final files = <String, Uint8List>{};
    var total = 0;
    await for (final entity in directory.list(followLinks: false)) {
      _guardSession(session, generation);
      if (entity is! File) throw StateError('附件目录包含不支持的项目');
      if (await entity.length() > PortableBackup.maximumBytes) {
        throw StateError('附件过大');
      }
      final bytes = await session.readBytes(entity);
      _guardSession(session, generation);
      total += bytes.length;
      if (total > PortableBackup.maximumBytes || files.length >= 253) {
        throw StateError('附件过大');
      }
      files['attachments/${p.basename(entity.path)}'] = bytes;
    }
    return files;
  }

  Future<Uint8List> _encodePortable(
      File source, VaultSession session, int generation,
      {String? configOverride}) async {
    _guardSession(session, generation);
    final configFile = await _aiConfigFile();
    if (await configFile.exists() &&
        await configFile.length() > PortableBackup.maximumConfigBytes + 1024) {
      throw StateError('AI配置过大');
    }
    final config = configOverride ?? await session.readText(configFile);
    final attachments = await _readPortableAttachments(session, generation);
    _guardSession(session, generation);
    final encoded =
        await AppBackupCodec(session.crypto).encodePayload((snapshotKey) async {
      _guardSession(session, generation);
      final temporary =
          await Directory.systemTemp.createTemp('jiemei-portable-');
      try {
        _guardSession(session, generation);
        final snapshot = File(p.join(temporary.path, 'snapshot.sqlite'));
        final db = _openDatabase(source);
        late final int schema;
        try {
          schema = db.select('PRAGMA user_version').first.values.first as int;
          CipherDatabase.exportSnapshot(db, snapshot.path, snapshotKey);
        } finally {
          db.close();
        }
        final bytes = await _boundedBytes(snapshot);
        _guardSession(session, generation);
        return PortableBackup(
                snapshot: bytes,
                schemaVersion: schema,
                appVersion: appVersion,
                config: config,
                attachments: attachments)
            .encode();
      } finally {
        await temporary.delete(recursive: true);
      }
    });
    _guardSession(session, generation);
    return encoded;
  }

  Future<BackupResult> _createEncryptedLocalBackup(
      VaultSession session, BackupReason reason) async {
    final generation = session.generation;
    final now = (nowProvider ?? DateTime.now)();
    final source = await _databaseFile();
    if (!await source.exists()) throw BackupSourceMissingException(source.path);
    final directory =
        Directory(p.join((await _documentsDirectory()).path, 'backups'));
    await directory.create(recursive: true);
    final unique =
        await directory.createTemp('jiemei-backup-${_fileStamp(now)}-');
    final name = 'jiemei-backup-${_fileStamp(now)}.jiemei';
    final file = File(p.join(unique.path, name));
    await _publishEncrypted(
        file,
        await _encodePortable(source, session, generation),
        session,
        generation);
    final info = File(p.setExtension(file.path, '.backup_info.json'));
    _guardSession(session, generation);
    await session.writeText(
        info,
        jsonEncode(
            {'createdAt': now.toIso8601String(), 'reason': reason.value}));
    _guardSession(session, generation);
    await _pruneBackupsByCount(maxCount: maxSnapshotCount);
    return BackupResult(
        fileName: name,
        filePath: file.path,
        infoPath: info.path,
        note: '已生成加密备份；手机和电脑可直接导入。');
  }

  Future<SharePackageResult> _createEncryptedShare(
      VaultSession session, String? snapshotPath) async {
    final generation = session.generation;
    final now = (nowProvider ?? DateTime.now)();
    final source =
        snapshotPath == null ? await _databaseFile() : File(snapshotPath);
    if (!await source.exists()) throw BackupSourceMissingException(source.path);
    late final Uint8List bytes;
    if (snapshotPath == null) {
      bytes = await _encodePortable(source, session, generation);
    } else {
      final input = await _boundedBytes(source);
      _guardSession(session, generation);
      if (PortableBackup.isEnvelope(input)) {
        bytes = input; // Preserve entire authenticated backup envelope.
      } else if (PortableBackup.isPlainSqlite(input) ||
          PortableBackup.isZip(input)) {
        final temporary =
            await Directory.systemTemp.createTemp('jiemei-history-share-');
        try {
          Uint8List database = input;
          String? config;
          if (PortableBackup.isZip(input)) {
            final archive = _decodeLegacyArchive(input);
            final manifestFile =
                archive.files.singleWhere((f) => f.name == 'manifest.json');
            final manifest =
                jsonDecode(utf8.decode(_archiveContentBytes(manifestFile)));
            if (manifest is! Map<String, dynamic> ||
                manifest['type'] != 'jiemei-backup-share') {
              throw InvalidImportDatabaseException(source.path);
            }
            _checkManifestCompatibility(manifest);
            database = Uint8List.fromList(_archiveContentBytes(archive.files
                .singleWhere((f) => f.name == _packageDatabaseName)));
            for (final file in archive.files) {
              if (file.name == aiConfigFileName) {
                config = PortableBackup.sanitizeConfig(
                    utf8.decode(_archiveContentBytes(file)));
              }
            }
          } else {
            final oldConfig = File(p.join(source.parent.path,
                '${p.basenameWithoutExtension(source.path)}.$aiConfigFileName'));
            if (await oldConfig.exists()) {
              config = await SecurityFiles.readText(oldConfig);
            }
          }
          _guardSession(session, generation);
          final local = _reencryptLegacyBytes(
              database, File(p.join(temporary.path, 'local.sqlite')), session);
          bytes = await _encodePortable(local, session, generation,
              configOverride: config);
        } finally {
          await temporary.delete(recursive: true);
        }
      } else {
        bytes = await _encodePortable(source, session,
            generation); // Verified local current-K SQLite alias only.
      }
    }
    final directory =
        Directory(p.join((await _documentsDirectory()).path, 'shares'));
    await directory.create(recursive: true);
    final unique = await directory.createTemp('${_fileStamp(now)}-');
    final name = 'jiemei-backup-${_fileStamp(now)}.jiemei';
    final file = File(p.join(unique.path, name));
    await _publishEncrypted(file, bytes, session, generation);
    return SharePackageResult(
        fileName: name, filePath: file.path, createdAt: now);
  }

  Future<SendPackageResult> _createEncryptedSend(VaultSession session) async {
    final generation = session.generation;
    final now = (nowProvider ?? DateTime.now)();
    final directory =
        Directory(p.join((await _documentsDirectory()).path, 'transfers'));
    await directory.create(recursive: true);
    final unique = await directory.createTemp('${_fileStamp(now)}-');
    final file = File(p.join(unique.path, 'backup.jiemei'));
    final source = await _databaseFile();
    if (!await source.exists()) throw BackupSourceMissingException(source.path);
    await _publishEncrypted(
        file,
        await _encodePortable(source, session, generation),
        session,
        generation);
    final pairingCode = _generatePairingCode();
    final manifest = File(p.join(unique.path, 'transfer_manifest.json'));
    _guardSession(session, generation);
    await manifest.writeAsString(
        jsonEncode({
          'type': 'jiemei-transfer',
          'version': 2,
          'databaseFileName': 'backup.jiemei',
          'databasePath': 'backup.jiemei',
          'aiConfigPath': null,
          'pairingCode': pairingCode
        }),
        flush: true);
    _guardSession(session, generation);
    return SendPackageResult(
        packageDirectoryPath: unique.path,
        databaseFilePath: file.path,
        manifestPath: manifest.path,
        pairingCode: pairingCode);
  }

  Future<T> _readPortable<T>(
      File incoming,
      VaultSession? session,
      int? generation,
      Future<T> Function(File database, PortableBackup portable)
          consume) async {
    final encoded = await _boundedBytes(incoming);
    _guardSession(session, generation);
    if (session == null) {
      final target = await _databaseFile();
      if (!await target.exists()) {
        throw BackupSourceMissingException(target.path);
      }
      final handle = await target.open();
      try {
        if (!PortableBackup.isPlainSqlite(await handle.read(16))) {
          throw StateError('本机加密资料库尚未解锁，未更改资料');
        }
      } finally {
        await handle.close();
      }
      _guardSession(session, generation);
    }
    Future<T> consumePayload(Uint8List payload, SecureKey snapshotKey) async {
      _guardSession(session, generation);
      final archive = PortableBackup.isArchive(payload);
      PortableBackup? portable = archive
          ? PortableBackup.decode(payload, maximumSchema: sqliteSchemaVersion)
          : null;
      if (!archive &&
          (payload.length < 16 || PortableBackup.isPlainSqlite(payload))) {
        throw InvalidImportDatabaseException(incoming.path);
      }
      final temporary =
          await Directory.systemTemp.createTemp('jiemei-portable-import-');
      try {
        final snapshot = File(p.join(temporary.path, 'snapshot.sqlite'));
        await snapshot.writeAsBytes(portable?.snapshot ?? payload,
            flush: true); // SQLCipher ciphertext ONLY.
        _guardSession(session, generation);
        final db = CipherDatabase.open(snapshot.path, snapshotKey);
        final local = File(p.join(temporary.path, 'local.sqlite'));
        try {
          final schema =
              db.select('PRAGMA user_version').first.values.first as int;
          if (schema < 1) {
            throw InvalidImportDatabaseException(incoming.path);
          }
          if (schema > sqliteSchemaVersion) {
            throw IncompatibleBackupVersionException(
                backupSqliteSchemaVersion: schema,
                currentSqliteSchemaVersion: sqliteSchemaVersion);
          }
          portable ??= PortableBackup(
              snapshot: payload, schemaVersion: schema, appVersion: appVersion);
          if (schema != portable.schemaVersion ||
              db.select('PRAGMA integrity_check').first.values.first != 'ok') {
            throw InvalidImportDatabaseException(incoming.path);
          }
          if (session != null) {
            session.withKey(
                (key) => CipherDatabase.exportSnapshot(db, local.path, key));
          } else {
            // Desktop deliberately has no local vault. Authenticate the shared
            // backup first, then export into its existing SQLite storage format.
            db.execute(
                "ATTACH DATABASE ? AS desktop_restore KEY ''", [local.path]);
            try {
              db.select("SELECT sqlcipher_export('desktop_restore')");
              db.execute('PRAGMA desktop_restore.user_version = $schema');
            } finally {
              db.execute('DETACH DATABASE desktop_restore');
            }
          }
        } finally {
          db.close();
        }
        _guardSession(session, generation);
        return await consume(local, portable);
      } finally {
        await temporary.delete(recursive: true);
      }
    }

    if (!PortableBackup.isBuiltInEnvelope(encoded)) {
      throw InvalidImportDatabaseException(incoming.path);
    }
    final crypto = session?.crypto ??
        await (backupCryptoProvider?.call() ?? NativeCrypto.open());
    _guardSession(session, generation);
    return AppBackupCodec(crypto).readPayload(encoded, consumePayload);
  }

  Future<File> _importOutput(String? path, String? name) async {
    final directory = path == null
        ? await Directory.systemTemp.createTemp('jiemei-import-output-')
        : Directory(path);
    await directory.create(recursive: true);
    return File(
            p.join(directory.path, _portableName(name ?? _packageDatabaseName)))
        .absolute;
  }

  Future<File> _extractPortable(File incoming, VaultSession session,
          int generation, String? directory, String? name) =>
      _readPortable(incoming, session, generation, (local, portable) async {
        final file = await _importOutput(directory, name);
        if (p.equals(file.path, incoming.absolute.path)) {
          throw StateError('拒绝覆盖原备份');
        }
        _guardSession(session, generation);
        CipherDatabase.publishNoReplace(local, file.path);
        return file;
      });

  /// Plain legacy ZIP SQLite exists only in RAM, never in a disk temporary file.
  File _reencryptLegacyBytes(
      Uint8List bytes, File destination, VaultSession session) {
    if (!PortableBackup.isPlainSqlite(bytes)) {
      throw InvalidImportDatabaseException(destination.path);
    }
    final vfs = sqlite.InMemoryFileSystem(
        name: 'jiemei-legacy-${DateTime.now().microsecondsSinceEpoch}');
    sqlite.sqlite3.registerVirtualFileSystem(vfs);
    sqlite.Database? source;
    sqlite.Database? memory;
    try {
      final opened = vfs.xOpen(sqlite.Sqlite3Filename('/snapshot.sqlite'),
          sqlite.SqlFlag.SQLITE_OPEN_CREATE);
      opened.file.xWrite(bytes, 0);
      opened.file.xClose();
      source = sqlite.sqlite3.open('/snapshot.sqlite',
          vfs: vfs.name, mode: sqlite.OpenMode.readOnly);
      memory = sqlite.sqlite3.copyIntoMemory(source);
      source.close();
      source = null;
      memory.execute('PRAGMA temp_store = MEMORY');
      session.withKey((key) => CipherDatabase.exportSnapshot(
          memory!, destination.absolute.path, key));
      return destination;
    } catch (_) {
      throw InvalidImportDatabaseException(destination.path);
    } finally {
      memory?.close();
      source?.close();
      sqlite.sqlite3.unregisterVirtualFileSystem(vfs);
      for (final buffer in vfs.fileData.values) {
        if (buffer != null) buffer.fillRange(0, buffer.length, 0);
      }
      vfs.fileData.clear();
    }
  }

  Archive _decodeLegacyArchive(Uint8List bytes) {
    final files = PortableBackup.readLegacyZip(bytes, _packageDatabaseName);
    final archive = Archive();
    for (final e in files.entries) {
      archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
    }
    return archive;
  }

  Future<ImportResult> _importPrepared(
      File incoming, String sourcePath, VaultSession? session, int? generation,
      {String? config, PortableBackup? portable}) async {
    _guardSession(session, generation);
    _checkDatabaseCompatibility(incoming, sourcePath);
    final target = await _databaseFile();
    if (!await target.exists()) throw BackupSourceMissingException(target.path);
    final sourcePathResolved = await incoming.resolveSymbolicLinks();
    final targetPathResolved = await target.resolveSymbolicLinks();
    if (p.equals(
        Platform.isWindows
            ? sourcePathResolved.toLowerCase()
            : sourcePathResolved,
        Platform.isWindows
            ? targetPathResolved.toLowerCase()
            : targetPathResolved)) {
      throw StateError('不能把当前资料库导入自身');
    }
    _guardSession(session, generation);
    final backup = await createLocalBackup(reason: BackupReason.beforeImport);
    _guardSession(session, generation);
    try {
      _overwriteBusinessTables(target: target, incoming: incoming);
      if (config != null) {
        final file = await _aiConfigFile();
        _guardSession(session, generation);
        await SecurityFiles.writeText(
            file, PortableBackup.sanitizeConfig(config));
      }
      if (portable != null) {
        final root = session?.root ?? await _documentsDirectory();
        final attachmentDirectory = Directory(p.join(root.path, 'attachments'));
        if (await FileSystemEntity.type(attachmentDirectory.path,
                followLinks: false) ==
            FileSystemEntityType.link) {
          throw StateError('附件目录不能是链接');
        }
        for (final e in portable.attachments.entries) {
          _guardSession(session, generation);
          await SecurityFiles.writeBytes(
              File(p.join(root.path, e.key)), e.value);
        }
      }
      _guardSession(session, generation);
      return ImportResult(
          importedFromPath: sourcePath,
          backupFilePath: backup.filePath,
          backupFileName: backup.fileName);
    } catch (_) {
      throw ImportDatabaseFailedException(StateError('业务数据导入失败'));
    }
  }

  BackupDraft createLocalBackupDraft() {
    final now = (nowProvider ?? DateTime.now)();
    final stamp = _fileStamp(now);
    return BackupDraft(
      databasePath: databaseFileName,
      fileName:
          'jiemei-backup-$stamp.${VaultSession.active == null ? 'sqlite' : 'jiemei'}',
      note: '本地备份入口保留在数据备份页面，避免与首页入口重复。',
    );
  }

  Future<BackupResult> createLocalBackup({
    BackupReason reason = BackupReason.manual,
  }) async {
    final session = _activeSession();
    if (session != null) return _createEncryptedLocalBackup(session, reason);
    final now = (nowProvider ?? DateTime.now)();
    final documentsDir = await _documentsDirectory();
    final source = await _databaseFile();
    if (!await source.exists()) {
      throw BackupSourceMissingException(source.path);
    }

    final backupDir = Directory(p.join(documentsDir.path, 'backups'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final stamp = _fileStamp(now);
    final backupFileName = 'jiemei-backup-$stamp.sqlite';
    final backupFile = File(p.join(backupDir.path, backupFileName));
    _requirePlainFixture(source);
    await source.copy(backupFile.path);
    final aiConfigSource = await _aiConfigFile();
    final aiConfigBackupPath = p.join(
      backupDir.path,
      'jiemei-backup-$stamp.$aiConfigFileName',
    );
    String? copiedAiConfigPath;
    if (await aiConfigSource.exists()) {
      await SecurityFiles.readText(aiConfigSource);
      final copied = await aiConfigSource.copy(aiConfigBackupPath);
      copiedAiConfigPath = copied.path;
    }

    final infoFileName = 'jiemei-backup-$stamp.backup_info.json';
    final infoFile = File(p.join(backupDir.path, infoFileName));
    await infoFile.writeAsString(
      jsonEncode({
        'createdAt': now.toIso8601String(),
        'databaseFileName': databaseFileName,
        'sourceDatabasePath': source.path,
        'backupDatabasePath': backupFile.path,
        'backupAiConfigPath': copiedAiConfigPath,
        'reason': reason.value,
      }),
    );

    final result = BackupResult(
      fileName: backupFileName,
      filePath: backupFile.path,
      infoPath: infoFile.path,
      note: '备份已生成，可用于数据备份接收端导入。',
    );
    await _pruneBackupsByCount(maxCount: maxSnapshotCount);
    return result;
  }

  Future<List<BackupSnapshot>> listLocalBackups() async {
    final documentsDir = await _documentsDirectory();
    final backupDir = Directory(p.join(documentsDir.path, 'backups'));
    if (!await backupDir.exists()) {
      return const [];
    }

    final snapshots = <BackupSnapshot>[];
    await for (final entity
        in backupDir.list(recursive: true, followLinks: false)) {
      if (entity is! File ||
          !{'.sqlite', '.zip', '.jiemei'}.contains(p.extension(entity.path))) {
        continue;
      }
      final stat = await entity.stat();
      final fileName = p.basename(entity.path);
      final infoPath = p.setExtension(entity.path, '.backup_info.json');
      final infoFile = File(infoPath);
      DateTime createdAt = stat.modified;
      var reason = BackupReason.manual;
      if (await infoFile.exists()) {
        try {
          final content =
              jsonDecode(await SecurityFiles.readText(infoFile) ?? '{}');
          if (content is Map<String, dynamic>) {
            final parsed =
                DateTime.tryParse(content['createdAt'] as String? ?? '');
            if (parsed != null) {
              createdAt = parsed;
            }
            reason = BackupReason.values.firstWhere(
              (item) => item.value == (content['reason'] as String? ?? ''),
              orElse: () => BackupReason.manual,
            );
          }
        } catch (_) {
          // A damaged metadata file should not hide a valid backup snapshot.
        }
      }
      snapshots.add(
        BackupSnapshot(
          fileName: fileName,
          filePath: entity.path,
          infoPath: await infoFile.exists() ? infoFile.path : null,
          createdAt: createdAt,
          sizeBytes: stat.size,
          reason: reason,
        ),
      );
    }
    snapshots.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return snapshots;
  }

  Future<ImportResult> restoreBackupSnapshot(String backupPath,
      {int? expectedGeneration}) {
    final aiConfigPath = p.join(
      p.dirname(backupPath),
      '${p.basenameWithoutExtension(backupPath)}.$aiConfigFileName',
    );
    return importDatabaseFromPath(
      backupPath,
      incomingAiConfigPath: aiConfigPath,
      expectedGeneration: expectedGeneration,
    );
  }

  Future<void> deleteBackupSnapshot(String backupPath) async {
    final backupFile = File(backupPath);
    if (await backupFile.exists()) {
      await backupFile.delete();
    }
    final infoFile = File(p.setExtension(backupPath, '.backup_info.json'));
    if (await infoFile.exists()) {
      await infoFile.delete();
    }
  }

  Future<int> cleanupBackupsByCount({int keepLatest = 30}) async {
    return _pruneBackupsByCount(maxCount: keepLatest);
  }

  Future<BackupSchedule> getBackupSchedule() async {
    final file = await _backupSettingsFile();
    if (!await file.exists()) {
      return BackupSchedule.off;
    }
    try {
      final content = jsonDecode(
          await SecurityFiles.readText(file).then((text) => text ?? '{}'));
      if (content is Map<String, dynamic>) {
        return BackupSchedule.fromValue(content['schedule'] as String?);
      }
    } catch (_) {}
    return BackupSchedule.off;
  }

  Future<void> setBackupSchedule(BackupSchedule schedule) async {
    final file = await _backupSettingsFile();
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    DateTime? lastAutoBackupAt;
    if (await file.exists()) {
      try {
        final previous = jsonDecode(
            await SecurityFiles.readText(file).then((text) => text ?? '{}'));
        if (previous is Map<String, dynamic>) {
          lastAutoBackupAt =
              DateTime.tryParse(previous['lastAutoBackupAt'] as String? ?? '');
        }
      } catch (_) {}
    }
    await SecurityFiles.writeText(
      file,
      jsonEncode({
        'schedule': schedule.value,
        'lastAutoBackupAt': lastAutoBackupAt?.toIso8601String(),
      }),
    );
  }

  Future<BackupResult?> runAutoBackupIfDue() async {
    final file = await _backupSettingsFile();
    final schedule = await getBackupSchedule();
    if (schedule == BackupSchedule.off) {
      return null;
    }

    DateTime? lastAutoBackupAt;
    if (await file.exists()) {
      try {
        final content = jsonDecode(
            await SecurityFiles.readText(file).then((text) => text ?? '{}'));
        if (content is Map<String, dynamic>) {
          lastAutoBackupAt =
              DateTime.tryParse(content['lastAutoBackupAt'] as String? ?? '');
        }
      } catch (_) {}
    }

    final now = (nowProvider ?? DateTime.now)();
    final due = switch (schedule) {
      BackupSchedule.daily => lastAutoBackupAt == null ||
          now.difference(lastAutoBackupAt) >= dailyAutoBackupInterval,
      BackupSchedule.weekly => lastAutoBackupAt == null ||
          now.difference(lastAutoBackupAt) >= weeklyAutoBackupInterval,
      BackupSchedule.off => false,
    };
    if (!due) {
      return null;
    }

    final result = await createLocalBackup(
      reason: schedule == BackupSchedule.daily
          ? BackupReason.autoDaily
          : BackupReason.autoWeekly,
    );
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await SecurityFiles.writeText(
      file,
      jsonEncode({
        'schedule': schedule.value,
        'lastAutoBackupAt': now.toIso8601String(),
      }),
    );
    return result;
  }

  Future<SendPackageResult> createSendPackage() async {
    final session = _activeSession();
    if (session != null) return _createEncryptedSend(session);
    final now = (nowProvider ?? DateTime.now)();
    final documentsDir = await _documentsDirectory();
    final source = await _databaseFile();
    if (!await source.exists()) {
      throw BackupSourceMissingException(source.path);
    }

    final stamp = _fileStamp(now);
    final sendDir = Directory(p.join(documentsDir.path, 'transfers', stamp));
    if (!await sendDir.exists()) {
      await sendDir.create(recursive: true);
    }

    final packageDb = File(p.join(sendDir.path, _packageDatabaseName));
    _requirePlainFixture(source);
    await source.copy(packageDb.path);
    String? aiConfigPackagePath;
    final aiConfig = await _aiConfigFile();
    if (await aiConfig.exists()) {
      await SecurityFiles.readText(aiConfig);
      final aiConfigFile =
          await aiConfig.copy(p.join(sendDir.path, aiConfigFileName));
      aiConfigPackagePath = aiConfigFile.path;
    }

    final pairingCode = _generatePairingCode();
    final manifest = {
      'type': 'jiemei-transfer',
      'createdAt': now.toIso8601String(),
      'databaseFileName': _packageDatabaseName,
      'databasePath': packageDb.path,
      'aiConfigPath': aiConfigPackagePath,
      'pairingCode': pairingCode,
    };
    final manifestFile = File(p.join(sendDir.path, 'transfer_manifest.json'));
    await manifestFile.writeAsString(jsonEncode(manifest));

    return SendPackageResult(
      packageDirectoryPath: sendDir.path,
      databaseFilePath: packageDb.path,
      manifestPath: manifestFile.path,
      pairingCode: pairingCode,
    );
  }

  /// Cloud exchange uses the same authenticated portable format as mobile,
  /// without adding a local login/vault requirement to desktop.
  Future<SharePackageResult> createCloudPackage() async {
    final session = _activeSession();
    if (session != null) return _createEncryptedShare(session, null);
    final source = await _databaseFile();
    if (!await source.exists()) throw BackupSourceMissingException(source.path);
    _requirePlainFixture(source);
    final crypto = await (backupCryptoProvider?.call() ?? NativeCrypto.open());
    final docs = await _documentsDirectory();
    final parent = Directory(p.join(docs.path, 'cloud_uploads'));
    await parent.create(recursive: true);
    final stage = await parent.createTemp('package-');
    final scratch =
        await Directory.systemTemp.createTemp('jiemei-cloud-snapshot-');
    try {
      final encoded = await AppBackupCodec(crypto).encodePayload((key) async {
        _guardSession(null, null);
        final snapshot = File(p.join(scratch.path, 'snapshot.sqlite'));
        final db = _openDatabase(source);
        sqlite.Database? memory;
        try {
          // The live desktop handle is opened without SQLITE_OPEN_CREATE;
          // its ATTACH would inherit that flag and refuse a new snapshot.
          // SQLite backup gives a consistent RAM snapshot with normal flags.
          memory = sqlite.sqlite3.copyIntoMemory(db);
          memory.execute('PRAGMA temp_store = MEMORY');
          CipherDatabase.exportSnapshot(memory, snapshot.path, key);
        } finally {
          memory?.close();
          db.close();
        }
        final config = await SecurityFiles.readText(await _aiConfigFile());
        final attachments = <String, Uint8List>{};
        final folder = Directory(p.join(docs.path, 'attachments'));
        if (await FileSystemEntity.type(folder.path, followLinks: false) ==
            FileSystemEntityType.link) {
          throw StateError('附件目录不能是链接');
        }
        if (await folder.exists()) {
          await for (final entry
              in folder.list(recursive: true, followLinks: false)) {
            if (entry is Link) throw StateError('附件不能是链接');
            if (entry is! File) continue;
            final name =
                p.split(p.relative(entry.path, from: docs.path)).join('/');
            attachments[name] = await _boundedBytes(entry);
          }
        }
        return PortableBackup(
                snapshot: await snapshot.readAsBytes(),
                schemaVersion: sqliteSchemaVersion,
                appVersion: appVersion,
                config: config == null
                    ? null
                    : PortableBackup.sanitizeConfig(config),
                attachments: attachments)
            .encode();
      });
      _guardSession(null, null);
      final file = File(p.join(stage.path, 'backup.jiemei'));
      await file.writeAsBytes(encoded, flush: true);
      return SharePackageResult(
          fileName: 'backup.jiemei',
          filePath: file.path,
          createdAt: (nowProvider ?? DateTime.now)());
    } catch (_) {
      await stage.delete(recursive: true);
      rethrow;
    } finally {
      await scratch.delete(recursive: true);
    }
  }

  Future<SharePackageResult> createSharePackage({String? snapshotPath}) async {
    final session = _activeSession();
    if (session != null) return _createEncryptedShare(session, snapshotPath);
    final now = (nowProvider ?? DateTime.now)();
    final documentsDir = await _documentsDirectory();
    final source =
        snapshotPath == null ? await _databaseFile() : File(snapshotPath);
    if (!await source.exists()) {
      throw BackupSourceMissingException(source.path);
    }

    final stamp = _fileStamp(now);
    final shareDir = Directory(p.join(documentsDir.path, 'shares'));
    if (!await shareDir.exists()) {
      await shareDir.create(recursive: true);
    }

    final fileName = 'jiemei-backup-$stamp.jiemei';
    final packageFile = File(p.join(shareDir.path, fileName));
    _requirePlainFixture(source);
    final databaseBytes = await source.readAsBytes();
    final manifestBytes = utf8.encode(
      jsonEncode({
        'type': 'jiemei-backup-share',
        'version': 1,
        'createdAt': now.toIso8601String(),
        'databaseFileName': _packageDatabaseName,
        'sourceFileName': p.basename(source.path),
        'appVersion': appVersion,
        'sqliteSchemaVersion': sqliteSchemaVersion,
      }),
    );

    final archive = Archive()
      ..addFile(
          ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
      ..addFile(ArchiveFile(
          _packageDatabaseName, databaseBytes.length, databaseBytes));
    final aiConfig = await _aiConfigFile();
    if (await aiConfig.exists()) {
      final aiConfigBytes = await SecurityFiles.readBytes(aiConfig);
      archive.addFile(
        ArchiveFile(aiConfigFileName, aiConfigBytes.length, aiConfigBytes),
      );
    }
    final encoded = ZipEncoder().encode(archive);
    await packageFile.writeAsBytes(encoded, flush: true);

    return SharePackageResult(
      fileName: fileName,
      filePath: packageFile.path,
      createdAt: now,
    );
  }

  Future<File> extractDatabaseFromSharePackage(
    String incomingPath, {
    String? outputDirectoryPath,
    String? outputFileName,
    int? expectedGeneration,
  }) async {
    final session = _activeSession(expectedGeneration: expectedGeneration);
    final generation = session?.generation;
    if (await _isBuiltInPackage(incomingPath)) {
      if (session == null) throw StateError('加密备份需要已解锁的安全会话');
      return _extractPortable(File(incomingPath), session, generation!,
          outputDirectoryPath, outputFileName);
    }
    _guardSession(session, generation);
    if (p.extension(incomingPath).toLowerCase() == '.sqlite') {
      final incoming = await _resolveIncomingFile(incomingPath);
      if (incoming == null) {
        throw ImportSourceMissingException(incomingPath);
      }
      if (session != null) {
        final file = await _importOutput(outputDirectoryPath, outputFileName);
        final bytes = await _boundedBytes(incoming);
        _guardSession(session, generation);
        if (!PortableBackup.isPlainSqlite(bytes)) {
          final db = _openDatabase(incoming);
          try {
            session.withKey(
                (key) => CipherDatabase.exportSnapshot(db, file.path, key));
          } finally {
            db.close();
          }
          _checkDatabaseCompatibility(file, incomingPath);
          return file;
        }
        final prepared = _reencryptLegacyBytes(bytes, file, session);
        _checkDatabaseCompatibility(prepared, incomingPath);
        return prepared;
      }
      _checkDatabaseCompatibility(incoming, incomingPath);
      return incoming;
    }

    final incoming = File(incomingPath);
    if (!await incoming.exists()) {
      throw ImportSourceMissingException(incomingPath);
    }
    late final Archive archive;
    try {
      archive = _decodeLegacyArchive(await _boundedBytes(incoming));
    } on Object {
      throw InvalidImportDatabaseException(incomingPath);
    }
    ArchiveFile? manifestFile;
    ArchiveFile? databaseFile;
    for (final file in archive.files) {
      if (file.name == 'manifest.json') {
        manifestFile = file;
      } else if (file.name == _packageDatabaseName) {
        databaseFile = file;
      }
    }
    if (manifestFile == null || databaseFile == null) {
      throw InvalidImportDatabaseException(incomingPath);
    }
    try {
      final decoded = jsonDecode(
        utf8.decode(_archiveContentBytes(manifestFile)),
      );
      if (decoded is! Map<String, dynamic> ||
          decoded['type'] != 'jiemei-backup-share') {
        throw const FormatException('invalid manifest');
      }
      _checkManifestCompatibility(decoded);
    } on IncompatibleBackupVersionException {
      rethrow;
    } on Object {
      throw InvalidImportDatabaseException(incomingPath);
    }
    final outputDir = outputDirectoryPath == null
        ? Directory(p.join(
            (await _documentsDirectory()).path,
            'imports',
            _fileStamp((nowProvider ?? DateTime.now)()),
          ))
        : Directory(outputDirectoryPath);
    await outputDir.create(recursive: true);
    final extractedDatabase = File(p.join(
        outputDir.path, _portableName(outputFileName ?? _packageDatabaseName)));
    _guardSession(session, generation);
    if (session != null) {
      _reencryptLegacyBytes(
          Uint8List.fromList(_archiveContentBytes(databaseFile)),
          extractedDatabase,
          session);
    } else {
      await extractedDatabase.writeAsBytes(_archiveContentBytes(databaseFile),
          flush: true);
    }
    _checkDatabaseCompatibility(extractedDatabase, incomingPath);
    return extractedDatabase;
  }

  Future<ImportResult> importSharedBackupPackage(String incomingPath) =>
      importEncryptedBackupPackage(incomingPath);

  Future<ImportResult> importEncryptedBackupPackage(
    String incomingPath, {
    int? expectedGeneration,
  }) async {
    final session = _activeSession(expectedGeneration: expectedGeneration);
    final generation = session?.generation;
    if (await _isBuiltInPackage(incomingPath)) {
      return _readPortable(
          File(incomingPath),
          session,
          generation,
          (local, portable) => _importPrepared(
              local, incomingPath, session, generation,
              config: portable.config, portable: portable));
    }
    _guardSession(session, generation);
    final input = await _boundedBytes(File(incomingPath));
    if (PortableBackup.isPlainSqlite(input) ||
        (!PortableBackup.isZip(input) &&
            p.extension(incomingPath).toLowerCase() == '.sqlite')) {
      return importDatabaseFromPath(incomingPath,
          expectedGeneration: generation);
    }

    final incoming = File(incomingPath);
    if (!await incoming.exists()) {
      throw ImportSourceMissingException(incomingPath);
    }

    late final Archive archive;
    try {
      archive = _decodeLegacyArchive(await _boundedBytes(incoming));
    } on Object {
      throw InvalidImportDatabaseException(incomingPath);
    }

    ArchiveFile? manifestFile;
    ArchiveFile? databaseFile;
    ArchiveFile? aiConfigArchiveFile;
    for (final file in archive.files) {
      if (file.name == 'manifest.json') {
        manifestFile = file;
      } else if (file.name == _packageDatabaseName) {
        databaseFile = file;
      } else if (file.name == aiConfigFileName) {
        aiConfigArchiveFile = file;
      }
    }
    if (manifestFile == null || databaseFile == null) {
      throw InvalidImportDatabaseException(incomingPath);
    }

    late final Map<String, dynamic> manifest;
    try {
      final decoded = jsonDecode(
        utf8.decode(_archiveContentBytes(manifestFile)),
      );
      if (decoded is! Map<String, dynamic> ||
          decoded['type'] != 'jiemei-backup-share') {
        throw const FormatException('invalid manifest');
      }
      manifest = decoded;
    } on Object {
      throw InvalidImportDatabaseException(incomingPath);
    }
    _checkManifestCompatibility(manifest);

    final tempDir = Directory(p.join(
      (await _documentsDirectory()).path,
      'imports',
      _fileStamp((nowProvider ?? DateTime.now)()),
    ));
    if (!await tempDir.exists()) {
      await tempDir.create(recursive: true);
    }
    final extractedDatabase = File(p.join(tempDir.path, _packageDatabaseName));
    _guardSession(session, generation);
    if (session != null) {
      _reencryptLegacyBytes(
          Uint8List.fromList(_archiveContentBytes(databaseFile)),
          extractedDatabase,
          session);
      final config = aiConfigArchiveFile == null
          ? null
          : PortableBackup.sanitizeConfig(
              utf8.decode(_archiveContentBytes(aiConfigArchiveFile)));
      try {
        return await _importPrepared(
            extractedDatabase, incomingPath, session, generation,
            config: config);
      } finally {
        await tempDir.delete(recursive: true);
      }
    }
    await extractedDatabase.writeAsBytes(_archiveContentBytes(databaseFile),
        flush: true);
    String? extractedAiConfigPath;
    if (aiConfigArchiveFile != null) {
      final extractedAiConfig = File(p.join(tempDir.path, aiConfigFileName));
      await extractedAiConfig.writeAsBytes(
        _archiveContentBytes(aiConfigArchiveFile),
        flush: true,
      );
      extractedAiConfigPath = extractedAiConfig.path;
    }

    final result = await importDatabaseFromPath(
      extractedDatabase.path,
      incomingAiConfigPath: extractedAiConfigPath,
    );
    return ImportResult(
      importedFromPath: incomingPath,
      backupFilePath: result.backupFilePath,
      backupFileName: result.backupFileName,
    );
  }

  Future<ImportResult> importDatabaseFromPath(String incomingPath,
      {String? incomingAiConfigPath, int? expectedGeneration}) async {
    final session = _activeSession(expectedGeneration: expectedGeneration);
    final generation = session?.generation;
    final incoming = await _resolveIncomingFile(incomingPath);
    if (incoming == null) throw ImportSourceMissingException(incomingPath);
    if (await _isBuiltInPackage(incoming.path)) {
      return _readPortable(
          incoming,
          session,
          generation,
          (local, portable) => _importPrepared(
              local, incomingPath, session, generation,
              config: portable.config, portable: portable));
    }
    final inputBytes = await _boundedBytes(incoming);
    if (PortableBackup.isZip(inputBytes)) {
      return importEncryptedBackupPackage(incoming.path,
          expectedGeneration: generation);
    }
    final plain = PortableBackup.isPlainSqlite(inputBytes);
    _guardSession(session, generation);
    String? config;
    if (incomingAiConfigPath != null &&
        await File(incomingAiConfigPath).exists()) {
      final file = File(incomingAiConfigPath);
      if (await file.length() > PortableBackup.maximumConfigBytes + 1024) {
        throw InvalidImportDatabaseException(incomingPath);
      }
      config = await SecurityFiles.readText(file);
      if (config != null) config = PortableBackup.sanitizeConfig(config);
    }
    if (session != null && plain) {
      final directory =
          await Directory.systemTemp.createTemp('jiemei-legacy-import-');
      try {
        final bytes = inputBytes;
        _guardSession(session, generation);
        final local = _reencryptLegacyBytes(
            bytes, File(p.join(directory.path, 'local.sqlite')), session);
        return await _importPrepared(local, incomingPath, session, generation,
            config: config);
      } finally {
        await directory.delete(recursive: true);
      }
    }
    if (session == null && !plain) {
      throw InvalidImportDatabaseException(incomingPath);
    }
    final result = await _importPrepared(
        incoming, incomingPath, session, generation,
        config: config);
    if (session == null) await _restoreAiConfigFromPath(incomingAiConfigPath);
    return result;
  }

  Future<ResetDatabaseResult> resetDatabase() async {
    final session = _activeSession();
    final generation = session?.generation;
    final now = (nowProvider ?? DateTime.now)();
    final target = await _databaseFile();
    if (!await target.exists()) {
      throw BackupSourceMissingException(target.path);
    }

    final backup = await createLocalBackup(reason: BackupReason.beforeReset);
    _guardSession(session, generation);
    _clearBusinessTables(target);
    final sidecars = <String>[
      '${target.path}-wal',
      '${target.path}-shm',
      '${target.path}-journal',
    ];
    for (final sidecar in session == null ? sidecars : <String>[]) {
      final file = File(sidecar);
      if (await file.exists()) {
        await file.delete();
      }
    }

    return ResetDatabaseResult(
      backupFileName: backup.fileName,
      resetAt: now,
    );
  }

  void _clearBusinessTables(File target) {
    final db = _openDatabase(target);
    try {
      db.execute('PRAGMA foreign_keys = OFF;');
      db.execute('BEGIN IMMEDIATE;');
      try {
        _deleteBusinessRows(db, schema: 'main');
        db.execute('COMMIT;');
      } on Object {
        db.execute('ROLLBACK;');
        rethrow;
      } finally {
        db.execute('PRAGMA foreign_keys = ON;');
      }
      db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    } finally {
      db.close();
    }
  }

  void _overwriteBusinessTables({
    required File target,
    required File incoming,
  }) {
    final db = _openDatabase(target);
    try {
      _attachIncoming(db, incoming);
      db.execute('PRAGMA foreign_keys = OFF;');
      db.execute('BEGIN IMMEDIATE;');
      try {
        for (final entry in _desktopHistoryTables.entries) {
          db.execute(entry.value);
        }
        if (!_hasSqliteColumn(db,
            schema: 'main',
            table: 'qr_preview_histories',
            column: 'generated_codes_json')) {
          db.execute(
              "ALTER TABLE qr_preview_histories ADD COLUMN generated_codes_json TEXT NOT NULL DEFAULT '[]';");
        }
        if (!_hasSqliteColumn(db,
            schema: 'main', table: 'batches', column: 'location_images')) {
          db.execute(
              "ALTER TABLE batches ADD COLUMN location_images TEXT NOT NULL DEFAULT '[]';");
        }
        if (!_hasSqliteColumn(db,
            schema: 'main', table: 'batches', column: 'received_at')) {
          db.execute('ALTER TABLE batches ADD COLUMN received_at INTEGER;');
        }
        for (final table in ['products', 'batches', 'stocktake_items']) {
          if (!_hasSqliteColumn(db,
              schema: 'main', table: table, column: 'boxes_per_layer')) {
            db.execute(
                'ALTER TABLE $table ADD COLUMN boxes_per_layer INTEGER;');
          }
        }
        _deleteBusinessRows(db, schema: 'main');
        _copyBusinessRows(db);
        _copyDesktopHistoryRows(db);
        db.execute('COMMIT;');
      } on Object {
        db.execute('ROLLBACK;');
        rethrow;
      } finally {
        db.execute('PRAGMA foreign_keys = ON;');
        db.execute('DETACH DATABASE incoming;');
      }
      db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    } finally {
      db.close();
    }
  }

  void _deleteBusinessRows(sqlite.Database db, {required String schema}) {
    for (final table in _desktopHistoryTables.keys.toList().reversed) {
      if (_hasSqliteTable(db, schema: schema, table: table)) {
        db.execute('DELETE FROM $schema.$table;');
      }
    }
    for (final table in _businessTables.reversed) {
      db.execute('DELETE FROM $schema.$table;');
    }
    db.execute(
      "DELETE FROM $schema.sqlite_sequence WHERE name IN (${_businessTables.map((table) => "'$table'").join(', ')});",
    );
  }

  void _copyBusinessRows(sqlite.Database db) {
    for (final table in _businessTables) {
      if (table == 'scanner_guns' &&
          !_hasSqliteTable(db, schema: 'incoming', table: table)) {
        continue;
      }
      final columns = _businessTableColumns[table]!;
      final selectColumns = columns
          .map((column) => _incomingColumnExpression(db, table, column))
          .toList();
      db.execute(
        'INSERT INTO main.$table (${columns.join(', ')}) '
        'SELECT ${selectColumns.join(', ')} FROM incoming.$table;',
      );
    }
    db.execute(
      "DELETE FROM main.sqlite_sequence WHERE name IN (${_businessTables.map((table) => "'$table'").join(', ')});",
    );
    for (final table in _businessTables) {
      db.execute(
        'INSERT OR REPLACE INTO main.sqlite_sequence(name, seq) '
        "SELECT '$table', COALESCE(MAX(id), 0) FROM main.$table;",
      );
    }
  }

  void _copyDesktopHistoryRows(sqlite.Database db) {
    for (final table in _desktopHistoryTables.keys) {
      if (!_hasSqliteTable(db, schema: 'incoming', table: table)) continue;
      final target = db
          .select('PRAGMA main.table_info($table);')
          .map((r) => r['name'] as String)
          .toSet();
      final source = db
          .select('PRAGMA incoming.table_info($table);')
          .map((r) => r['name'] as String)
          .toSet();
      final columns = target
          .intersection(source)
          .map((n) => '"${n.replaceAll('"', '""')}"')
          .toList();
      if (columns.isEmpty) continue;
      final names = columns.join(',');
      db.execute(
          'INSERT INTO main.$table ($names) SELECT $names FROM incoming.$table;');
    }
  }

  String _incomingColumnExpression(
    sqlite.Database db,
    String table,
    String column,
  ) {
    if (_hasSqliteColumn(db,
        schema: 'incoming', table: table, column: column)) {
      return column;
    }
    if (column == 'boxes_per_layer' &&
        ['products', 'batches', 'stocktake_items'].contains(table)) {
      return 'NULL AS boxes_per_layer';
    }
    if (table == 'batches' && column == 'received_at') {
      return 'NULL AS received_at';
    }
    if (table == 'batches' && column == 'location_images') {
      return "'[]' AS location_images";
    }
    if (table == 'batches' && column == 'frozen_boxes') {
      return '0 AS frozen_boxes';
    }
    if (table == 'orders' && column == 'is_urgent') {
      return '0 AS is_urgent';
    }
    if (table == 'orders' && column == 'scanner_gun') {
      return 'NULL AS scanner_gun';
    }
    if (table == 'order_items' &&
        (column == 'is_picked' || column == 'is_exception')) {
      return '0 AS $column';
    }
    return column;
  }

  bool _hasSqliteColumn(
    sqlite.Database db, {
    required String schema,
    required String table,
    required String column,
  }) {
    final rows = db.select('PRAGMA $schema.table_info($table);');
    return rows.any((row) => row['name'] == column);
  }

  bool _hasSqliteTable(
    sqlite.Database db, {
    required String schema,
    required String table,
  }) {
    final rows = db.select(
      "SELECT name FROM $schema.sqlite_master WHERE type = 'table' AND name = ?;",
      [table],
    );
    return rows.isNotEmpty;
  }

  void _checkManifestCompatibility(Map<String, dynamic> manifest) {
    final backupSchemaVersion = manifest['sqliteSchemaVersion'];
    if (backupSchemaVersion is int &&
        backupSchemaVersion > sqliteSchemaVersion) {
      throw IncompatibleBackupVersionException(
        backupSqliteSchemaVersion: backupSchemaVersion,
        currentSqliteSchemaVersion: sqliteSchemaVersion,
        backupAppVersion: manifest['appVersion']?.toString(),
      );
    }
  }

  void _checkDatabaseCompatibility(File incoming, String sourcePath) {
    final incomingVersion = _sqliteUserVersion(incoming);
    if (incomingVersion > sqliteSchemaVersion) {
      throw IncompatibleBackupVersionException(
        backupSqliteSchemaVersion: incomingVersion,
        currentSqliteSchemaVersion: sqliteSchemaVersion,
        sourcePath: sourcePath,
      );
    }
  }

  int _sqliteUserVersion(File file) {
    final db = _openDatabase(file, readOnly: true);
    try {
      final rows = db.select('PRAGMA user_version;');
      if (rows.isEmpty) {
        return 0;
      }
      final value = rows.first.values.first;
      if (value is int) {
        return value;
      }
      return int.tryParse(value.toString()) ?? 0;
    } finally {
      db.close();
    }
  }

  String _fileStamp(DateTime value) {
    String pad2(int n) => n.toString().padLeft(2, '0');
    return '${value.year}${pad2(value.month)}${pad2(value.day)}-${pad2(value.hour)}${pad2(value.minute)}${pad2(value.second)}';
  }

  String _generatePairingCode() {
    final random = randomIntProvider ?? Random().nextInt;
    final code = random(1000000);
    return code.toString().padLeft(6, '0');
  }

  Future<Directory> _documentsDirectory() {
    final provider = documentsDirectoryProvider;
    if (provider != null) {
      return provider();
    }
    return appDocumentsDirectory();
  }

  Future<Directory> _databaseDirectory() async {
    final provider = databaseDirectoryProvider;
    if (provider != null) {
      return provider();
    }
    // Tests inject only the documents directory. Keep that behavior there,
    // while Android/iOS production uses sqflite's actual database folder.
    if (documentsDirectoryProvider != null) {
      return documentsDirectoryProvider!();
    }
    return _documentsDirectory();
  }

  Future<File> _databaseFile() async {
    final session = _activeSession();
    if (session != null) return File(session.databasePath);
    if (p.isAbsolute(databaseFileName)) return File(databaseFileName);
    final databaseDir = await _databaseDirectory();
    return File(p.join(databaseDir.path, databaseFileName));
  }

  Future<File> _backupSettingsFile() async {
    final documentsDir = await _documentsDirectory();
    return File(p.join(documentsDir.path, 'backups', '.backup_settings.json'));
  }

  Future<File> _aiConfigFile() async {
    final documentsDir = await _documentsDirectory();
    return File(p.join(documentsDir.path, aiConfigFileName));
  }

  Future<void> _restoreAiConfigFromPath(String? incomingAiConfigPath) async {
    final path = incomingAiConfigPath?.trim();
    if (path == null || path.isEmpty) {
      return;
    }
    final incoming = File(path);
    if (!await incoming.exists()) {
      return;
    }
    final target = await _aiConfigFile();
    await target.parent.create(recursive: true);
    final text = PortableBackup.sanitizeConfig(
        await SecurityFiles.readText(incoming) ?? '{}');
    await SecurityFiles.writeText(target, text);
  }

  Future<int> _pruneBackupsByCount({required int maxCount}) async {
    if (maxCount < 1) {
      return 0;
    }
    final snapshots = await listLocalBackups();
    if (snapshots.length <= maxCount) {
      return 0;
    }
    var deleted = 0;
    for (final snapshot in snapshots.skip(maxCount)) {
      await deleteBackupSnapshot(snapshot.filePath);
      deleted += 1;
    }
    return deleted;
  }

  Future<File?> _resolveIncomingFile(String incomingPath) async {
    final incomingFile = File(incomingPath);
    if (await incomingFile.exists()) {
      if (p.basename(incomingPath) == 'transfer_manifest.json') {
        final content = jsonDecode(await incomingFile.readAsString());
        if (content is Map<String, dynamic>) {
          final dbPath = content['databasePath'] as String?;
          if (dbPath != null && dbPath.isNotEmpty) {
            final dbFile =
                File(p.join(incomingFile.parent.path, _portableName(dbPath)));
            if (await dbFile.exists()) {
              return dbFile;
            }
          }
        }
        return null;
      }
      return incomingFile;
    }

    final incomingDir = Directory(incomingPath);
    if (!await incomingDir.exists()) {
      return null;
    }
    final manifestFile =
        File(p.join(incomingDir.path, 'transfer_manifest.json'));
    if (await manifestFile.exists()) {
      final content = jsonDecode(await manifestFile.readAsString());
      if (content is Map<String, dynamic>) {
        final dbPath = content['databasePath'] as String?;
        if (dbPath != null && dbPath.isNotEmpty) {
          final dbFile = File(p.join(incomingDir.path, _portableName(dbPath)));
          if (await dbFile.exists()) {
            return dbFile;
          }
        }
      }
    }
    final dbInDir = File(p.join(incomingDir.path, _packageDatabaseName));
    if (await dbInDir.exists()) {
      return dbInDir;
    }
    return null;
  }

  List<int> _archiveContentBytes(ArchiveFile file) => file.content;
}

// Only known desktop business/history tables. No SQL from an incoming file is executed.
const _desktopHistoryTables = <String, String>{
  'delivery_plan_records':
      "CREATE TABLE IF NOT EXISTS delivery_plan_records(id INTEGER PRIMARY KEY AUTOINCREMENT,source_image_path TEXT,line_count INTEGER NOT NULL DEFAULT 0,total_need_boxes INTEGER NOT NULL DEFAULT 0,warnings_json TEXT NOT NULL DEFAULT '[]',created_at INTEGER NOT NULL DEFAULT (strftime('%s','now')),updated_at INTEGER);",
  'delivery_plan_items':
      "CREATE TABLE IF NOT EXISTS delivery_plan_items(id INTEGER PRIMARY KEY AUTOINCREMENT,record_id INTEGER NOT NULL,row_index INTEGER NOT NULL DEFAULT 0,product_code TEXT NOT NULL,product_name TEXT NOT NULL DEFAULT '',location TEXT NOT NULL DEFAULT '',actual_batch TEXT NOT NULL,date_batch TEXT NOT NULL,stock_total_boxes INTEGER NOT NULL DEFAULT 0,delivery_plan_available_boxes INTEGER NOT NULL DEFAULT 0,need_boxes INTEGER NOT NULL DEFAULT 0,created_at INTEGER NOT NULL DEFAULT (strftime('%s','now')));",
  'qr_preview_histories':
      "CREATE TABLE IF NOT EXISTS qr_preview_histories(id INTEGER PRIMARY KEY AUTOINCREMENT,source TEXT NOT NULL,actual_batch TEXT NOT NULL,start_serial TEXT NOT NULL,end_serial TEXT NOT NULL,generated_count INTEGER NOT NULL,raw_content TEXT NOT NULL DEFAULT '',prefix TEXT NOT NULL DEFAULT '',suffix TEXT NOT NULL DEFAULT '',created_at TEXT NOT NULL DEFAULT (datetime('now')),generated_codes_json TEXT NOT NULL DEFAULT '[]');",
  'qr_range_histories':
      "CREATE TABLE IF NOT EXISTS qr_range_histories(id INTEGER PRIMARY KEY AUTOINCREMENT,product_code TEXT NOT NULL,actual_batch TEXT NOT NULL,date_batch TEXT NOT NULL,start_serial TEXT NOT NULL,end_serial TEXT NOT NULL,generated_count INTEGER NOT NULL,ignored_count INTEGER NOT NULL DEFAULT 0,scanned_count INTEGER NOT NULL DEFAULT 0,raw_anchor_content TEXT NOT NULL DEFAULT '',scanned_codes_json TEXT NOT NULL DEFAULT '[]',created_at TEXT NOT NULL DEFAULT (datetime('now')));",
  'broken_box_codes':
      "CREATE TABLE IF NOT EXISTS broken_box_codes(id INTEGER PRIMARY KEY AUTOINCREMENT,day TEXT NOT NULL,product_code TEXT NOT NULL,actual_batch TEXT NOT NULL,full_code TEXT NOT NULL,created_at TEXT NOT NULL DEFAULT (datetime('now')));",
};

const _businessTables = <String>[
  'products',
  'batches',
  'orders',
  'order_items',
  'stock_movements',
  'scanner_guns',
];

const _businessTableColumns = <String, List<String>>{
  'products': [
    'id',
    'code',
    'name',
    'boxes_per_board',
    'boxes_per_layer',
    'pieces_per_box',
    'created_at',
    'updated_at',
  ],
  'batches': [
    'id',
    'product_id',
    'actual_batch',
    'date_batch',
    'initial_boxes',
    'frozen_boxes',
    'boxes_per_board',
    'boxes_per_layer',
    'stacking_pattern',
    'location',
    'received_at',
    'location_images',
    'has_shipped',
    'ts_required',
    'remark',
    'created_at',
    'updated_at',
  ],
  'orders': [
    'id',
    'waybill_no',
    'merchant_name',
    'order_date',
    'status',
    'is_urgent',
    'scanner_gun',
    'remark',
    'created_at',
    'updated_at',
  ],
  'order_items': [
    'id',
    'order_id',
    'product_id',
    'batch_id',
    'boxes',
    'boxes_per_board',
    'pieces_per_box',
    'is_picked',
    'is_exception',
    'created_at',
  ],
  'stock_movements': [
    'id',
    'batch_id',
    'order_id',
    'movement_date',
    'type',
    'boxes',
    'remark',
    'created_at',
  ],
  'scanner_guns': [
    'id',
    'label',
    'created_at',
  ],
};

class BackupDraft {
  const BackupDraft({
    required this.databasePath,
    required this.fileName,
    required this.note,
  });

  final String databasePath;
  final String fileName;
  final String note;
}

class BackupResult {
  const BackupResult({
    required this.fileName,
    required this.filePath,
    required this.infoPath,
    required this.note,
  });

  final String fileName;
  final String filePath;
  final String infoPath;
  final String note;
}

class BackupSnapshot {
  const BackupSnapshot({
    required this.fileName,
    required this.filePath,
    required this.createdAt,
    required this.sizeBytes,
    required this.reason,
    this.infoPath,
  });

  final String fileName;
  final String filePath;
  final String? infoPath;
  final DateTime createdAt;
  final int sizeBytes;
  final BackupReason reason;
}

class BackupSourceMissingException implements Exception {
  const BackupSourceMissingException(this.sourcePath);

  final String sourcePath;

  @override
  String toString() => 'BackupSourceMissingException(sourcePath: $sourcePath)';
}

class SendPackageResult {
  const SendPackageResult({
    required this.packageDirectoryPath,
    required this.databaseFilePath,
    required this.manifestPath,
    required this.pairingCode,
  });

  final String packageDirectoryPath;
  final String databaseFilePath;
  final String manifestPath;
  final String pairingCode;
}

class SharePackageResult {
  const SharePackageResult({
    required this.fileName,
    required this.filePath,
    required this.createdAt,
  });

  final String fileName;
  final String filePath;
  final DateTime createdAt;
}

class ImportSourceMissingException implements Exception {
  const ImportSourceMissingException(this.sourcePath);

  final String sourcePath;

  @override
  String toString() => 'ImportSourceMissingException(sourcePath: $sourcePath)';
}

class InvalidImportDatabaseException implements Exception {
  const InvalidImportDatabaseException(this.sourcePath);

  final String sourcePath;

  @override
  String toString() =>
      'InvalidImportDatabaseException(sourcePath: $sourcePath)';
}

class ImportDatabaseFailedException implements Exception {
  const ImportDatabaseFailedException(this.error);

  final Object error;

  @override
  String toString() => 'ImportDatabaseFailedException(error: $error)';
}

class IncompatibleBackupVersionException implements Exception {
  const IncompatibleBackupVersionException({
    required this.backupSqliteSchemaVersion,
    required this.currentSqliteSchemaVersion,
    this.backupAppVersion,
    this.sourcePath,
  });

  final int backupSqliteSchemaVersion;
  final int currentSqliteSchemaVersion;
  final String? backupAppVersion;
  final String? sourcePath;

  @override
  String toString() =>
      'IncompatibleBackupVersionException(backupSqliteSchemaVersion: '
      '$backupSqliteSchemaVersion, currentSqliteSchemaVersion: '
      '$currentSqliteSchemaVersion, backupAppVersion: $backupAppVersion, '
      'sourcePath: $sourcePath)';
}

class ImportResult {
  const ImportResult({
    required this.importedFromPath,
    required this.backupFilePath,
    required this.backupFileName,
  });

  final String importedFromPath;
  final String backupFilePath;
  final String backupFileName;
}

class ResetDatabaseResult {
  const ResetDatabaseResult({
    required this.backupFileName,
    required this.resetAt,
  });

  final String backupFileName;
  final DateTime resetAt;
}
