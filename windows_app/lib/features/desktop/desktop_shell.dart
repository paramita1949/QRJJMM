import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../license/windows_credentials.dart';
import '../license/workers_license_gate.dart';
import '../mcp/jiemei_controller.dart';
import '../mcp/jiemei_settings.dart';
import '../mcp/jiemei_skills.dart';
import '../mcp/jiemei_tools.dart';

import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_base.dart';
import 'desktop_calendar.dart';
import 'desktop_delivery.dart';
import 'desktop_inventory.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_screen.dart';
import 'desktop_qr.dart';
import 'desktop_new_order.dart';
import 'desktop_search.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/features/transfer/lan_transfer_screen.dart';
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';
import 'desktop_preferences.dart';
import 'desktop_workspaces.dart';
import 'desktop_widgets.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';

export 'desktop_preferences.dart';
export 'desktop_workspaces.dart';

/// Parent owns database replacement and the MaterialApp theme notifier.
/// No Platform check here: the supplied database makes this widget testable.
class DesktopShell extends StatefulWidget {
  const DesktopShell(
      {super.key,
      required this.database,
      required this.onPrepareImport,
      required this.onImportCompleted,
      this.preferences,
      this.workspace,
      this.workspaces,
      this.refreshToken = 0,
      this.databasePath,
      this.updateController,
      this.moduleBuilders = const {}});

  final AppDatabase database;
  final Future<void> Function() onPrepareImport;
  final Future<void> Function({bool seedIfEmpty}) onImportCompleted;
  final DesktopPreferences? preferences;
  final DesktopWorkspace? workspace;
  final DesktopWorkspaceCollection? workspaces;
  final int refreshToken;

  /// Optional absolute SQLite path; defaults to appDocumentsDirectory().
  final String? databasePath;
  final WindowsUpdateController? updateController;

  /// Optional lightweight module overrides for embedding/testing.
  final Map<String, WidgetBuilder> moduleBuilders;
  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

const _modules = <String, (String, IconData)>{
  'home': ('概览', Icons.dashboard_customize_outlined),
  'orders': ('订单信息', Icons.receipt_long_outlined),
  'order-list': ('订单信息', Icons.list_alt_outlined),
  'calendar': ('出库日历', Icons.calendar_month_outlined),
  'inventory': ('库存明细', Icons.inventory_2_outlined),
  'base': ('入库详情', Icons.edit_note_outlined),
  'delivery': ('交货计划', Icons.event_note_outlined),
  'qr': ('QR 箱码', Icons.qr_code_outlined),
  'transfer': ('备份传输', Icons.sync_outlined),
  'ai': ('AI 设置', Icons.settings_outlined),
};

class _DesktopShellState extends State<DesktopShell> {
  JiemeiController? _mcp;
  bool _licensed = false;
  final _cancelReview = ValueNotifier<int>(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final access =
        context.dependOnInheritedWidgetOfExactType<DesktopLicenseAccess>();
    if (access == null || _licensed == access.active) return;
    _licensed = access.active;
    unawaited(_syncMcp());
  }

  Future<void> _syncMcp() {
    if (!_licensed || _importing) _cancelReview.value++;
    return _mcp?.suspend(!_licensed || _importing) ?? Future.value();
  }

  Json _mcpWorkspace() {
    final entry = _workspaces!.active;
    final t = entry.task;
    Json? dates(DateTimeRange? r) =>
        r == null ? null : {'start': dayText(r.start), 'end': dayText(r.end)};
    return {
      'id': entry.id,
      'title': entry.title,
      'module': t.module,
      'selectedOrderId': t.selectedOrderId,
      'orderQuery': t.orderQuery,
      'orderStatus': t.orderStatus,
      'orderDateBasis': t.orderCreatedDate ? 'createdAt' : 'orderDate',
      'orderDates': dates(t.dateRange),
      'inventoryQuery': t.inventoryQuery,
      'inventoryDates': dates(t.inventoryRange),
      'calendarDates': dates(t.calendarDateRange),
      'overviewRange': t.overviewDateRange,
      'widgets': [
        for (final w in entry.layout.widgets)
          {'id': w.id, 'type': w.type, 'title': w.title, 'period': w.period}
      ]
    };
  }

