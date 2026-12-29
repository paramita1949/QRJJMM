import 'dart:convert';
import 'dart:typed_data';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:qrscan_flutter/features/security/mobile_backup_session.dart';
import 'package:qrscan_flutter/shared/platform/app_storage_paths.dart';
import 'package:qrscan_flutter/shared/utils/attendance_backup_name.dart';

typedef CloudDocumentsDirectoryProvider = Future<Directory> Function();
typedef CloudNowProvider = DateTime Function();

class _AttendanceBackupReadException implements Exception {
  const _AttendanceBackupReadException(this.message);

  final String message;

  @override
  String toString() => message;
}

void _requireOwnAttendance(CloudBackupSession session, String accountKey) {
  final owner = session.email.trim().toLowerCase();
  if (owner.isEmpty || owner != accountKey.trim().toLowerCase()) {
    throw const AttendanceBackupAccessException();
  }
}

enum CloudBackupRole {
  admin,
  viewer;

  static CloudBackupRole fromValue(String? value) {
    return value == 'admin' ? CloudBackupRole.admin : CloudBackupRole.viewer;
  }
}

class CloudBackupSession {
  const CloudBackupSession({
    required this.email,
    required this.role,
    required this.accessToken,
    this.refreshToken,
  });

  final String email;
  final CloudBackupRole role;
  final String accessToken;
  final String? refreshToken;

  bool get canUpload => role == CloudBackupRole.admin;
  bool get canManageAccounts =>
      canUpload && email.trim().toLowerCase() == 'admin@jiemei.com';

  Map<String, Object?> toJson() => {
        'email': email,
        'role': role.name,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
      };

  factory CloudBackupSession.fromJson(Map<String, Object?> json) {
    return CloudBackupSession(
      email: json['email']?.toString() ?? '',
      role: CloudBackupRole.fromValue(json['role']?.toString()),
      accessToken: json['accessToken']?.toString() ?? '',
      refreshToken: json['refreshToken']?.toString(),
    );
  }
}

class CloudBackupRemoteBackup {
  const CloudBackupRemoteBackup({
    required this.objectPath,
    required this.fileName,
    required this.createdAt,
    this.sizeBytes,
    this.isCurrentAccount = false,
  });

  final String objectPath;
  final String fileName;
  final DateTime createdAt;
  final int? sizeBytes;
  final bool isCurrentAccount;
  String get accountLabel =>
      objectPath.startsWith('accounts/') ? objectPath.split('/')[1] : '历史共享';
  String get displayName {
    final parts = objectPath.split('/');
    if (parts.length == 4 && parts.first == 'accounts') {
      final sequence = int.tryParse(parts.last.split('.').first) ?? 1;
      return '${parts[1]} ${parts[2]} $sequence';
    }
    if (!fileName.endsWith('.jiemei')) return fileName;
    final date = createdAt.toLocal();
    return '历史共享 ${date.year}.${date.month.toString().padLeft(2, '0')}.${date.day.toString().padLeft(2, '0')}';
  }
}

class CloudManagedAccount {
  const CloudManagedAccount({
    required this.email,
    required this.role,
    this.id,
  });

  final String email;
  final CloudBackupRole role;
  final String? id;

  factory CloudManagedAccount.fromJson(Map<String, Object?> json) {
    return CloudManagedAccount(
      email: json['email']?.toString() ?? '',
      role: CloudBackupRole.fromValue(json['role']?.toString()),
      id: json['id']?.toString(),
    );
  }
}

abstract class CloudBackupApi {
  String get sessionScope;

  Future<CloudBackupSession> signIn({
    required String email,
    required String password,
  });

  Future<CloudBackupSession> refreshSession({
    required CloudBackupSession session,
  });

  Future<void> uploadPackage({
    required CloudBackupSession session,
    required File packageFile,
    String? objectPath,
  });

  Future<List<int>> downloadPackage({
    required CloudBackupSession session,
    String? objectPath,
  });

  Future<List<CloudBackupRemoteBackup>> listBackups({
    required CloudBackupSession session,
    int limit = 5,
  });

  Future<List<CloudBackupRemoteBackup>> listAttendanceBackups({
    required CloudBackupSession session,
    required String accountKey,
  }) async =>
      throw UnsupportedError('当前云端服务不支持打卡备份记录');

  Future<void> deleteBackups({
    required CloudBackupSession session,
    required List<String> objectPaths,
  });

  Future<List<CloudManagedAccount>> listAccounts({
    required CloudBackupSession session,
  });

