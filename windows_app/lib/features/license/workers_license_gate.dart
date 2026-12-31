import 'dart:async';

import 'package:flutter/material.dart';

import 'workers_license_client.dart';

class DesktopLicenseAccess extends InheritedWidget {
  const DesktopLicenseAccess(
      {required this.active, required super.child, super.key});
  final bool active;
  @override
  bool updateShouldNotify(DesktopLicenseAccess oldWidget) =>
      active != oldWidget.active;
}

/// Keeps the existing warehouse screens behind the Workers activation gate.
class WorkersLicenseGate extends StatefulWidget {
  const WorkersLicenseGate({
    required this.client,
    required this.child,
    super.key,
  });

  final WorkersLicenseClient client;
  final Widget child;

  @override
  State<WorkersLicenseGate> createState() => _WorkersLicenseGateState();
}

class _WorkersLicenseGateState extends State<WorkersLicenseGate>
    with WidgetsBindingObserver {
  final _key = TextEditingController();
  WorkersLicenseState? _license;
  String? _message;
  bool _busy = true;
  bool _checking = false;
  bool _hasGrantedAccess = false;
  Timer? _checkTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restore();
  }

  @override
  void dispose() {
    _checkTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _key.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _hasGrantedAccess && !_busy) {
      _restore();
    }
  }

  void _scheduleCheck() {
    _checkTimer?.cancel();
    if (!mounted || !_hasGrantedAccess) return;
    var delay = const Duration(minutes: 1);
    final license = _license;
    if (license != null) {
      final current = DateTime.now().toUtc();
      final deadlines = [
        DateTime.parse(license.offlineValidUntil),
        if (license.expiresAt != null) DateTime.parse(license.expiresAt!)
      ];
      for (final deadline in deadlines) {
        final remaining = deadline.difference(current);
        if (remaining < delay) delay = remaining;
      }
      if (delay <= Duration.zero) delay = const Duration(milliseconds: 1);
    }
    _checkTimer = Timer(delay, () {
      // A pending online request must not postpone the local access deadline.
      if (_license != null) {
        try {
          widget.client.checkCached();
        } on Object {
          if (mounted) setState(() => _license = null);
        }
      }
      _scheduleCheck();
      if (!_busy) _restore();
    });
  }

  Future<void> _restore() async {
    if (_license != null) {
      try {
        widget.client.checkCached();
      } on Object {
        // Keep drafts mounted but stop interaction before an online retry.
        if (mounted) setState(() => _license = null);
      }
    }
    if (_checking || (_busy && _hasGrantedAccess)) return;
    _checking = true;
    _scheduleCheck();
    if (_license == null && mounted) setState(() => _busy = true);
    try {
      final license = await widget.client.loadAndRefresh();
      if (mounted) {
        setState(() {
          _license = license;
          _hasGrantedAccess = true;
          _message = null;
        });
      }
    } on WorkersLicenseException catch (error) {
      if (mounted) {
        setState(() {
          _license = null;
          _message = _localized(error.code);
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _license = null;
          _message = '授权失效，请联系微信';
        });
      }
    } finally {
      _checking = false;
      if (mounted) {
        setState(() => _busy = false);
        _scheduleCheck();
      }
    }
  }

  Future<void> _activate() async {
    final key = _key.text.trim();
    if (key.isEmpty || _busy || _checking) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final license = await widget.client.activate(key);
      if (!mounted) return;
      _key.clear();
      setState(() {
        _license = license;
        _hasGrantedAccess = true;
      });
    } on WorkersLicenseException catch (error) {
      if (mounted) setState(() => _message = _localized(error.code));
    } on Object {
      if (mounted) setState(() => _message = '未能激活，请联系微信');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scheduleCheck();
      }
    }
  }

  Future<void> _showContact() => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('联系微信'),
          scrollable: true,
          content: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Image.asset(
              'WECHAT.png',
              width: 220,
              height: 220,
              fit: BoxFit.contain,
              semanticLabel: '微信联系二维码',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final license = _license;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final activation = Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colors.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '洁美管家',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _key,
                      autofocus: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: '授权码',
                        hintText: '请输入授权码',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _activate(),
                    ),
                    if (_message != null) ...[
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _message!,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: colors.error),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _busy ? null : _activate,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      child: Text(_busy ? '正在验证…' : '激活并继续'),
                    ),
                    const SizedBox(height: 4),
                    Center(
                      child: TextButton(
                        onPressed: _showContact,
                        child: const Text('联系微信'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Stack(children: [
      if (_hasGrantedAccess)
        Offstage(
          offstage: license == null,
          child: ExcludeFocus(
            excluding: license == null,
            child: DesktopLicenseAccess(
              active: license != null,
              child: TickerMode(enabled: license != null, child: widget.child),
            ),
          ),
        ),
      if (license == null) activation,
    ]);
  }

  static String? _localized(String code) => switch (code) {
        'activation_required' => null,
        'clock_rollback' => '电脑时间异常，请校准时间后重试',
        'offline_expired' => '离线授权已到期，请联网后重试',
        'license_not_found' || 'product_mismatch' => '请检查授权码后重试',
        'activation_limit_reached' => '设备数量已达上限，请联系微信',
        'network' || 'server_error' || 'rate_limited' => '暂时无法验证，请稍后重试',
        _ => '授权失效，请联系微信',
      };
}
