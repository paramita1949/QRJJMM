import 'package:flutter/material.dart';
import 'dart:async';
import 'package:qrscan_windows/features/transfer/backup_service.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_windows/features/transfer/cloud_auto_backup_service.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart'
    show NativeCrypto;
import 'package:sodium_libs/sodium_libs_sumo.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/shared/theme/app_theme.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'package:qrscan_windows/features/license/workers_license_client.dart';
import 'package:qrscan_windows/features/license/workers_license_gate.dart';

/// Initialize the public-key verifier before constructing the desktop shell.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final crypto = NativeCrypto(await SodiumSumoInit.init());
  final client = WorkersLicenseClient(
    crypto: crypto,
    publicKeySpki:
        'MCowBQYDK2VwAyEAT2NeXVITv6KxOAPQTo77MFX+hbvRJ5AGCkdoJoFT0Y8=',
    productId: '5d486b7c-5dc2-447c-a483-f0569d8d789f',
  );
  final updates = WindowsUpdateController(WindowsUpdateService());
  // Do not hold the first frame on the local documents directory or settings
  // file. The app loads its preferences asynchronously and
  // can show its normal loading state while that work completes.
  runApp(QrScanApp(updates: updates, licenseClient: client));
  WidgetsBinding.instance.addPostFrameCallback((_) => updates.check());
}

class QrScanApp extends StatefulWidget {
  const QrScanApp({
    super.key,
    this.database,
    this.desktopPreferences,
    this.updates,
    this.licenseClient,
  });

  final AppDatabase? database;
  final DesktopPreferences? desktopPreferences;
  final WindowsUpdateController? updates;
  final WorkersLicenseClient? licenseClient;

  @override
  State<QrScanApp> createState() => _QrScanAppState();
}

class _QrScanAppState extends State<QrScanApp> with WidgetsBindingObserver {
  Timer? _cloudTimer;
  DateTime? _lastCloudAttempt;
  final _cloudAuto = DesktopCloudAutoBackupService(
      backupService: const BackupService(databaseFileName: 'jiemei.sqlite'),
      cloudService: CloudBackupService(api: SupabaseCloudBackupApi()));
  Future<void> _checkCloudBackup() async {
    // A failed network request is retried, but not every minute indefinitely.
    final now = DateTime.now();
    if (_lastCloudAttempt != null &&
        now.difference(_lastCloudAttempt!) < const Duration(minutes: 5)) {
      return;
    }
    _lastCloudAttempt = now;
    try {
      await _cloudAuto.runIfDue();
    } catch (_) {/* Retry while running/resumed. */}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_checkCloudBackup());
  }

  late AppDatabase _database;
  int _databaseVersion = 0;
  DesktopPreferences? _desktopPreferences;

  @override
  void initState() {
    super.initState();
    if (widget.licenseClient != null && widget.database == null) {
      WidgetsBinding.instance.addObserver(this);
      unawaited(_checkCloudBackup());
      _cloudTimer = Timer.periodic(
          const Duration(minutes: 5), (_) => unawaited(_checkCloudBackup()));
    }
    _database = widget.database ?? AppDatabase();
    _desktopPreferences = widget.desktopPreferences ?? DesktopPreferences();
    if (widget.desktopPreferences == null) {
      _loadPreferences();
    }
  }

  Future<void> _loadPreferences() async {
    final preferences = await DesktopPreferences.load();
    if (!mounted) {
      preferences.dispose();
      return;
    }
    final previous = _desktopPreferences;
    setState(() => _desktopPreferences = preferences);
    previous?.dispose();
  }

  @override
  void dispose() {
    _cloudTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (widget.database == null) {
      _database.close();
    }
    if (widget.desktopPreferences == null) _desktopPreferences?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preferences = _desktopPreferences;
    if (preferences != null) {
      return ListenableBuilder(
        listenable: preferences,
        builder: (context, _) => _buildApp(preferences),
      );
    }
    return _buildApp(null);
  }

  Widget _buildApp(DesktopPreferences? preferences) {
    return MaterialApp(
      title: '洁美管家',
      debugShowCheckedModeBanner: false,
      theme: preferences?.theme ?? AppTheme.light(),
      darkTheme: preferences?.darkTheme,
      themeMode: preferences?.themeMode ?? ThemeMode.light,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: _desktopHome(preferences),
    );
  }

  Widget _desktopHome(DesktopPreferences? preferences) {
    final shell = DesktopShell(
      updateController: widget.updates,
      database: _database,
      preferences: preferences,
      refreshToken: _databaseVersion,
      onPrepareImport: _prepareImport,
      onImportCompleted: _importCompleted,
    );
    final client = widget.licenseClient;
    return client == null
        ? shell
        : WorkersLicenseGate(client: client, child: shell);
  }

  Future<void> _prepareImport() async {
    if (widget.database != null) {
      return;
    }
    await _database.close();
  }

  Future<void> _importCompleted({bool seedIfEmpty = false}) async {
    if (widget.database != null) {
      return;
    }
    _database = AppDatabase();
    if (!mounted) {
      return;
    }
    setState(() => _databaseVersion += 1);
  }
}
