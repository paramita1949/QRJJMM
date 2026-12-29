import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/attendance_dao.dart';
import 'package:qrscan_flutter/features/attendance/attendance_geofence_bridge.dart';
import 'package:qrscan_flutter/features/attendance/attendance_checkout_reminder_service.dart';
import 'package:qrscan_flutter/features/attendance/attendance_geofence_reminder_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_flutter/shared/utils/debug_event_log.dart';
import 'package:qrscan_flutter/shared/platform/platform_capabilities.dart';
import 'package:qrscan_flutter/shared/platform/file_export.dart';

const _defaultOfficeRadiusMeters = 500;
const _defaultProviderSummary = '系统融合定位（GPS/北斗/网络）';

class AttendanceRuleScreen extends StatefulWidget {
  const AttendanceRuleScreen({
    super.key,
    required this.database,
    this.accountKey = 'local',
    this.cloudBackupService,
  });

  final AppDatabase database;
  final String accountKey;
  final CloudBackupService? cloudBackupService;

  @override
  State<AttendanceRuleScreen> createState() => _AttendanceRuleScreenState();
}

class _AttendanceRuleScreenState extends State<AttendanceRuleScreen> {
  late final AttendanceDao _dao;
  late final CloudBackupService _cloudBackupService;
  bool _loading = true;
  bool _cloudBusy = false;
  final _wageController = TextEditingController();
  TimeOfDay _workStart = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _workEnd = const TimeOfDay(hour: 17, minute: 0);
  bool _restEnabled = true;
  TimeOfDay _restStart = const TimeOfDay(hour: 11, minute: 30);
  TimeOfDay _restEnd = const TimeOfDay(hour: 12, minute: 30);
  String? _restTimeError;
  final _latController = TextEditingController();
  final _lngController = TextEditingController();
  final _autoCheckinPopupTextController = TextEditingController();

  bool _geofenceEnabled = false;
  bool _checkoutReminderEnabled = false;
  bool _showLocalBackupRecords = false;
  bool _showCloudBackupRecords = false;
  bool _cloudRecordsLoaded = false;
  List<CloudBackupRemoteBackup> _cloudBackups = const [];
  String _providerSummary = _defaultProviderSummary;
  List<AttendanceBackupSnapshot> _backups = const [];
  GeofenceDailyState? _todayGeofenceState;

  Future<({double lat, double lng, String provider, double? accuracy})?>
      _resolveFenceLocation() async {
    final amap = await AttendanceGeofenceBridge.amapCurrentLocation();
    if (amap != null) {
      return (
        lat: amap.latitude,
        lng: amap.longitude,
        provider: '高德',
        accuracy: amap.accuracy,
      );
    }
    DebugEventLog.add('GEOFENCE_LOCATE', 'amap location unavailable');
    return null;
  }

  @override
  void initState() {
    super.initState();
    _dao = AttendanceDao(widget.database, accountKey: widget.accountKey);
    _cloudBackupService = widget.cloudBackupService ??
        CloudBackupService(api: SupabaseCloudBackupApi());
    _load();
  }