  Future<void> createAccount({
    required CloudBackupSession session,
    required String email,
    required String password,
    required CloudBackupRole role,
  });

  Future<void> updateAccountPassword({
    required CloudBackupSession session,
    required String email,
    required String password,
  });

  Future<void> deleteAccount({
    required CloudBackupSession session,
    required String email,
  });
}

class SupabaseCloudBackupApi implements CloudBackupApi {
  SupabaseCloudBackupApi({
    this.projectUrl = defaultProjectUrl,
    this.publishableKey = defaultPublishableKey,
    this.bucketName = defaultBucketName,
    this.objectPath = defaultObjectPath,
    HttpClient? httpClient,
  }) : _httpClient = httpClient;

  static const defaultProjectUrl = 'https://lcajkgfgoifyuksljpoj.supabase.co';
  static const defaultPublishableKey =
      'sb_publishable_XGqWhebW6YqZcGKFt16ZYA_xnmWaALg';
  static const defaultBucketName = 'qrscan-backups';
  static const defaultObjectPath = 'latest/jiemei-backup.jiemei';
  static const accountManagerFunction = 'qrscan-account-admin';

  final String projectUrl;
  final String publishableKey;
  final String bucketName;
  final String objectPath;
  final HttpClient? _httpClient;

  @override
  String get sessionScope => '$projectUrl|$publishableKey';

  @override
  Future<CloudBackupSession> signIn({
    required String email,
    required String password,
  }) async {
    final response = await _sendJson(
      method: 'POST',
      path: '/auth/v1/token',
      query: {'grant_type': 'password'},
      headers: {'apikey': publishableKey},
      body: {'email': email.trim(), 'password': password},
    );
    final user = response['user'];
    final metadata = user is Map ? user['app_metadata'] : null;
    final role = metadata is Map
        ? CloudBackupRole.fromValue(metadata['app_role']?.toString())
        : CloudBackupRole.viewer;
    return CloudBackupSession(
      email: email.trim(),
      role: role,
      accessToken: response['access_token']?.toString() ?? '',
      refreshToken: response['refresh_token']?.toString(),
    );
  }

