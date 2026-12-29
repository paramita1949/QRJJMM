// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_windows/features/transfer/lan_transfer_screen.dart';

class _Api implements CloudBackupApi {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Backup extends BackupService {
  const _Backup() : super(databaseFileName: 'fixture.sqlite');
  @override
  Future<BackupSchedule> getBackupSchedule() async => BackupSchedule.off;
  @override
  Future<BackupResult?> runAutoBackupIfDue() async => null;
  @override
  Future<List<BackupSnapshot>> listLocalBackups() async => [];
}

class _Cloud extends CloudBackupService {
  _Cloud() : super(api: _Api());
  final created = <String>[];
  final changed = <String>[];
  @override
  Future<List<CloudBackupRemoteBackup>> listBackups(
          {required CloudBackupSession session, int limit = 5}) async =>
      [];
  @override
  Future<List<CloudManagedAccount>> listAccounts(
          {required CloudBackupSession session}) async =>
      [
        const CloudManagedAccount(
            email: 'pc@example.test', role: CloudBackupRole.viewer)
      ];
  @override
  Future<void> createAccount(
      {required CloudBackupSession session,
      required String email,
      required String password,
      required CloudBackupRole role}) async {
    created.add(password);
  }

  @override
  Future<void> updateAccountPassword(
      {required CloudBackupSession session,
      required String email,
      required String password}) async {
    changed.add(password);
  }
}

void main() {
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('custom account passwords width=$width scale=$scale',
          (t) async {
        t.view.physicalSize = Size(width, 768);
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          t.view.resetPhysicalSize();
          t.view.resetDevicePixelRatio();
          t.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final cloud = _Cloud();
        await t.pumpWidget(MaterialApp(
            home: LanTransferScreen(
                desktop: true,
                backupService: const _Backup(),
                cloudBackupService: cloud,
                initialCloudSession: const CloudBackupSession(
                    email: 'admin@example.test',
                    role: CloudBackupRole.admin,
                    accessToken: 'fixture'))));
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('账号管理'));
        await t.pumpAndSettle();
        await t.tap(find.text('新建'));
        await t.pumpAndSettle();
        final fields = find.byType(TextField);
        final password = fields.at(1);
        expect(t.widget<TextField>(password).controller!.text, isEmpty);
        expect(find.textContaining('qqmima'), findsNothing);
        await t.enterText(fields.first, 'new@example.test');
        await t.tap(find.text('创建'));
        await t.pumpAndSettle();
        expect(find.text('密码至少 6 位'), findsOneWidget);
        expect(cloud.created, isEmpty);
        await t.enterText(password, 'Chosen-Password-123');
        final surface = find.descendant(
            of: find.byType(AlertDialog).last,
            matching: find.byWidgetPredicate(
                (w) => w is Material && w.type == MaterialType.card));
        final dialogRect = t.getRect(surface.first);
        expect(dialogRect.left, greaterThanOrEqualTo(0));
        expect(dialogRect.right, lessThanOrEqualTo(width));
        expect(dialogRect.width, lessThanOrEqualTo(420));
        expect(t.getSize(password).width, lessThanOrEqualTo(361));
        print(
            'CREATE width=$width scale=$scale dialog=$dialogRect passwordWidth=${t.getSize(password).width}');
        await t.tap(find.text('创建'));
        await t.pumpAndSettle();
        expect(cloud.created, ['Chosen-Password-123']);
        await t.tap(find.byTooltip('修改密码'));
        await t.pumpAndSettle();
        final newPassword = find.byType(TextField).last;
        expect(t.widget<TextField>(newPassword).controller!.text, isEmpty);
        await t.tap(find.text('保存密码'));
        await t.pumpAndSettle();
        expect(cloud.changed, isEmpty);
        expect(find.text('密码至少 6 位'), findsOneWidget);
        await t.enterText(newPassword, 'Replacement-123');
        await t.tap(find.text('保存密码'));
        await t.pumpAndSettle();
        expect(cloud.changed, ['Replacement-123']);
        await t.tap(find.text('新建'));
        await t.pumpAndSettle();
        expect(
            t.widget<TextField>(find.byType(TextField).last).controller!.text,
            isEmpty);
        await t.tap(find.text('取消'));
        await t.pumpAndSettle();
        expect(cloud.created.length, 1);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      });
    }
  }
}
