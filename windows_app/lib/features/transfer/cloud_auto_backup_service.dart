import 'dart:convert';
import 'dart:io';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';
import 'backup_service.dart';
import 'cloud_backup_service.dart';

/// Runs while desktop is open or resumed; no background Windows service.
class DesktopCloudAutoBackupService {
  DesktopCloudAutoBackupService(
      {required this.backupService,
      required this.cloudService,
      this.documentsDirectoryProvider,
      this.nowProvider});
  final BackupService backupService;
  final CloudBackupService cloudService;
  final Future<Directory> Function()? documentsDirectoryProvider;
  final DateTime Function()? nowProvider;
  static bool _running = false;
  Future<bool> runIfDue() async {
    if (_running) return false;
    _running = true;
    try {
      final session = await cloudService.loadSavedSession();
      if (session == null || !session.canUpload) return false;
      final now = (nowProvider ?? DateTime.now)();
      final key = '${cloudService.api.sessionScope}|${session.email.trim().toLowerCase()}';
      final docs =
          await (documentsDirectoryProvider ?? appDocumentsDirectory)();
      final file = File(p.join(docs.path, 'desktop_cloud_auto_state.json'));
      Map<String, dynamic> state = {};
      try {
        state = jsonDecode(await SecurityFiles.readText(file) ?? '{}')
            as Map<String, dynamic>;
      } on FormatException {/* Invalid local scheduling state: retry backup. */}
      final last = DateTime.tryParse(state[key]?.toString() ?? '');
      if (last != null &&
          !now.isBefore(last) &&
          now.difference(last) < const Duration(hours: 24)) {
        return false;
      }
      final package = await backupService.createCloudPackage();
      final current = await cloudService.loadSavedSession();
      if (current?.email != session.email ||
          current?.accessToken != session.accessToken) {
        return false;
      }
      await cloudService.uploadPackage(
          session: session, packageFile: File(package.filePath));
      state[key] = now.toIso8601String();
      await SecurityFiles.writeText(file, jsonEncode(state));
      return true;
    } finally {
      _running = false;
    }
  }
}