  @override
  Future<CloudBackupSession> refreshSession({
    required CloudBackupSession session,
  }) async {
    final refreshToken = session.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      return session;
    }
    final response = await _sendJson(
      method: 'POST',
      path: '/auth/v1/token',
      query: {'grant_type': 'refresh_token'},
      headers: {'apikey': publishableKey},
      body: {'refresh_token': refreshToken},
    );
    final user = response['user'];
    final metadata = user is Map ? user['app_metadata'] : null;
    final role = metadata is Map
        ? CloudBackupRole.fromValue(metadata['app_role']?.toString())
        : session.role;
    return CloudBackupSession(
      email: session.email,
      role: role,
      accessToken: response['access_token']?.toString() ?? session.accessToken,
      refreshToken: response['refresh_token']?.toString() ?? refreshToken,
    );
  }

  @override
  Future<void> uploadPackage({
    required CloudBackupSession session,
    required File packageFile,
    String? objectPath,
  }) async {
    final allocation = objectPath == null
        ? await _sendJson(
            method: 'POST',
            path: '/rest/v1/rpc/qrscan_reserve_backup',
            headers: {
              HttpHeaders.authorizationHeader: 'Bearer ${session.accessToken}',
              'apikey': publishableKey
            },
            body: {},
          )
        : null;
    final targetPath = objectPath ?? allocation?['object_path']?.toString();
    if (targetPath == null ||
        (objectPath == null &&
            !RegExp(r'^accounts/[A-F0-9]{12}/[0-9.]+/[0-9]+[.]jiemei$')
                .hasMatch(targetPath))) {
      throw StateError('云端备份编号无效，未上传');
    }
    final uri = _uri('/storage/v1/object/$bucketName/$targetPath');
    final client = _httpClient ?? HttpClient();
    try {
      final request = await client.postUrl(uri);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer ${session.accessToken}')
        ..set('apikey', publishableKey)
        ..set('x-upsert',
            objectPath?.startsWith('attendance/') == true ? 'true' : 'false')
        ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
      request.add(await packageFile.readAsBytes());
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw CloudBackupRequestException(
          statusCode: response.statusCode,
          message: await response.transform(utf8.decoder).join(),
        );
      }
    } finally {
      if (_httpClient == null) {
        client.close(force: true);
      }
    }
  }

  @override
  Future<List<int>> downloadPackage({
    required CloudBackupSession session,
    String? objectPath,
  }) async {
    final records = objectPath == null
        ? await listBackups(session: session)
        : const <CloudBackupRemoteBackup>[];
    if (objectPath == null && records.isEmpty) throw StateError('暂无云端备份');
    final targetPath = objectPath ?? records.first.objectPath;
    final uri =
        _uri('/storage/v1/object/authenticated/$bucketName/$targetPath');
    final client = _httpClient ?? HttpClient();
    try {
      final request = await client.getUrl(uri);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer ${session.accessToken}')
        ..set('apikey', publishableKey);
      final response = await request.close();
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (chunk.length > 144 * 1024 * 1024 - builder.length) {
          throw const CloudBackupRequestException(
              statusCode: 413, message: '备份过大');
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw CloudBackupRequestException(
          statusCode: response.statusCode,
          message: utf8.decode(bytes, allowMalformed: true),
        );
      }
      return bytes;
    } finally {
      if (_httpClient == null) {
        client.close(force: true);
      }
    }
  }

  @override
  Future<List<CloudBackupRemoteBackup>> listBackups(
      {required CloudBackupSession session, int limit = 5}) async {
    final rows = await _sendJsonList(
        method: 'POST',
        path: '/rest/v1/rpc/qrscan_list_backups_desktop',
        headers: {
          HttpHeaders.authorizationHeader: 'Bearer ${session.accessToken}',
          'apikey': publishableKey
        },
        body: {
          'per_account_limit': limit
        });
    return rows
        .whereType<Map>()
        .map((r) => CloudBackupRemoteBackup(
              objectPath: r['object_path'].toString(),
              fileName: r['file_name'].toString(),
              createdAt: DateTime.parse(r['created_at'].toString()),
              sizeBytes: int.tryParse(r['size_bytes'].toString()),
              isCurrentAccount: r['is_current_account'] == true,
            ))
        .toList();
  }

  @override
  Future<List<CloudBackupRemoteBackup>> listAttendanceBackups({
    required CloudBackupSession session,
    required String accountKey,
  }) async {
    _requireOwnAttendance(session, accountKey);
    accountKey = session.email.trim().toLowerCase();
    final expectedPath = CloudBackupService.attendanceObjectPath(accountKey);
    // Object URLs are decoded by Storage's router, but the JSON list prefix
    // is literal. Keep transport paths encoded and query the stored name.
    final storedPath = Uri.decodeComponent(expectedPath);
    final prefix = p.posix.dirname(storedPath);
    final response = await _sendJsonList(
      method: 'POST',
      path: '/storage/v1/object/list/$bucketName',
      headers: {
        HttpHeaders.authorizationHeader: 'Bearer ${session.accessToken}',
        'apikey': publishableKey,
      },
      body: {
        'prefix': prefix,
        'search': 'latest.attendance.json',
        'limit': 10,
        'sortBy': {'column': 'updated_at', 'order': 'desc'},
      },
    );
    return response
        .whereType<Map>()
        .map((row) =>
            _remoteBackupFromJson(row, prefix: prefix, preferUpdatedAt: true))
        .whereType<CloudBackupRemoteBackup>()
        .where((row) => row.objectPath == storedPath)
        .map((row) => CloudBackupRemoteBackup(
              objectPath: expectedPath,
              fileName: row.fileName,
              createdAt: row.createdAt,
              sizeBytes: row.sizeBytes,
            ))
        .toList();
  }

  @override
  Future<void> deleteBackups({
    required CloudBackupSession session,
    required List<String> objectPaths,
  }) async {
    if (objectPaths.isEmpty) {
      return;
    }
    await _sendJsonList(
      method: 'DELETE',
      path: '/storage/v1/object/$bucketName',
      headers: {
        HttpHeaders.authorizationHeader: 'Bearer ${session.accessToken}',
        'apikey': publishableKey,
      },
      body: {'prefixes': objectPaths},
    );
  }

  @override
  Future<List<CloudManagedAccount>> listAccounts({
    required CloudBackupSession session,
  }) async {
    final response = await _sendFunctionJson(
      session: session,
      body: {'action': 'list'},
    );
    final accounts = response['accounts'];
    if (accounts is! List) {
      return const [];
    }
    return accounts
        .whereType<Map>()
        .map((item) => CloudManagedAccount.fromJson(item.cast()))
        .where((account) => account.email.isNotEmpty)
        .toList();
  }

  @override
  Future<void> createAccount({
    required CloudBackupSession session,
    required String email,
    required String password,
    required CloudBackupRole role,
  }) async {
    await _sendFunctionJson(
      session: session,
      body: {
        'action': 'create',
        'email': email.trim(),
        'password': password,
        'role': role.name,
      },
    );
  }

  @override
  Future<void> updateAccountPassword({
    required CloudBackupSession session,
    required String email,
    required String password,
  }) async {
    await _sendFunctionJson(
      session: session,
      body: {
        'action': 'updatePassword',
        'email': email.trim(),
        'password': password,
      },
    );
  }

  @override
  Future<void> deleteAccount({
    required CloudBackupSession session,
    required String email,
  }) async {
    await _sendFunctionJson(
      session: session,
      body: {
        'action': 'delete',
        'email': email.trim(),
      },
    );
  }

  Future<Map<String, Object?>> _sendJson({
    required String method,
    required String path,
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
    Map<String, Object?>? body,
    bool retryable = false,
  }) async {
    final attempts = retryable ? 3 : 1;
    Object? lastError;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      final client = _httpClient ?? HttpClient();
      client.connectionTimeout = const Duration(seconds: 20);
      client.idleTimeout = const Duration(seconds: 20);
      try {
        final request = await client.openUrl(method, _uri(path, query));
        request.persistentConnection = false;
        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        headers.forEach(request.headers.set);
        if (body != null) {
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        final text = await response.transform(utf8.decoder).join();
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw CloudBackupRequestException(
            statusCode: response.statusCode,
            message: text,
          );
        }
        final decoded = jsonDecode(text);
        return decoded is Map<String, Object?> ? decoded : <String, Object?>{};
      } on SocketException catch (error) {
        lastError = error;
        if (attempt >= attempts) {
          throw CloudBackupRequestException(
            statusCode: 0,
            message: error.toString(),
          );
        }
        await Future<void>.delayed(Duration(milliseconds: attempt * 350));
      } on HandshakeException catch (error) {
        lastError = error;
        if (attempt >= attempts) {
          throw CloudBackupRequestException(
            statusCode: 0,
            message: error.toString(),
          );
        }
        await Future<void>.delayed(Duration(milliseconds: attempt * 350));
      } finally {
        if (_httpClient == null) {
          client.close(force: true);
        }
      }
    }
    throw CloudBackupRequestException(
      statusCode: 0,
      message: lastError?.toString() ?? 'Unknown network error',
    );
  }

  Future<List<Object?>> _sendJsonList({
    required String method,
    required String path,
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
    Map<String, Object?>? body,
  }) async {
    final client = _httpClient ?? HttpClient();
    try {
      final request = await client.openUrl(method, _uri(path, query));
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      headers.forEach(request.headers.set);
      if (body != null) {
        request.write(jsonEncode(body));
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw CloudBackupRequestException(
          statusCode: response.statusCode,
          message: text,
        );
      }
      final decoded = jsonDecode(text);
      return decoded is List ? decoded.cast<Object?>() : const <Object?>[];
    } finally {
      if (_httpClient == null) {
        client.close(force: true);
      }
    }
  }

  Future<Map<String, Object?>> _sendFunctionJson({
    required CloudBackupSession session,
    required Map<String, Object?> body,
  }) {
    if (!session.canManageAccounts) {
      return Future.error(const CloudBackupPermissionException());
    }
    return _sendJson(
      method: 'POST',
      path: '/functions/v1/$accountManagerFunction',
      headers: {
        HttpHeaders.authorizationHeader: 'Bearer ${session.accessToken}',
        'apikey': publishableKey,
      },
      body: body,
      retryable: body['action'] == 'list',
    );
  }

  CloudBackupRemoteBackup? _remoteBackupFromJson(
    Map json, {
    String prefix = 'history',
    bool preferUpdatedAt = false,
  }) {
    final rawName = json['name']?.toString();
    if (rawName == null || rawName.isEmpty) {
      return null;
    }
    final fileName = p.basename(rawName);
    final objectPath = rawName.startsWith('$prefix/')
        ? rawName
        : p.posix.join(prefix, rawName);
    final createdAt = DateTime.tryParse(
          (preferUpdatedAt ? json['updated_at'] : json['created_at'])
                  ?.toString() ??
              (preferUpdatedAt ? json['created_at'] : json['updated_at'])
                  ?.toString() ??
              '',
        ) ??
        _createdAtFromHistoryFileName(fileName) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final metadata = json['metadata'];
    final rawSize = metadata is Map ? metadata['size'] : null;
    final sizeBytes = rawSize is int ? rawSize : int.tryParse('$rawSize');
    return CloudBackupRemoteBackup(
      objectPath: objectPath,
      fileName: fileName,
      createdAt: createdAt,
      sizeBytes: sizeBytes,
    );
  }

  Uri _uri(String path, [Map<String, String> query = const {}]) {
    final base = Uri.parse(projectUrl);
    return base.replace(
        path: path, queryParameters: query.isEmpty ? null : query);
  }

  DateTime? _createdAtFromHistoryFileName(String fileName) {
    final match = RegExp(r'^(\d{8})-(\d{6})-').firstMatch(fileName);
    if (match == null) {
      return null;
    }
    final date = match.group(1)!;
    final time = match.group(2)!;
    return DateTime(
      int.parse(date.substring(0, 4)),
      int.parse(date.substring(4, 6)),
      int.parse(date.substring(6, 8)),
      int.parse(time.substring(0, 2)),
      int.parse(time.substring(2, 4)),
      int.parse(time.substring(4, 6)),
    );
  }
}