  Future<void> _initMcp() async {
    final path = await _resolvePath();
    if (!mounted) return;
    final key = sha256.convert(utf8.encode(path.toLowerCase()));
    final controller = JiemeiController(
      WindowsCredentials(target: 'JiemeiQR/MCP/$key'),
      (create, skills, database) => JiemeiTools(widget.database,
          canReadDatabase: database,
          skills: skills,
          workspace: _mcpWorkspace,
          canCreate: create, confirm: (draft) async {
        if (!mounted || !_licensed || _importing || _workspaces!.saving) {
          return false;
        }
        return confirmJiemeiOrder(context, draft, cancel: _cancelReview);
      }),
      skills: JiemeiSkills(_preferences!.store),
    );
    setState(() => _mcp = controller);
    if (!_licensed || _importing) await _syncMcp();
    if (mounted) await controller.load();
  }

  DesktopPreferences? _preferences;
  DesktopWorkspaceCollection? _workspaces;
  DesktopWorkspace? get _workspace => _workspaces?.active.layout;
  bool _ownPreferences = false, _ownWorkspaces = false;
  bool _importing = false;
  String? _loadError;
  String get _module => _workspaces?.active.task.module ?? 'home';
  set _module(String value) => _workspaces!.active.task.open(value);
  int _revision = 0;
  int? get _newOrderId => _workspaces?.active.task.selectedOrderId;
  set _newOrderId(int? value) =>
      _workspaces!.active.task.selectedOrderId = value;
  Future<String>? _databasePath;
  String? _remindedVersion;

  @override
  void initState() {
    super.initState();
    _path();
    unawaited(_load());
    widget.updateController?.addListener(_updateChanged);
  }

