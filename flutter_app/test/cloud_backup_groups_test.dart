// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_groups.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';

void main() {
  for (final width in [360.0, 419.0, 420.0, 800.0, 1024.0, 1366.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('account tabs preserve exact selection $width $scale',
          (t) async {
        t.view.physicalSize = Size(width, 768);
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          t.view.resetPhysicalSize();
          t.view.resetDevicePixelRatio();
          t.platformDispatcher.clearTextScaleFactorTestValue();
        });
        CloudBackupRemoteBackup item(String id, int seq) =>
            CloudBackupRemoteBackup(
                objectPath: 'accounts/$id/2026.12.29/00000$seq.jiemei',
                fileName: 'not-visible.jiemei',
                createdAt: DateTime(2026, 12, 29),
                sizeBytes: 333506);
        final a = item('ABCDEF012345', 2), b = item('123456ABCDEF', 1);
        CloudBackupRemoteBackup? restored;
        await t.pumpWidget(MaterialApp(
            home: Scaffold(
                body: CloudBackupGroups(
                    backups: [a, b],
                    busy: false,
                    onRestore: (r) => restored = r))));
        expect(find.text('2026.12.29 · 2'), findsOneWidget);
        expect(find.textContaining('.jiemei'), findsNothing);
        await t.ensureVisible(find.text('123456ABCDEF'));
        await t.pumpAndSettle();
        await t.tap(find.text('123456ABCDEF'));
        await t.pumpAndSettle();
        expect(find.text('2026.12.29 · 2'), findsNothing);
        expect(find.text('2026.12.29 · 1'), findsOneWidget);
        await t.tap(find.text('恢复'));
        expect(restored, same(b));
        print(
            ['GROUP', width, scale, t.getRect(find.byType(CloudBackupGroups))]);
        expect(t.takeException(), isNull);
      });
    }
  }
  test('only designated root may manage accounts', () {
    expect(
        const CloudBackupSession(
                email: 'admin@jiemei.com',
                role: CloudBackupRole.admin,
                accessToken: 'x')
            .canManageAccounts,
        isTrue);
    expect(
        const CloudBackupSession(
                email: 'b@example.test',
                role: CloudBackupRole.admin,
                accessToken: 'x')
            .canManageAccounts,
        isFalse);
  });
}