class CloudBackupService {
  CloudBackupService({
    required this.api,
    this.documentsDirectoryProvider,
    this.nowProvider,
  });

  final CloudBackupApi api;
  final CloudDocumentsDirectoryProvider? documentsDirectoryProvider;
  final CloudNowProvider? nowProvider;

  void _checkVault(VaultSession? vault, int? generation) {
    if (!identical(VaultSession.active, vault) ||
        vault?.generation != generation) {
      throw StateError('安全会话已改变');
    }
    vault?.requireUnlocked();
  }

  Future<Uint8List> _checkEncryptedPackage(File file) async {
    final vault = VaultSession.active;
    vault?.requireUnlocked();
    if (await file.length() > 144 * 1024 * 1024) throw StateError('备份过大');
    final bytes = await file.readAsBytes();
    if (bytes.length > 144 * 1024 * 1024) throw StateError('备份过大');
    if (vault == null || !PortableBackup.isBuiltInEnvelope(bytes)) {
      throw StateError('云端只接受应用内置加密备份');
    }
    await AppBackupCodec(vault.crypto).readPayload(
      bytes,
      (payload, key) async {},
    );
    return bytes;
  }

  Future<CloudBackupSession?> loadSavedSession() async {
    final vault = VaultSession.active;
    final generation = vault?.generation;
    _checkVault(vault, generation);
    final file = await _sessionFile();
    if (!await file.exists()) {
      return null;
    }
    try {
      final decoded = jsonDecode(await SecurityFiles.readText(file) ?? '{}');
      _checkVault(vault, generation);
      if (decoded is Map<String, Object?>) {
        if (decoded['sessionScope'] != api.sessionScope) {
          await file.delete();
          return null;
        }
        final session = CloudBackupSession.fromJson(decoded);
        if (session.email.isNotEmpty && session.accessToken.isNotEmpty) {
          return session;
        }
      }
    } on StateError {
      rethrow;
    } on VaultAuthenticationException {
      rethrow;
    } catch (_) {}
    return null;
  }