  @override
  void dispose() {
    _wageController.dispose();
    _latController.dispose();
    _lngController.dispose();
    _autoCheckinPopupTextController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final rule = await _dao.getRule();
    if (!mounted) return;
    _wageController.text = rule.hourlyWage.toStringAsFixed(2);
    final workStartParts = rule.workStartTime.split(':');
    final workEndParts = rule.workEndTime.split(':');
    _workStart = TimeOfDay(
        hour: int.parse(workStartParts[0]),
        minute: int.parse(workStartParts[1]));
    _workEnd = TimeOfDay(
        hour: int.parse(workEndParts[0]), minute: int.parse(workEndParts[1]));
    final parts = rule.restStartTime.split(':');
    final startMinutes = int.parse(parts[0]) * 60 + int.parse(parts[1]);
    _restEnabled = rule.restMinutes > 0;
    _restStart = TimeOfDay(hour: startMinutes ~/ 60, minute: startMinutes % 60);
    final endMinutes =
        (startMinutes + (rule.restMinutes > 0 ? rule.restMinutes : 60)) %
            Duration.minutesPerDay;
    _restEnd = TimeOfDay(hour: endMinutes ~/ 60, minute: endMinutes % 60);
    _restTimeError = null;
    _latController.text = rule.officeLat?.toString() ?? '';
    _lngController.text = rule.officeLng?.toString() ?? '';
    _autoCheckinPopupTextController.text = rule.autoCheckinPopupText ?? '';
    _geofenceEnabled = rule.geofenceEnabled;
    _checkoutReminderEnabled = rule.checkoutReminderEnabled;

    if (!mounted) return;
    setState(() => _loading = false);

    try {
      _backups = await _dao.listAttendanceBackups();
    } catch (e) {
      DebugEventLog.add('ATTENDANCE_RULE_LOAD', 'list backups failed: $e');
      _backups = const [];
    }
    try {
      _todayGeofenceState = await _dao.getTodayGeofenceState();
    } catch (e) {
      DebugEventLog.add('ATTENDANCE_RULE_LOAD', 'load today state failed: $e');
      _todayGeofenceState = null;
    }
    try {
      _providerSummary = await AttendanceGeofenceBridge.providerSummary();
    } catch (e) {
      DebugEventLog.add('ATTENDANCE_RULE_LOAD', 'provider summary failed: $e');
      _providerSummary = _defaultProviderSummary;
    }
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _save() async {
    final restMinutes = _restEnabled
        ? _restEnd.hour * 60 +
            _restEnd.minute -
            (_restStart.hour * 60 + _restStart.minute)
        : 0;
    if (_restEnabled && restMinutes <= 0) {
      setState(() => _restTimeError = '午休结束时间须晚于开始时间');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('午休结束时间须晚于开始时间')),
      );
      return;
    }
    setState(() => _restTimeError = null);
    await _dao.saveRule(
      AttendanceRulesCompanion(
        workStartTime: Value(_formatRestTime(_workStart)),
        workEndTime: Value(_formatRestTime(_workEnd)),
        hourlyWage: Value(double.tryParse(_wageController.text.trim()) ?? 0),
        restMinutes: Value(restMinutes),
        restStartTime: Value(_formatRestTime(_restStart)),
        officeLat: Value(double.tryParse(_latController.text.trim())),
        officeLng: Value(double.tryParse(_lngController.text.trim())),
        officeRadiusMeters: const Value(_defaultOfficeRadiusMeters),
        geofenceEnabled: Value(_geofenceEnabled),
        checkinReminderEnabled: const Value(true),
        checkoutReminderEnabled: Value(_checkoutReminderEnabled),
        autoCheckinPopupText:
            Value(_normalizedPopupText(_autoCheckinPopupTextController.text)),
      ),
    );
    try {
      await AttendanceGeofenceBridge.syncGeofence(
        enabled: _geofenceEnabled,
        lat: double.tryParse(_latController.text.trim()),
        lng: double.tryParse(_lngController.text.trim()),
        radius: _defaultOfficeRadiusMeters,
      );
    } catch (_) {
      // Keep rule saving resilient when geofence registration fails on device.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('规则已保存')),
    );
  }

  Future<void> _saveGeofenceOnly({bool silent = true}) async {
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());

    DebugEventLog.add(
      'GEOFENCE_SAVE',
      'start enabled=$_geofenceEnabled lat=$lat lng=$lng radius=$_defaultOfficeRadiusMeters',
    );
    await _dao.saveRule(
      AttendanceRulesCompanion(
        officeLat: Value(lat),
        officeLng: Value(lng),
        officeRadiusMeters: const Value(_defaultOfficeRadiusMeters),
        geofenceEnabled: Value(_geofenceEnabled),
        checkinReminderEnabled: const Value(true),
        autoCheckinPopupText:
            Value(_normalizedPopupText(_autoCheckinPopupTextController.text)),
      ),
    );

    try {
      await AttendanceGeofenceBridge.syncGeofence(
        enabled: _geofenceEnabled,
        lat: lat,
        lng: lng,
        radius: _defaultOfficeRadiusMeters,
      );
      DebugEventLog.add('GEOFENCE_SAVE', 'syncGeofence success');
    } catch (e) {
      DebugEventLog.add('GEOFENCE_SAVE', 'syncGeofence failed: $e');
    }

    if (!mounted || silent) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('围栏设置已保存')),
    );
  }

  String? _normalizedPopupText(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _useCurrentLocation() async {
    if (isWindowsDesktop) return;
    final messenger = ScaffoldMessenger.of(context);
    DebugEventLog.add('GEOFENCE_LOCATE', 'tap 获取当前位置');
    final state =
        await AttendanceGeofenceReminderService.ensureSystemPermissions(
      requestIfNeeded: true,
    );
    DebugEventLog.add(
      'GEOFENCE_LOCATE',
      'permission service=${state.locationServiceEnabled} location=${state.locationPermission.name} notification=${state.notificationGranted}',
    );
    if (!state.locationServiceEnabled ||
        state.locationPermission == LocationPermission.denied ||
        state.locationPermission == LocationPermission.deniedForever) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('定位不可用，请先开启定位服务与定位权限')),
      );
      return;
    }

    try {
      DebugEventLog.add('GEOFENCE_LOCATE', 'begin resolve fence location');
      final resolved = await _resolveFenceLocation();
      if (resolved == null) {
        DebugEventLog.add('GEOFENCE_LOCATE', 'resolved location is null');
        if (!mounted) return;
        messenger.showSnackBar(
          const SnackBar(content: Text('高德定位失败：请检查网络/GPS后重试')),
        );
        return;
      }
      DebugEventLog.add(
        'GEOFENCE_LOCATE',
        'position provider=${resolved.provider} lat=${resolved.lat} lng=${resolved.lng} accuracy=${resolved.accuracy}',
      );
      if (!mounted) return;
      setState(() {
        _latController.text = resolved.lat.toStringAsFixed(6);
        _lngController.text = resolved.lng.toStringAsFixed(6);
      });
      await _saveGeofenceOnly(silent: true);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已使用${resolved.provider}定位更新公司范围',
          ),
        ),
      );
    } catch (e) {
      DebugEventLog.add('GEOFENCE_LOCATE', 'get location failed: $e');
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('获取当前位置失败：$e')),
      );
    }
  }

  Future<void> _exportAttendanceBackup() async {
    final file = await _dao.createAttendanceBackup();
    _backups = await _dao.listAttendanceBackups();
    if (!mounted) return;
    setState(() {});
    await exportAppFile(file.filePath, text: '考勤备份');
  }

  Future<void> _deleteBackup(AttendanceBackupSnapshot row) async {
    await _dao.deleteAttendanceBackup(row.filePath);
    _backups = await _dao.listAttendanceBackups();
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _shareBackup(AttendanceBackupSnapshot row) async {
    await exportAppFile(row.filePath, text: '考勤备份');
  }

  Future<void> _uploadAttendanceToCloud() async {
    await _runCloudAttendanceAction(() async {
      final session = await _cloudBackupService.loadSavedSession();
      if (session == null) {
        throw const _AttendanceCloudLoginRequiredException();
      }
      final jsonText = await _dao.exportAttendanceJson();
      await _cloudBackupService.uploadAttendanceBackup(
        session: session,
        accountKey: widget.accountKey,
        jsonText: jsonText,
      );
      if (_showCloudBackupRecords) {
        _cloudBackups = await _cloudBackupService.listAttendanceBackups(
          session: session,
          accountKey: widget.accountKey,
        );
        _cloudRecordsLoaded = true;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('签到数据已上传云端')),
      );
    });
  }

  Future<void> _downloadAttendanceFromCloud() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复云端打卡记录？'),
        content: const Text('将替换当前账号的本机打卡数据，建议先生成本地备份。其他账号和业务数据不受影响。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认恢复')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runCloudAttendanceAction(() async {
      final session = await _cloudBackupService.loadSavedSession();
      if (session == null) {
        throw const _AttendanceCloudLoginRequiredException();
      }
      final jsonText = await _cloudBackupService.downloadAttendanceBackup(
        session: session,
        accountKey: widget.accountKey,
      );
      final current = await _cloudBackupService.loadSavedSession();
      if (current?.email.trim().toLowerCase() !=
          session.email.trim().toLowerCase()) {
        throw const AttendanceBackupAccessException();
      }
      await _dao.importAttendanceJson(jsonText, overwrite: true);
      await _load();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('云端签到数据已恢复')),
      );
    });
  }

  Future<void> _loadCloudBackupRecords() async {
    setState(() {
      _cloudBackups = const [];
      _cloudRecordsLoaded = false;
    });
    await _runCloudAttendanceAction(() async {
      final session = await _cloudBackupService.loadSavedSession();
      if (session == null) throw const _AttendanceCloudLoginRequiredException();
      final rows = await _cloudBackupService.listAttendanceBackups(
          session: session, accountKey: widget.accountKey);
      final current = await _cloudBackupService.loadSavedSession();
      if (current?.email.trim().toLowerCase() !=
          session.email.trim().toLowerCase()) {
        throw const AttendanceBackupAccessException();
      }
      if (!mounted) return;
      setState(() {
        _cloudBackups = rows;
        _cloudRecordsLoaded = true;
      });
    });
  }

  Future<void> _toggleLocalBackupRecords() async {
    setState(() {
      _showLocalBackupRecords = !_showLocalBackupRecords;
      _showCloudBackupRecords = false;
    });
    if (!_showLocalBackupRecords) return;
    final rows = await _dao.listAttendanceBackups();
    if (mounted) setState(() => _backups = rows);
  }

  Future<void> _runCloudAttendanceAction(Future<void> Function() action) async {
    if (_cloudBusy) return;
    setState(() => _cloudBusy = true);
    try {
      await action();
    } on AttendanceBackupAccessException catch (e) {
      if (!mounted) return;
      setState(() {
        _cloudBackups = const [];
        _cloudRecordsLoaded = false;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    } on _AttendanceCloudLoginRequiredException {
      if (mounted) {
        setState(() {
          _cloudBackups = const [];
          _cloudRecordsLoaded = false;
        });
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在数据备份里登录云账号')),
      );
    } on CloudBackupRequestException catch (e) {
      if (!mounted) return;
      final notFound = e.statusCode == 404;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            notFound ? '云端还没有这个账号的签到备份' : '云同步失败：${e.debugMessage}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('云同步失败：$e')),
      );
    } finally {
      if (mounted) {
        setState(() => _cloudBusy = false);
      }
    }
  }

  Future<void> _clearAttendance() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空签到记录？'),
        content: const Text(
          '只删除当前账号的签到记录、补卡记录和围栏签到状态。\n\n'
          '不会删除其他业务数据、计薪规则，也不会影响其他账号。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _dao.clearCurrentAccountAttendance();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('当前账号签到记录已清空')),
    );
  }

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFFF5F7FB);
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: const Text('规则设置'),
        elevation: 0,
        backgroundColor: bg,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        children: [
          _workRuleCard(),
          const SizedBox(height: 12),
          _autoCheckInCard(),
          const SizedBox(height: 12),
          _dataBackupCard(),
          const SizedBox(height: 18),
          FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: _save,
            child: const Text('保存设置'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('clearAttendanceButton'),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFB91C1C),
              side: const BorderSide(color: Color(0xFFFCA5A5)),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: _clearAttendance,
            icon: const Icon(Icons.delete_sweep_outlined),
            label: const Text('清空当前账号签到记录'),
          ),
        ],
      ),
    );
  }

  Widget _workRuleCard() {
    return _settingsCard(
      title: '计薪规则',
      icon: Icons.payments_outlined,
      trailing: const Text(
        '按实际工时计薪',
        style: TextStyle(
          color: Color(0xFF475569),
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      ),
      child: Column(
        children: [
          _timeButton('上班时间', _workStart,
              key: const Key('workStartTimeButton'),
              onChanged: (value) => _workStart = value),
          const SizedBox(height: 8),
          _timeButton('下班时间', _workEnd,
              key: const Key('workEndTimeButton'),
              onChanged: (value) => _workEnd = value),
          SwitchListTile.adaptive(
            key: const Key('checkoutReminderSwitch'),
            contentPadding: EdgeInsets.zero,
            title: const Text('下班签到提醒'),
            subtitle: Text(isWindowsDesktop
                ? 'Windows 暂不支持系统通知提醒，签到记录和计薪规则仍可使用。'
                : '到下班时间系统通知提醒，可在通知栏直接下班签到。需允许通知和横幅，省电模式可能延迟。'),
            value: !isWindowsDesktop && _checkoutReminderEnabled,
            onChanged: isWindowsDesktop
                ? null
                : (value) async {
                    if (value) {
                      try {
                        final granted = await AttendanceCheckoutReminderService
                            .requestNotificationPermission();
                        if (!mounted) return;
                        if (!granted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('请先在系统设置中允许通知')));
                          return;
                        }
                      } catch (_) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('通知权限检查失败，请检查系统设置')));
                        return;
                      }
                    }
                    if (mounted) {
                      setState(() => _checkoutReminderEnabled = value);
                    }
                  },
          ),
          if (!isWindowsDesktop)
            const Text('目标按整分00秒安排；系统可能延迟。日志在首页日志面板抓取。',
                style: TextStyle(fontSize: 12)),
          const SizedBox(height: 12),
          _rowField(
            '时薪（元/小时）',
            _wageController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
          SwitchListTile.adaptive(
            key: const Key('restEnabledSwitch'),
            contentPadding: EdgeInsets.zero,
            title: const Text('扣除午休'),
            activeThumbColor: const Color(0xFF1D4ED8),
            value: _restEnabled,
            onChanged: (value) => setState(() {
              _restEnabled = value;
              _restTimeError = null;
            }),
          ),
          if (_restEnabled) ...[
            _timeButton('午休开始', _restStart,
                key: const Key('restStartTimeButton'),
                onChanged: (value) => _restStart = value),
            const SizedBox(height: 8),
            _timeButton('午休结束', _restEnd,
                key: const Key('restEndTimeButton'),
                onChanged: (value) => _restEnd = value),
          ],
          if (_restTimeError != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(_restTimeError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 6),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '早于上班时间不计时，下班后仍按实际签退计时。只扣计时时段内重叠的午休，假期不扣。每满30分钟计薪。保存后已有记录按新规则重算。',
              style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  String _formatRestTime(TimeOfDay value) =>
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

  Widget _timeButton(String label, TimeOfDay value,
      {required Key key, required ValueChanged<TimeOfDay> onChanged}) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        key: key,
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF2563EB),
          side: const BorderSide(color: Color(0xFFD5DEFF)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: () async {
          final selected = await showTimePicker(
            context: context,
            initialTime: value,
            helpText: label,
            builder: (context, child) => MediaQuery(
              data:
                  MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
              child: child!,
            ),
          );
          if (selected == null || !mounted) return;
          setState(() {
            onChanged(selected);
            _restTimeError = null;
          });
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Text(label),
              const Spacer(),
              Text(_formatRestTime(value)),
              const SizedBox(width: 8),
              const Icon(Icons.schedule, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Widget _autoCheckInCard() {
    return _settingsCard(
      title: '签到',
      icon: Icons.location_on_rounded,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            '自动签到',
            style: TextStyle(
              color: Color(0xFF0F172A),
              fontWeight: FontWeight.w900,
            ),
          ),
          Switch(
            value: !isWindowsDesktop && _geofenceEnabled,
            activeThumbColor: const Color(0xFF1D4ED8),
            onChanged: isWindowsDesktop
                ? null
                : (v) async {
                    setState(() => _geofenceEnabled = v);
                    await _saveGeofenceOnly();
                  },
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _statusStrip(
            icon: Icons.radar_rounded,
            text: isWindowsDesktop
                ? 'Windows 暂不支持定位自动签到及系统通知；可手动签到、查看记录和设置计薪规则。'
                : _todayGeofenceState == null
                    ? '打开APP定位到公司范围后自动记录上班，并系统通知反馈'
                    : '今日：${_todayGeofenceState!.wasInside ? '范围内' : '范围外'} · 已触发${_todayGeofenceState!.triggeredCount}次 · 打开APP后系统通知反馈',
          ),
          const SizedBox(height: 10),
          _rowField(
            '自动签到通知内容',
            _autoCheckinPopupTextController,
            key: const Key('autoCheckinPopupTextField'),
            enabled: !isWindowsDesktop,
          ),
          Row(
            children: [
              Expanded(
                child: _compactOutlineButton(
                  icon: Icons.my_location_rounded,
                  label: '当前位置',
                  onPressed: isWindowsDesktop ? null : _useCurrentLocation,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _compactOutlineButton(
                  icon: Icons.verified_user_outlined,
                  label: '系统权限',
                  onPressed: isWindowsDesktop ? null : _checkSystemPermissions,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _statusStrip(
            icon: Icons.sensors_rounded,
            text: _providerSummary,
            muted: true,
          ),
        ],
      ),
    );
  }

  Widget _dataBackupCard() {
    final latestBackup = _backups.isEmpty ? null : _backups.first;
    return _settingsCard(
      title: '数据备份',
      icon: Icons.inventory_2_rounded,
      trailing: Flexible(
          child: Text(
        widget.accountKey,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Color(0xFF64748B),
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _statusStrip(
            icon: Icons.folder_copy_rounded,
            text: latestBackup == null
                ? '最近暂无本地备份'
                : '最近备份：${latestBackup.displayName}',
            muted: true,
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF1F63F2),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                elevation: 0,
              ),
              onPressed: _exportAttendanceBackup,
              icon: const Icon(Icons.ios_share_rounded, size: 18),
              label: const Text(
                '生成并分享备份',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _compactOutlineButton(
                  icon: Icons.cloud_upload_outlined,
                  label: '上传云端',
                  onPressed: _cloudBusy ? null : _uploadAttendanceToCloud,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _compactOutlineButton(
                  icon: Icons.cloud_download_outlined,
                  label: '云端恢复',
                  onPressed: _cloudBusy ? null : _downloadAttendanceFromCloud,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            '自动云备份：登录后，应用运行或回到前台时检查；打卡数据变化时上传，无变化每24小时备份。',
            style: TextStyle(fontSize: 12, color: Color(0xFF74819E)),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: _toggleLocalBackupRecords,
                icon: Icon(_showLocalBackupRecords
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded),
                label: const Text('本地备份记录'),
              ),
              TextButton.icon(
                onPressed: _cloudBusy
                    ? null
                    : () {
                        setState(() {
                          _showCloudBackupRecords = !_showCloudBackupRecords;
                          _showLocalBackupRecords = false;
                        });
                        if (_showCloudBackupRecords) _loadCloudBackupRecords();
                      },
                icon: Icon(_showCloudBackupRecords
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded),
                label: const Text('云端备份记录'),
              ),
            ],
          ),
          if (_cloudBusy) ...[
            const SizedBox(height: 4),
            const LinearProgressIndicator(minHeight: 3),
          ],
          if (_showLocalBackupRecords) ...[
            const SizedBox(height: 4),
            if (_backups.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 4),
                child: Text(
                  '暂无本地备份记录',
                  style: TextStyle(color: Color(0xFF74819E)),
                ),
              )
            else
              ..._backups.map(_backupTile),
          ],
          if (_showCloudBackupRecords) ...[
            const Text('云端按当前账号保留最新一份打卡备份。',
                style: TextStyle(fontSize: 12, color: Color(0xFF74819E))),
            if (_cloudRecordsLoaded && _cloudBackups.isEmpty)
              const Text('暂无云端备份记录'),
            ..._cloudBackups.map((row) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(row.fileName),
                  subtitle: Text(
                      '${row.createdAt.toLocal()}${row.sizeBytes == null ? '' : ' · ${row.sizeBytes}B'}'),
                  trailing: IconButton(
                    tooltip: '恢复',
                    onPressed: _cloudBusy ? null : _downloadAttendanceFromCloud,
                    icon: const Icon(Icons.restore_rounded),
                  ),
                )),
            TextButton.icon(
              onPressed: _cloudBusy ? null : _loadCloudBackupRecords,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('获取云端记录'),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _checkSystemPermissions() async {
    if (isWindowsDesktop) return;
    final messenger = ScaffoldMessenger.of(context);
    final state =
        await AttendanceGeofenceReminderService.ensureSystemPermissions(
      requestIfNeeded: true,
    );
    if (!mounted) return;
    final msg = state.ready ? '权限已就绪（定位/通知）' : '权限未完全开启：请检查定位服务、定位权限、通知权限';
    messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _settingsCard({
    required String title,
    required IconData icon,
    required Widget child,
    Widget? trailing,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE5EAF3)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F0C235A),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF1FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: const Color(0xFF1F63F2), size: 17),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    color: Color(0xFF0F172A),
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _statusStrip({
    required IconData icon,
    required String text,
    bool muted = false,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: muted ? const Color(0xFFF8FAFC) : const Color(0xFFF1F6FF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: muted ? const Color(0xFFE8EDF5) : const Color(0xFFDCE8FF),
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 17,
            color: muted ? const Color(0xFF64748B) : const Color(0xFF1F63F2),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color:
                    muted ? const Color(0xFF64748B) : const Color(0xFF334155),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _compactOutlineButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFF1F63F2),
        side: const BorderSide(color: Color(0xFFC7D8FF)),
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _backupTile(AttendanceBackupSnapshot b) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FE),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  b.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF0F172A),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${b.createdAt.toLocal()} · ${b.sizeBytes}B',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF74819E),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => _shareBackup(b),
            icon: const Icon(Icons.share_rounded),
            tooltip: '分享',
          ),
          IconButton(
            onPressed: () => _deleteBackup(b),
            icon: const Icon(Icons.delete_outline_rounded),
            tooltip: '删除',
          ),
        ],
      ),
    );
  }

  Widget _rowField(
    String label,
    TextEditingController controller, {
    Key? key,
    TextInputType? keyboardType,
    String? errorText,
    bool enabled = true,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        key: key,
        enabled: enabled,
        controller: controller,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          labelText: label,
          errorText: errorText,
          isDense: true,
          filled: true,
          fillColor: const Color(0xFFF7F9FE),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFD8E1F3)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFD8E1F3)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF2A59E8), width: 1.5),
          ),
        ),
      ),
    );
  }
}

class _AttendanceCloudLoginRequiredException implements Exception {
  const _AttendanceCloudLoginRequiredException();
}