  void _path() => _databasePath = null;
  void _updateChanged() {
    if (!mounted) return;
    setState(() {});
    final c = widget.updateController;
    if (c != null && c.hasUpdate && _remindedVersion != c.release!.version) {
      _remindedVersion = c.release!.version;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          DesktopNotice.of(context).showSnackBar(SnackBar(
              content: Text('电脑版有新版本 ${c.release!.version}'),
              action: SnackBarAction(label: '查看更新', onPressed: _updates)));
        }
      });
    }
  }

  void _updates() {
    final c = widget.updateController;
    if (c == null) return;
    unawaited(c.check());
    showDialog<void>(
        context: context, builder: (_) => WindowsUpdateDialog(controller: c));
  }

  Future<void> _updateLines() async {
    final service = widget.updateController?.service;
    if (service == null) return;
    await service.loadLines();
    if (!mounted) return;
    final saved = await showDialog<bool>(
        context: context,
        builder: (_) => WindowsUpdateLinesDialog(service: service));
    if (mounted && saved == true) _snack('更新线路已保存');
  }

  Future<String> _resolvePath() => _databasePath ??= widget.databasePath != null
      ? Future.value(widget.databasePath!)
      : appDocumentsDirectory()
          .then((directory) => '${directory.path}/jiemei.sqlite');
  Future<void> _load() async {
    try {
      final preferences = widget.preferences ?? await DesktopPreferences.load();
      final workspaces = widget.workspaces ??
          await DesktopWorkspaceCollection.load(
              store: preferences.store, initialC: widget.workspace);
      workspaces.retainHostLayout(widget.workspace);
      if (!mounted) {
        if (widget.preferences == null) preferences.dispose();
        if (widget.workspaces == null) workspaces.dispose();
        return;
      }
      setState(() {
        _preferences = preferences;
        _workspaces = workspaces;
        _ownPreferences = widget.preferences == null;
        _ownWorkspaces = widget.workspaces == null;
        _loadError = null;
      });
      if (mounted &&
          context.getInheritedWidgetOfExactType<DesktopLicenseAccess>() !=
              null) {
        await _initMcp();
      }
    } catch (_) {
      if (mounted) setState(() => _loadError = '工作台设置无法加载，请重试。');
    }
  }

  @override
  void didUpdateWidget(DesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.databasePath != widget.databasePath) _path();
    if (oldWidget.preferences != widget.preferences &&
        widget.preferences != null) {
      if (_ownPreferences) _preferences?.dispose();
      _preferences = widget.preferences;
      _ownPreferences = false;
    }
    if (oldWidget.database != widget.database ||
        oldWidget.refreshToken != widget.refreshToken) {
      _workspaces?.invalidateDatabase();
      unawaited(_syncMcp());
    }
  }

  @override
  void dispose() {
    _mcp?.dispose();
    _cancelReview.dispose();
    _settingsFocus.dispose();
    _settingsFirstFocus.dispose();
    widget.updateController?.removeListener(_updateChanged);
    if (_ownPreferences) _preferences?.dispose();
    if (_ownWorkspaces) _workspaces?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _search
      }, child: _build(context));
  Widget _build(BuildContext context) {
    if (_preferences == null || _workspace == null) {
      return Scaffold(
          body: Center(
              child: _loadError == null
                  ? const CircularProgressIndicator()
                  : TextButton(onPressed: _load, child: Text(_loadError!))));
    }
    final preferences = _preferences!;
    return ListenableBuilder(
        listenable: Listenable.merge([preferences, _workspaces!]),
        builder: (context, _) {
          final dark = preferences.themeMode == ThemeMode.dark ||
              preferences.themeMode == ThemeMode.system &&
                  MediaQuery.platformBrightnessOf(context) == Brightness.dark;
          return Theme(
              data: dark ? preferences.darkTheme : preferences.theme,
              child: Builder(
                builder: (context) => PopScope(
                  canPop: !_workspaces!.dirty && !_importing,
                  onPopInvokedWithResult: (didPop, result) {
                    if (!didPop && !_importing) unawaited(_leave());
                  },
                  child: Scaffold(
                      body: SafeArea(
                          child: Column(children: [
                    Expanded(
                        child: LayoutBuilder(builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 1100;
                      return Row(children: [
                        SizedBox(
                            width: wide ? 186 : 76,
                            child: _navigation(context, wide)),
                        const VerticalDivider(width: 1),
                        Expanded(
                            child: Column(children: [
                          if (_module == 'home')
                            _workspaceStrip(context)
                          else
                            Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                    key:
                                        const ValueKey('desktop-return-canvas'),
                                    onPressed: _importing
                                        ? null
                                        : () => setState(() {
                                              _workspaces!.active.task.goBack();
                                              _revision++;
                                            }),
                                    icon:
                                        const Icon(Icons.arrow_back, size: 18),
                                    label: Text(
                                        _workspaces!.active.task.returnModule ==
                                                null
                                            ? '返回概览'
                                            : '返回来源'))),
                          Expanded(
                              child: _importing && _module != 'transfer'
                                  ? const Center(child: Text('正在导入…'))
                                  : KeyedSubtree(
                                      key: _module == 'transfer'
                                          ? const ValueKey('desktop-transfer')
                                          : ValueKey(
                                              '$_module-${_workspaces!.activeId}-${identityHashCode(widget.database)}-${widget.refreshToken}-$_revision'),
                                      child: _module == 'transfer'
                                          ? KeyedSubtree(
                                              key: ValueKey(
                                                  _workspaces!.activeId),
                                              child: _body(context))
                                          : _body(context))),
                        ])),
                      ]);
                    })),
                  ]))),
                ),
              ));
        });
  }

  Widget _navigation(BuildContext context, bool wide) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
        container: true,
        label: '功能模块导航',
        child: ColoredBox(
            key: const ValueKey('desktop-module-navigation'),
            color: colors.surface,
            child: Column(children: [
              SizedBox(
                  height: 64,
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                          mainAxisAlignment: wide
                              ? MainAxisAlignment.start
                              : MainAxisAlignment.center,
                          children: [
                            Icon(Icons.inventory_2_outlined,
                                size: 22, color: colors.primary),
                            if (wide) ...[
                              const SizedBox(width: 10),
                              const Text('洁美管家',
                                  style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w600))
                            ],
                          ]))),
              Expanded(
                  child: ListView(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      children: [
                    for (final entry
                        in _modules.entries.where((e) => e.key != 'order-list'))
                      Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          child: TextButton(
                              key: ValueKey('desktop-nav-${entry.key}'),
                              style: TextButton.styleFrom(
                                  minimumSize: Size(0, wide ? 44 : 52),
                                  padding: EdgeInsets.symmetric(
                                      horizontal: wide ? 12 : 4, vertical: 10),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8)),
                                  backgroundColor: _module == entry.key
                                      ? colors.primaryContainer
                                      : null,
                                  foregroundColor: _module == entry.key
                                      ? colors.onPrimaryContainer
                                      : colors.onSurfaceVariant),
                              onPressed: _importing || _workspaces!.saving
                                  ? null
                                  : () => _navigate(entry.key),
                              child: wide
                                  ? Row(children: [
                                      Icon(entry.value.$2, size: 20),
                                      const SizedBox(width: 12),
                                      Expanded(child: Text(entry.value.$1))
                                    ])
                                  : Column(children: [
                                      Icon(entry.value.$2, size: 20),
                                      const SizedBox(height: 4),
                                      Text(entry.value.$1,
                                          style: const TextStyle(fontSize: 10))
                                    ]))),
                  ])),
              const Divider(height: 1),
              Padding(
                  key: const ValueKey('desktop-sidebar-tools'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  child: Flex(
                      direction: wide ? Axis.horizontal : Axis.vertical,
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                            key: const ValueKey('desktop-global-search'),
                            tooltip: '全局搜索 · Ctrl+K',
                            style: _toolStyle(),
                            onPressed: _importing || _workspaces!.saving
                                ? null
                                : _search,
                            icon: const Icon(Icons.search, size: 20)),
                        IconButton(
                            key: const ValueKey('desktop-check-update'),
                            tooltip: widget.updateController?.hasUpdate == true
                                ? '发现新版本'
                                : '检查更新',
                            style: _toolStyle().merge(IconButton.styleFrom(
                                foregroundColor: colors.onSurfaceVariant)),
                            onPressed: _importing ||
                                    _workspaces!.saving ||
                                    widget.updateController == null
                                ? null
                                : _updates,
                            icon: Badge(
                                isLabelVisible:
                                    widget.updateController?.hasUpdate ?? false,
                                child: const Icon(Icons.autorenew_rounded,
                                    size: 20))),
                        _settingsMenu(context)
                      ])),
            ])));
  }

  final _settingsFocus = FocusNode(debugLabel: 'desktop-settings');
  final _settingsFirstFocus = FocusNode(debugLabel: 'desktop-settings-theme');

  ButtonStyle _toolStyle() => IconButton.styleFrom(
      minimumSize: const Size.square(44),
      maximumSize: const Size.square(44),
      padding: const EdgeInsets.all(12),
      visualDensity: VisualDensity.standard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)));

  Widget _settingsMenu(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = 200.0 + 48 * (scale.clamp(1.0, 2.0) - 1);
    final itemStyle = MenuItemButton.styleFrom(
        minimumSize: Size(width - 16, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)));
    return MenuAnchor(
        childFocusNode: _settingsFocus,
        onOpen: () => WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _settingsFirstFocus.requestFocus();
            }),
        consumeOutsideTap: true,
        alignmentOffset: const Offset(0, -8),
        style: MenuStyle(
            backgroundColor: WidgetStatePropertyAll(colors.surface),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            elevation: const WidgetStatePropertyAll(4),
            padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
            minimumSize: WidgetStatePropertyAll(Size(width, 0)),
            maximumSize: WidgetStatePropertyAll(Size(width, double.infinity)),
            side: WidgetStatePropertyAll(
                BorderSide(color: colors.outlineVariant)),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)))),
        menuChildren: [
          MenuItemButton(
              focusNode: _settingsFirstFocus,
              style: itemStyle,
              leadingIcon: const Icon(Icons.palette_outlined, size: 20),
              onPressed: _appearance,
              child: const Text('主题')),
          MenuItemButton(
              style: itemStyle,
              leadingIcon: const Icon(Icons.alt_route_outlined, size: 20),
              onPressed: widget.updateController == null ? null : _updateLines,
              child: const Text('线路管理')),
          MenuItemButton(
              style: itemStyle,
              leadingIcon: const Icon(Icons.person_outline_rounded, size: 20),
              onPressed: _aboutAuthor,
              child: const Text('关于作者')),
        ],
        builder: (context, controller, child) => IconButton(
            key: const ValueKey('desktop-settings'),
            tooltip: '设置',
            focusNode: _settingsFocus,
            isSelected: controller.isOpen,
            style: _toolStyle(),
            onPressed: _importing || _workspaces!.saving
                ? null
                : () {
                    controller.isOpen ? controller.close() : controller.open();
                  },
            icon: const Icon(Icons.settings_outlined, size: 20)));
  }

  void _aboutAuthor() {
    showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
                key: const ValueKey('desktop-about-author'),
                title: const Text('关于作者'),
                content: SizedBox(
                    width: 280,
                    child: SingleChildScrollView(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Image.asset('WECHAT.png',
                          width: 220,
                          height: 220,
                          fit: BoxFit.contain,
                          semanticLabel: '作者微信二维码'),
                      const SizedBox(height: 12),
                      const Text('微信扫码联系作者', textAlign: TextAlign.center),
                    ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('关闭'))
                ]));
  }

  Widget _workspaceStrip(BuildContext context) {
    final collection = _workspaces!, colors = Theme.of(context).colorScheme;
    return Column(
        key: const ValueKey('desktop-console-tabs'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
              color: colors.surfaceContainerLow,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(children: [
                Expanded(
                    child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          for (final entry in collection.entries)
                            Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Semantics(
                                          selected:
                                              collection.activeId == entry.id,
                                          button: true,
                                          label:
                                              '工作台 ${entry.title}${entry.dirty ? '，未保存' : ''}',
                                          child: TextButton.icon(
                                              key: ValueKey(
                                                  'desktop-workspace-${entry.id}'),
                                              style: TextButton.styleFrom(
                                                  backgroundColor: collection
                                                              .activeId ==
                                                          entry.id
                                                      ? colors.primaryContainer
                                                      : null,
                                                  foregroundColor:
                                                      collection.activeId ==
                                                              entry.id
                                                          ? colors
                                                              .onPrimaryContainer
                                                          : colors
                                                              .onSurfaceVariant),
                                              onPressed: _importing ||
                                                      collection.saving
                                                  ? null
                                                  : () =>
                                                      collection.select(entry.id),
                                              icon: Icon(entry.layout.editing ? Icons.edit_outlined : Icons.dashboard_outlined, size: 17),
                                              label: Text(entry.title + (entry.dirty ? ' ·' : '')))),
                                      PopupMenuButton<String>(
                                          tooltip: '工作台 ${entry.title} 操作',
                                          enabled: !_importing &&
                                              !collection.saving &&
                                              !collection.locked,
                                          iconSize: 16,
                                          onSelected: (value) {
                                            if (value == 'rename') {
                                              _renameWorkspace(entry);
                                            } else if (value == 'clone') {
                                              _action(() =>
                                                  collection.clone(entry.id));
                                            } else if (value == 'close') {
                                              _closeWorkspace(entry);
                                            } else {
                                              _action(() => collection.reorder(
                                                  entry.id,
                                                  value == 'left' ? -1 : 1));
                                            }
                                          },
                                          itemBuilder: (_) => [
                                                const PopupMenuItem(
                                                    value: 'rename',
                                                    child: Text('重命名')),
                                                const PopupMenuItem(
                                                    value: 'clone',
                                                    child: Text('复制布局到新工作台')),
                                                PopupMenuItem(
                                                    value: 'left',
                                                    enabled: collection
                                                            .entries.first.id !=
                                                        entry.id,
                                                    child: const Text('左移')),
                                                PopupMenuItem(
                                                    value: 'right',
                                                    enabled: collection
                                                            .entries.last.id !=
                                                        entry.id,
                                                    child: const Text('右移')),
                                                PopupMenuItem(
                                                    value: 'close',
                                                    enabled: collection
                                                            .entries.length >
                                                        1,
                                                    child: const Text('关闭工作台')),
                                              ]),
                                    ])),
                        ]))),
                if (_module == 'home') _toolbar(context, _workspace!),
                IconButton(
                    key: const ValueKey('desktop-add-workspace'),
                    tooltip: '新建工作台',
                    onPressed: _importing ||
                            collection.saving ||
                            collection.locked ||
                            collection.entries.length >= 12
                        ? null
                        : () => _createWorkspace(context),
                    icon: const Icon(Icons.add)),
              ])),
          if (collection.warning != null)
            Padding(
                padding: const EdgeInsets.all(8),
                child: Text(collection.warning!)),
        ]);
  }

  Future<void> _createWorkspace(BuildContext context) async {
    String name = '';
    bool saving = false;
    String? error;
    await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, update) => PopScope(
                canPop: !saving,
                child: AlertDialog(
                    title: const Text('新建工作台',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w600)),
                    content: SizedBox(
                        width: 320,
                        child: TextFormField(
                            key: const ValueKey('desktop-workspace-name'),
                            autofocus: true,
                            maxLength: 24,
                            enabled: !saving,
                            decoration: InputDecoration(
                                labelText: '名称',
                                counterText: '',
                                errorText: error),
                            onChanged: (value) {
                              name = value;
                              if (error != null) update(() => error = null);
                            })),
                    actions: [
                      TextButton(
                          onPressed: saving
                              ? null
                              : () => Navigator.pop(dialogContext),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: saving
                              ? null
                              : () async {
                                  if (name.trim().isEmpty) {
                                    update(() => error = '请填写名称');
                                    return;
                                  }
                                  update(() {
                                    saving = true;
                                    error = null;
                                  });
                                  try {
                                    await _workspaces!
                                        .create(name, empty: true);
                                    if (dialogContext.mounted) {
                                      Navigator.pop(dialogContext);
                                    }
                                  } catch (_) {
                                    if (dialogContext.mounted) {
                                      update(() {
                                        saving = false;
                                        error = '创建失败，名称仍保留，请检查数据目录后重试';
                                      });
                                    }
                                  }
                                },
                          child: Text(saving ? '创建中…' : '创建')),
                    ]))));
  }

  Future<void> _renameWorkspace(DesktopWorkspaceEntry entry) async {
    String value = entry.title;
    final result = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('重命名工作台'),
                content: TextFormField(
                    initialValue: entry.title,
                    autofocus: true,
                    maxLength: 24,
                    decoration: const InputDecoration(labelText: '名称'),
                    onChanged: (v) => value = v,
                    onFieldSubmitted: (v) => Navigator.pop(context, v)),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, value),
                      child: const Text('保存')),
                ]));
    if (result != null && mounted) {
      await _action(() => _workspaces!.rename(entry.id, result));
    }
  }

  Future<void> _closeWorkspace(DesktopWorkspaceEntry entry) async {
    var confirmed = false;
    if (entry.dirty) {
      confirmed = await _confirm(
          '关闭工作台 ${entry.title}？', '此标签有未保存内容。确认将放弃该标签草稿；其他工作台、已保存业务数据不变。');
      if (!confirmed || !mounted) return;
    }
    await _action(() async {
      await _workspaces!.close(entry.id, discardConfirmed: confirmed);
    });
  }

  Widget _toolbar(BuildContext context, DesktopWorkspace workspace) => Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            key: const ValueKey('desktop-edit-components'),
            tooltip: '编辑组件',
            onPressed: workspace.saving ||
                    workspace.locked ||
                    _workspaces!.locked ||
                    _importing
                ? null
                : workspace.beginEdit,
            icon: const Icon(Icons.edit_outlined, size: 20)),
        IconButton(
            key: const ValueKey('desktop-lock-layout'),
            tooltip: workspace.saving ? '保存中…' : '锁定布局',
            onPressed:
                !workspace.editing || workspace.saving || _workspaces!.locked
                    ? null
                    : () => _action(workspace.save),
            icon: const Icon(Icons.lock_outline, size: 20)),
        PopupMenuButton<String>(
            tooltip: '更多布局操作',
            onSelected: (v) {
              if (v == 'reset') {
                _reset();
              } else if (v == 'cancel') {
                _cancel();
              } else if (v == 'undo') {
                workspace.undo();
              } else if (v == 'redo') {
                workspace.redo();
              } else {
                _action(() => workspace.choosePreset(
                    v == 'a' ? DesktopPreset.a : DesktopPreset.c));
              }
            },
            itemBuilder: (_) => [
                  PopupMenuItem(
                      value: 'undo',
                      enabled: workspace.canUndo,
                      child: const Text('撤销')),
                  PopupMenuItem(
                      value: 'redo',
                      enabled: workspace.canRedo,
                      child: const Text('重做')),
                  PopupMenuItem(
                      value: 'cancel',
                      enabled: workspace.editing && !workspace.saving,
                      child: const Text('放弃未保存布局')),
                  PopupMenuItem(
                      value: 'reset',
                      enabled: !workspace.saving && !_workspaces!.locked,
                      child: const Text('恢复当前模板（需确认）'))
                ]),
      ]));

  Widget _body(BuildContext context) {
    final override = widget.moduleBuilders[_module];
    if (override != null) return override(context);
    switch (_module) {
      case 'home':
        return DesktopDashboard(
            database: widget.database,
            workspace: _workspace!,
            taskContext: _workspaces!.active.task,
            legacyTheme: Theme.of(context),
            refreshToken: _revision + widget.refreshToken,
            onOpenModule: _navigate,
            onExpandModule: (module, source) {
              _workspaces!.active.task.returnOrigin = source;
              _navigate(module);
            },
            onNewOrder: () => _newOrder(context));
      case 'base':
        return DesktopBaseWorkspace(
            database: widget.database,
            layoutStore: _preferences!.store,
            task: _workspaces!.active.task,
            onOpenInventory: (id) => _related('inventory', batchId: id),
            onOpenOrders: (id) => _related('orders', batchId: id));
      case 'new-order':
        return DesktopNewOrderWorkspace(
            database: widget.database,
            task: _workspaces!.active.task,
            onCreated: (id) {
              setState(() {
                _workspaces!.active.task.selectedOrderId = id;
                _workspaces!.active.task.linkedOrderId = id;
                _module = 'orders';
                _newOrderId = id;
                _revision++;
              });
            });
      case 'ai':
        return AiConfigScreen(desktop: true, mcp: _mcp);
      case 'qr':
        return DesktopQrWorkspace(
            database: widget.database,
            task: _workspaces!.active.task,
            onOpenBatch: (id) => _related('inventory', batchId: id));
      case 'delivery':
        return DesktopDeliveryWorkspace(
            database: widget.database,
            task: _workspaces!.active.task,
            onOpenSettings: () => _related('ai'));
      case 'inventory':
        return DesktopInventory(
            database: widget.database,
            task: _workspaces!.active.task,
            onOpenOrders: (id) => _related('orders', batchId: id),
            onEditBase: (id) => _related('base', batchId: id));
      case 'calendar':
        return DesktopOutboundCalendar(
            database: widget.database,
            task: _workspaces!.active.task,
            onOpenOrder: (id) => _related('orders', orderId: id),
            onOpenBatch: (id) => _related('inventory', batchId: id));
      case 'order-list':
      case 'orders':
        return DesktopOrderWorkbench(
            taskContext: _workspaces!.active.task,
            onOpenBatch: (id) => _related('inventory', batchId: id),
            initialSelectedOrderId: _newOrderId,
            database: widget.database,
            legacyTheme: Theme.of(context),
            onNewOrder: () => _newOrder(context),
            onOpenOrderList: () => _navigate('order-list'));
      case 'transfer':
        return FutureBuilder<String>(
            future: _resolvePath(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(child: Text('数据目录不可用，请检查文件权限。'));
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return Theme(
                  data: Theme.of(context),
                  child: LanTransferScreen(
                      desktop: true,
                      databasePath: snapshot.data!,
                      onPrepareImport: _prepareImport,
                      onImportCompleted: _completeImport));
            });
      default:
        return Theme(
            data: Theme.of(context),
            child: Navigator(
                onGenerateRoute: (_) => PageRouteBuilder<void>(
                    transitionDuration: Duration.zero,
                    reverseTransitionDuration: Duration.zero,
                    pageBuilder: (_, animation, secondary) => switch (_module) {
                          _ => const Center(child: Text('模块不可用')),
                        })));
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) =>
              AlertDialog(title: Text(title), content: Text(message), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('保留')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('确认')),
              ])) ??
      false;
  Future<bool> _leave() async {
    if (_workspaces!.saving || _importing) return false;
    if (_workspaces!.dirty &&
        !await _confirm('放弃全部工作台未保存内容？', '退出前检查所有标签。仅放弃布局和任务草稿，不删除已保存的业务数据。')) {
      return false;
    }
    if (!mounted) return false;
    _workspaces!.discardDrafts();
    return true;
  }

  void _related(String destination, {int? orderId, int? batchId}) {
    if (_importing || _workspaces!.saving) return;
    setState(() {
      if (orderId != null) _newOrderId = orderId;
      _workspaces!.active.task
          .openRelated(destination, orderId: orderId, batchId: batchId);
      _revision++;
    });
  }

  Future<void> _navigate(String module) async {
    if (module == _module || _importing || _workspaces!.saving) return;
    setState(() {
      _module = module;
      _revision++;
    });
  }

  Future<void> _cancel() async {
    final workspace = _workspace!;
    if (workspace.dirty &&
        !await _confirm('放弃未保存布局？', '仅放弃当前工作台布局草稿，其他工作台和业务数据不变。')) {
      return;
    }
    if (mounted) workspace.cancel();
  }

  Future<void> _reset() async {
    if (await _confirm('恢复当前工作台默认布局？', '会替换当前工作台的布局和未保存编辑，不修改其他工作台、主题或业务数据。') &&
        mounted) {
      await _action(() => _workspace!.reset(confirmed: true));
    }
  }

  Future<void> _action(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) _snack('设置已保存');
    } catch (_) {
      if (mounted) _snack('保存失败，请检查数据目录权限后重试；未保存的布局仍保留在编辑区。');
    }
  }

  void _snack(String text) =>
      DesktopNotice.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> _search() async {
    if (_importing || _workspaces!.saving) return;
    final hit = await showDialog<DesktopSearchHit>(
        context: context,
        builder: (_) => DesktopSearchDialog(database: widget.database));
    if (hit == null || !mounted) return;
    _related(hit.module,
        orderId: hit.module == 'orders' ? hit.id : null,
        batchId: hit.module == 'inventory' ? hit.id : null);
  }

  Future<void> _newOrder(BuildContext context) async {
    _navigate('new-order');
  }

  Future<void> _prepareImport() async {
    if (_importing) throw StateError('数据库正在更换');
    if (_workspaces!.saving) throw StateError('请等待工作台保存完成');
    if (_workspaces!.dirty) {
      final names = _workspaces!.entries
          .where((e) => e.dirty)
          .map((e) => e.title)
          .join('、');
      if (!await _confirm(
          '覆盖前处理工作台草稿', '工作台 $names 有未保存内容。确认放弃全部草稿后继续覆盖；保留将取消本次导入。')) {
        throw StateError('已保留工作台草稿，导入取消');
      }
      _workspaces!.discardDrafts();
    }
    // Transfer is the sole mounted module and has no database consumers.
    setState(() => _importing = true);
    await WidgetsBinding.instance.endOfFrame;
    try {
      await _syncMcp();
      await widget.onPrepareImport();
    } catch (_) {
      if (mounted) {
        setState(() => _importing = false);
        await _syncMcp();
      }
      rethrow;
    }
  }

  Future<void> _completeImport({bool seedIfEmpty = false}) async {
    await widget.onImportCompleted(seedIfEmpty: seedIfEmpty);
    if (mounted) {
      setState(() {
        _importing = false;
        _workspaces!.invalidateDatabase();
        _revision++;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) await _syncMcp();
    }
  }

  Future<void> _appearance() async {
    final preferences = _preferences!;
    await showDialog<void>(
        context: context,
        builder: (context) => ListenableBuilder(
            listenable: preferences,
            builder: (context, _) => AlertDialog(
                  title: const Text('主题'),
                  content: SizedBox(
                      width: 400,
                      child: SingleChildScrollView(
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            const SizedBox.shrink(),
                            if (preferences.loadWarning != null)
                              Text(preferences.loadWarning!),
                            Wrap(spacing: 8, children: [
                              for (final choice in DesktopThemeChoice.values)
                                ChoiceChip(
                                    label: Text(switch (choice) {
                                      DesktopThemeChoice.blue => '清朗蓝',
                                      DesktopThemeChoice.jade => '青瓷绿',
                                      DesktopThemeChoice.dark => '深色',
                                      DesktopThemeChoice.system => '跟随系统'
                                    }),
                                    selected: preferences.choice == choice,
                                    onSelected: preferences.saving
                                        ? null
                                        : (_) => _action(() => preferences
                                            .setAppearance(choice: choice)))
                            ]),
                            const SizedBox(height: 12),
                            Wrap(spacing: 8, children: [
                              for (final density in DesktopDensity.values)
                                ChoiceChip(
                                    label: Text(
                                        density == DesktopDensity.compact
                                            ? '紧凑'
                                            : '舒适'),
                                    selected: preferences.density == density,
                                    onSelected: preferences.saving
                                        ? null
                                        : (_) => _action(() => preferences
                                            .setAppearance(density: density)))
                            ]),
                          ]))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭'))
                  ],
                )));
  }
}