  Future<CloudBackupSession> signIn({
    required String email,
    required String password,
  }) async {
    final vault = VaultSession.active;
    final generation = vault?.generation;
    _checkVault(vault, generation);
    final session = await api.signIn(email: email, password: password);
    _checkVault(vault, generation);
    await _saveSession(session, vault, generation);
    return session;
  }

  Future<void> signOut() async {
    final vault = VaultSession.active;
    final generation = vault?.generation;
    _checkVault(vault, generation);
    final file = await _sessionFile();
    _checkVault(vault, generation);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> uploadPackage({
    required CloudBackupSession session,
    required File packageFile,
  }) async {
    final vault = VaultSession.active;
    final generation = vault?.generation;
    _checkVault(vault, generation);
    final uploadBytes = await _checkEncryptedPackage(packageFile);
    _checkVault(vault, generation);
    if (!session.canUpload) {
      throw const CloudBackupPermissionException();
    }
    final stage = vault == null
        ? null
        : await Directory.systemTemp.createTemp('jiemei-cloud-upload-');
    final uploadFile = stage == null
        ? packageFile
        : File(p.join(stage.path, p.basename(packageFile.path)));
    try {
      if (stage != null) {
        await uploadFile.writeAsBytes(uploadBytes, flush: true);
      }
      await _withFreshSession(session, (freshSession) async {
        _checkVault(vault, generation);
        await api.uploadPackage(session: freshSession, packageFile: uploadFile);
        _checkVault(vault, generation);
      });
    } finally {
      await stage?.delete(recursive: true);
    }
  }

  final _restoreDownloads = <String>{};

  /// Only remove files created by this service for one restore operation.
  Future<void> releaseRestoreDownload(File file) async {
    if (!_restoreDownloads.remove(file.path)) return;
    try {
      if (await file.exists()) await file.delete();
      await file.parent.delete();
    } on FileSystemException {
      // Cleanup must not mask the restore result.
    }
  }

  Future<File> downloadPackage({
    required CloudBackupSession session,
    CloudBackupRemoteBackup? backup,
  }) async {
    final vault = VaultSession.active;
    final generation = vault?.generation;
    _checkVault(vault, generation);
    final bytes = await _withFreshSession(
      session,
      (freshSession) => api.downloadPackage(
        session: freshSession,
        objectPath: backup?.objectPath,
      ),
    );
    _checkVault(vault, generation);
    if (bytes.length > 144 * 1024 * 1024 ||
        (PortableBackup.isBuiltInEnvelope(bytes) && vault == null) ||
        VaultSession.isEncryptedFile(bytes)) {
      throw StateError('备份包无效或过大');
    }
    final documentsDir = await _documentsDirectory();
    final cloudDir = Directory(p.join(documentsDir.path, 'cloud_backups'));
    await cloudDir.create(recursive: true);
    final stamp = _fileStamp((nowProvider ?? DateTime.now)());
    final staging = await cloudDir.createTemp('restore-');
    final file = File(p.join(staging.path, 'jiemei-cloud-$stamp.jiemei'));
    try {
      _checkVault(vault, generation);
      // Cloud history may contain the previous plaintext ZIP format. Keep the
      // downloaded package bytes intact so the importer can recognize and
      // migrate it; do not wrap it as a local settings file.
      await file.writeAsBytes(bytes, flush: true);
      _checkVault(vault, generation);
      _restoreDownloads.add(file.path);
      return file;
    } catch (_) {
      try {
        if (await file.exists()) await file.delete();
        await staging.delete();
      } on FileSystemException {
        // Preserve the original download error.
      }
      rethrow;
    }
  }

  Future<List<CloudBackupRemoteBackup>> listBackups(
          {required CloudBackupSession session, int limit = 5}) =>
      _withFreshSession(
          session, (fresh) => api.listBackups(session: fresh, limit: limit));

  Future<List<CloudBackupRemoteBackup>> listAttendanceBackups({
    required CloudBackupSession session,
    required String accountKey,
  }) async {
    _requireOwnAttendance(session, accountKey);
    accountKey = session.email.trim().toLowerCase();
    final rows = await _withFreshSession(
        session,
        (freshSession) => api.listAttendanceBackups(
            session: freshSession, accountKey: accountKey));
    final expectedPath = attendanceObjectPath(accountKey);
    return rows
        .where((row) => row.objectPath == expectedPath)
        .map((row) => CloudBackupRemoteBackup(
              objectPath: row.objectPath,
              fileName: attendanceBackupName(row.createdAt.toLocal()),
              createdAt: row.createdAt,
              sizeBytes: row.sizeBytes,
            ))
        .toList();
  }

  Future<void> uploadAttendanceBackup({
    required CloudBackupSession session,
    required String accountKey,
    required String jsonText,
  }) async {
    _requireOwnAttendance(session, accountKey);
    accountKey = session.email.trim().toLowerCase();
    final data = jsonDecode(jsonText);
    if (data is! Map<String, dynamic> ||
        data['type'] != 'attendance-backup' ||
        data['accountKey'] != accountKey.trim().toLowerCase() ||
        data['records'] is! List ||
        (data['records'] as List).isEmpty) {
      throw StateError('没有可上传的签到记录或账号不一致，云端备份未改动');
    }
    final documentsDir = await _documentsDirectory();
    final cloudDir = Directory(p.join(documentsDir.path, 'cloud_backups'));
    await cloudDir.create(recursive: true);
    final staging = await cloudDir.createTemp('attendance-upload-');
    final file = File(p.join(staging.path, 'attendance.json'));
    try {
      final vault = VaultSession.active;
      final generation = vault?.generation;
      _checkVault(vault, generation);
      final payload = Uint8List.fromList(utf8.encode(jsonText));
      if (vault == null) throw StateError('备份加密服务尚未初始化');
      final bytes = await AppBackupCodec(vault.crypto).encode(payload);
      _checkVault(vault, generation);
      await file.writeAsBytes(bytes, flush: true);
      await _withFreshSession(
        session,
        (freshSession) => api.uploadPackage(
          session: freshSession,
          packageFile: file,
          objectPath: attendanceObjectPath(accountKey),
        ),
      );
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // Cleanup must not turn an accepted upload into a failed backup.
      }
    }
  }

