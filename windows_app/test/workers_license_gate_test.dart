import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/license/workers_license_client.dart';
import 'package:qrscan_windows/features/license/workers_license_gate.dart';

class _Client extends Fake implements WorkersLicenseClient {
  _Client(this.restoreError);

  final String restoreError;
  String? submitted;

  @override
  Future<WorkersLicenseState> loadAndRefresh() async =>
      throw WorkersLicenseException(restoreError);

  @override
  Future<WorkersLicenseState> activate(String licenseKey,
      {String? deviceId}) async {
    submitted = licenseKey;
    throw const WorkersLicenseException('license_revoked');
  }
}

void main() {
  for (final width in [340.0, 800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('contact stays secondary at $width x $height / $scale',
            (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, height);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final client = _Client('activation_required');
          await tester.pumpWidget(MaterialApp(
            home: WorkersLicenseGate(client: client, child: const Text('工作台')),
          ));
          await tester.pumpAndSettle();
          final card = tester.getRect(find.byType(Card));
          expect(card.center.dx, closeTo(width / 2, 1));
          expect(card.width, width < 448 ? width - 48 : 400);
          expect(find.text('授权失效，请联系微信'), findsNothing);
          expect(find.byType(Image), findsNothing);
          expect(find.text('洁美管家'), findsOneWidget);
          expect(find.text('工作台'), findsNothing);

          final input = find.byType(TextField);
          await tester.enterText(input, 'TEST-LICENSE');
          await tester.tap(find.text('联系微信'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          final qr = tester.widget<Image>(find.byType(Image));
          expect((qr.image as AssetImage).assetName, 'WECHAT.png');
          expect(tester.getSize(find.byType(Image)).width,
              inInclusiveRange(160, 220));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(
              tester.widget<TextField>(input).controller!.text, 'TEST-LICENSE');

          await tester.tap(find.text('激活并继续'));
          await tester.pumpAndSettle();
          expect(client.submitted, 'TEST-LICENSE');
          expect(find.text('授权失效，请联系微信'), findsOneWidget);
          expect(find.text('工作台'), findsNothing);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('revalidates and blocks a revoked running session',
      (tester) async {
    final client = _SessionClient();
    await tester.pumpWidget(MaterialApp(
        home: WorkersLicenseGate(
            client: client, child: const Text('SESSION_WORKSPACE'))));
    await tester.pumpAndSettle();
    expect(find.text('SESSION_WORKSPACE'), findsOneWidget);
    client.error = 'license_revoked';
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(client.restores, 2);
    expect(find.text('SESSION_WORKSPACE'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('revalidates when returning to the foreground', (tester) async {
    final client = _SessionClient();
    await tester.pumpWidget(MaterialApp(
        home: WorkersLicenseGate(
            client: client, child: const Text('SESSION_WORKSPACE'))));
    await tester.pumpAndSettle();
    client.error = 'expired';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(client.restores, 2);
    expect(find.text('SESSION_WORKSPACE'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('blocks local access while an online refresh is still pending',
      (tester) async {
    final client = _SessionClient();
    await tester.pumpWidget(MaterialApp(
        home: WorkersLicenseGate(
            client: client, child: const Text('SESSION_WORKSPACE'))));
    await tester.pumpAndSettle();
    client.pending = Completer<WorkersLicenseState>();
    await tester.pump(const Duration(minutes: 1));
    client.error = 'offline_expired';
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('SESSION_WORKSPACE'), findsNothing);
    client.pending!
        .completeError(const WorkersLicenseException('offline_expired'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('keeps the workspace draft mounted through a lock and reconnect',
      (tester) async {
    final client = _SessionClient();
    final key = GlobalKey<_DraftState>();
    await tester.pumpWidget(MaterialApp(
        home: WorkersLicenseGate(client: client, child: _Draft(key: key))));
    await tester.pumpAndSettle();
    final original = key.currentState;
    await tester.enterText(find.byType(TextField), 'saved draft');
    client.error = 'license_revoked';
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.byType(_Draft), findsNothing);
    expect(key.currentState, same(original));
    client.error = null;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.byType(_Draft), findsOneWidget);
    expect(key.currentState, same(original));
    expect(original!.controller.text, 'saved draft');
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('keeps checking local access throughout a pending refresh',
      (tester) async {
    final client = _SessionClient();
    await tester.pumpWidget(MaterialApp(
        home: WorkersLicenseGate(
            client: client, child: const Text('SESSION_WORKSPACE'))));
    await tester.pumpAndSettle();
    client.pending = Completer<WorkersLicenseState>();
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    client.error = 'offline_expired';
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('SESSION_WORKSPACE'), findsNothing);
    expect(client.restores, 2);
    client.pending!
        .completeError(const WorkersLicenseException('offline_expired'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('checks local access on resume during a pending refresh',
      (tester) async {
    final client = _SessionClient();
    await tester.pumpWidget(MaterialApp(
        home: WorkersLicenseGate(
            client: client, child: const Text('SESSION_WORKSPACE'))));
    await tester.pumpAndSettle();
    client.pending = Completer<WorkersLicenseState>();
    await tester.pump(const Duration(minutes: 1));
    client.error = 'offline_expired';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('SESSION_WORKSPACE'), findsNothing);
    expect(client.restores, 2);
    client.pending!
        .completeError(const WorkersLicenseException('offline_expired'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('does not overlap checks and disposes periodic checks',
      (tester) async {
    final client = _SessionClient();
    await tester.pumpWidget(MaterialApp(
        home: WorkersLicenseGate(
            client: client, child: const Text('SESSION_WORKSPACE'))));
    await tester.pumpAndSettle();
    client.pending = Completer<WorkersLicenseState>();
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 2));
    expect(client.restores, 2);
    client.pending!.complete(client.state);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    final calls = client.restores;
    await tester.pump(const Duration(minutes: 2));
    expect(client.restores, calls);
  });
}

class _SessionClient extends Fake implements WorkersLicenseClient {
  int restores = 0;
  String? error;
  Completer<WorkersLicenseState>? pending;
  final state = WorkersLicenseState(
      licenseId: 'test',
      token: 'test',
      deviceId: 'test',
      issuedAt: DateTime.now().toUtc().toIso8601String(),
      offlineValidUntil: DateTime.now()
          .toUtc()
          .add(const Duration(days: 90))
          .toIso8601String(),
      expiresAt: null,
      entitlements: [],
      revalidateAfterDays: 89);
  @override
  WorkersLicenseState checkCached() {
    if (error != null) throw WorkersLicenseException(error!);
    return state;
  }

  @override
  Future<WorkersLicenseState> loadAndRefresh() async {
    restores++;
    if (error != null) throw WorkersLicenseException(error!);
    if (pending != null) return await pending!.future;
    return state;
  }
}

class _Draft extends StatefulWidget {
  const _Draft({super.key});
  @override
  State<_Draft> createState() => _DraftState();
}

class _DraftState extends State<_Draft> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: TextField(controller: controller));
}