  Future<List<CloudManagedAccount>> listAccounts({
    required CloudBackupSession session,
  }) {
    return _withFreshSession(
      session,
      (freshSession) => api.listAccounts(session: freshSession),
    );
  }

  Future<void> createAccount({
    required CloudBackupSession session,
    required String email,
    required String password,
    required CloudBackupRole role,
  }) {
    return _withFreshSession(
      session,
      (freshSession) => api.createAccount(
        session: freshSession,
        email: email,
        password: password,
        role: role,
      ),
    );
  }

  Future<void> updateAccountPassword({
    required CloudBackupSession session,
    required String email,
    required String password,
  }) {
    return _withFreshSession(
      session,
      (freshSession) => api.updateAccountPassword(
        session: freshSession,
        email: email,
        password: password,
      ),
    );
  }

  Future<void> deleteAccount({
    required CloudBackupSession session,
    required String email,
  }) {
    return _withFreshSession(
      session,
      (freshSession) => api.deleteAccount(
        session: freshSession,
        email: email,
      ),
    );
  }

  Future<String> downloadAttendanceBackup({
    required CloudBackupSession session,
    required String accountKey,
  }) async {
    _requireOwnAttendance(session, accountKey);
    accountKey = session.email.trim().toLowerCase();
    final vault = VaultSession.active;
    final generation = vault?.generation;
    _checkVault(vault, generation);
    final bytes = await _withFreshSession(
      session,
      (freshSession) => api.downloadPackage(
        session: freshSession,
        objectPath: attendanceObjectPath(accountKey),
      ),
    );
    _checkVault(vault, generation);
    List<int> payload = bytes;
    try {
      if (PortableBackup.isBuiltInEnvelope(bytes)) {
        if (vault == null) throw StateError('请先打开应用安全会话');
        payload = await AppBackupCodec(vault.crypto)
            .decode(Uint8List.fromList(bytes));
      } else if (PortableBackup.isEnvelope(bytes)) {
        final legacyCode = vault is MobileBackupSession
            ? await _readPreviousAttendanceKey(vault)
            : null;
        _checkVault(vault, generation);
        if (vault == null || legacyCode == null) {
          throw const _AttendanceBackupReadException(
              '本机没有这份旧签到备份的密钥。请在保留原应用数据的原手机恢复；本机签到未改动。');
        }
        // Only use the credential the previous app saved on this device. The
        // legacy authenticated decoder must succeed before returning any data.
        payload = await SecureBackupCodec(vault.crypto)
            .decode(Uint8List.fromList(bytes), legacyCode);
      }
    } on BackupAuthenticationException {
      throw const _AttendanceBackupReadException(
          '签到备份校验失败，可能来自其他手机或文件已损坏；本机签到未改动。');
    }
    _checkVault(vault, generation);
    try {
      final text = utf8.decode(payload);
      final data = jsonDecode(text);
      if (data is! Map<String, dynamic> ||
          data['type'] != 'attendance-backup' ||
          data['rules'] is! List ||
          data['records'] is! List) {
        throw const FormatException('invalid attendance backup');
      }
      return text;
    } on FormatException {
      throw const _AttendanceBackupReadException('这不是完整的签到备份；本机签到未改动。');
    }
  }

  Future<String?> _readPreviousAttendanceKey(MobileBackupSession vault) async {
    final path = p.join(vault.root.path, 'security', 'mobile-backup-code.txt');
    try {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final input = await File(path).open();
      try {
        final bytes = await input.read(65);
        if (bytes.length > 64) return null;
        final code = utf8.decode(bytes).trim();
        return RegExp(r'^[0-9A-F]{32}$').hasMatch(code) ? code : null;
      } finally {
        await input.close();
      }
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _saveSession(
      CloudBackupSession session, VaultSession? vault, int? generation) async {
    _checkVault(vault, generation);
    final file = await _sessionFile();
    await file.parent.create(recursive: true);
    _checkVault(vault, generation);
    await SecurityFiles.writeText(
        file,
        jsonEncode({
          ...session.toJson(),
          'sessionScope': api.sessionScope,
        }));
    _checkVault(vault, generation);
  }

  Future<T> _withFreshSession<T>(
    CloudBackupSession session,
    Future<T> Function(CloudBackupSession session) action,
  ) async {
    final vault = VaultSession.active;
    final generation = vault?.generation;
    _checkVault(vault, generation);
    final freshSession = await _refreshIfExpired(session, vault, generation);
    _checkVault(vault, generation);
    try {
      final result = await action(freshSession);
      _checkVault(vault, generation);
      return result;
    } on CloudBackupRequestException catch (error) {
      if (!_looksLikeExpiredToken(error) || freshSession.refreshToken == null) {
        rethrow;
      }
      final refreshed = await api.refreshSession(session: freshSession);
      _checkVault(vault, generation);
      await _saveSession(refreshed, vault, generation);
      final result = await action(refreshed);
      _checkVault(vault, generation);
      return result;
    }
  }

  Future<CloudBackupSession> _refreshIfExpired(
    CloudBackupSession session,
    VaultSession? vault,
    int? generation,
  ) async {
    final expiresAt = _jwtExpiresAt(session.accessToken);
    if (expiresAt == null || session.refreshToken == null) {
      return session;
    }
    final now = (nowProvider ?? DateTime.now)().toUtc();
    if (expiresAt.isAfter(now.add(const Duration(minutes: 2)))) {
      return session;
    }
    final refreshed = await api.refreshSession(session: session);
    _checkVault(vault, generation);
    await _saveSession(refreshed, vault, generation);
    return refreshed;
  }

  DateTime? _jwtExpiresAt(String token) {
    final parts = token.split('.');
    if (parts.length != 3) {
      return null;
    }
    try {
      final payload =
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final decoded = jsonDecode(payload);
      if (decoded is! Map) {
        return null;
      }
      final rawExp = decoded['exp'];
      final exp = rawExp is int ? rawExp : int.tryParse('$rawExp');
      if (exp == null) {
        return null;
      }
      return DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true);
    } catch (_) {
      return null;
    }
  }

  bool _looksLikeExpiredToken(CloudBackupRequestException error) {
    final message = error.message.toLowerCase();
    return message.contains('exp') ||
        message.contains('jwt') ||
        message.contains('expired');
  }

  Future<File> _sessionFile() async {
    final documentsDir = await _documentsDirectory();
    return File(p.join(documentsDir.path, 'cloud_backups', 'session.json'));
  }

  Future<Directory> _documentsDirectory() {
    final provider = documentsDirectoryProvider;
    if (provider != null) {
      return provider();
    }
    return appDocumentsDirectory();
  }

  String _fileStamp(DateTime value) {
    String pad2(int n) => n.toString().padLeft(2, '0');
    return '${value.year}${pad2(value.month)}${pad2(value.day)}-'
        '${pad2(value.hour)}${pad2(value.minute)}${pad2(value.second)}';
  }

  static String attendanceObjectPath(String accountKey) =>
      'attendance/${_safeAccountPath(accountKey)}/latest.attendance.json';

  static String _safeAccountPath(String accountKey) {
    final normalized = accountKey.trim().toLowerCase();
    final effective = normalized.isEmpty ? 'local' : normalized;
    return Uri.encodeComponent(effective);
  }
}

class AttendanceBackupAccessException extends CloudBackupPermissionException {
  const AttendanceBackupAccessException();
  @override
  String toString() => '仅允许访问当前登录账号的打卡云备份，请先切换到对应云账号';
}

class CloudBackupPermissionException implements Exception {
  const CloudBackupPermissionException();
}

class CloudBackupRequestException implements Exception {
  const CloudBackupRequestException({
    required this.statusCode,
    required this.message,
  });

  final int statusCode;
  final String message;

  String get debugMessage {
    final normalized = _compactMessage(message);
    if (statusCode == 0) {
      return '云端连接失败，请检查网络后重试';
    }
    if (_looksLikeInvalidLogin(normalized)) {
      return '账号或密码错误，请重新输入';
    }
    final hint = normalized.toLowerCase().contains('exp')
        ? '。可能是云账号登录已过期，请退出云账号后重新登录'
        : '';
    return 'HTTP $statusCode：$normalized$hint';
  }

  @override
  String toString() =>
      'CloudBackupRequestException(statusCode: $statusCode, message: $message)';

  static String _compactMessage(String value) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        final innerMessage = decoded['message']?.toString();
        final error = decoded['error']?.toString();
        final status = decoded['statusCode']?.toString();
        return [
          if (status != null) 'status=$status',
          if (error != null) 'error=$error',
          if (innerMessage != null) innerMessage,
        ].join(' · ');
      }
    } catch (_) {}
    return value.trim().isEmpty ? '无返回内容' : value.trim();
  }

  static bool _looksLikeInvalidLogin(String value) {
    final lower = value.toLowerCase();
    return lower.contains('invalid login credentials') ||
        lower.contains('invalid_grant') ||
        lower.contains('email not confirmed');
  }
}
