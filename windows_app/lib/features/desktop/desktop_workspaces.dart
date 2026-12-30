import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'desktop_preferences.dart';

/// Session context only: never serialized with layouts or copied on clone.
class DesktopTaskContext {
  int databaseGeneration = 0;
  bool businessSaving = false;
  Object? qrSession;
  String module = 'home';
  String? returnOrigin;
  String orderQuery = '';
  int? orderStatus, selectedOrderId;
  int orderOffset = 0, orderSort = 0, orderRule = 0;
  bool orderCreatedDate = false;
  DateTimeRange? dateRange; // Order-list filter only.
  DateTimeRange? calendarDateRange;
  // Module date filters are independent session state.
  DateTimeRange? overviewDateRange;
  bool urgentOnly = false, exceptionOnly = false, pickedOnly = false;
  int? linkedOrderId,
      linkedBatchId,
      inventorySelectedBatch,
      calendarSelectedOrderId;
  String inventoryQuery = '',
      calendarQuery = '',
      inventoryStockFilter = '有库存',
      orderView = 'orders';
  String? inventoryProductCode;
  DateTimeRange? inventoryRange;
  DateTime? dailyReportDate;
  int? baseProductId, baseBatchId;
  double? baseEditorWidth;
  String baseQuery = '';
  // View-only archive: zero physical stock stays in the database.
  String baseStockFilter = '有库存';
  int? baseReceivedYear; // null = all, 0 = missing actual receipt date.
  bool calendarHistory = false;
  int? deliveryRecordId;
  String deliveryQuery = '';
  DateTimeRange? deliveryRange;
  final List<(String, int?, int?)> returnStack = [];
  void openRelated(String destination, {int? orderId, int? batchId}) {
    returnStack.add((module, linkedOrderId, linkedBatchId));
    linkedOrderId = orderId;
    linkedBatchId = batchId;
    module = destination;
  }

  String? get returnModule => returnStack.lastOrNull?.$1;
  void goBack() {
    if (returnStack.isEmpty) {
      returnToCanvas();
      return;
    }
    final previous = returnStack.removeLast();
    module = previous.$1;
    linkedOrderId = previous.$2;
    linkedBatchId = previous.$3;
  }

  final Map<String, Object?> drafts = {};
  bool get dirty => drafts.isNotEmpty;
  void open(String destination) {
    if (destination == module) return;
    if (destination != 'home' && module == 'home') returnOrigin ??= 'home';
    module = destination;
  }

  void returnToCanvas() {
    module = 'home';
    returnOrigin = null;
  }

  void invalidateDatabase() {
    databaseGeneration++;
    selectedOrderId = null;
    linkedOrderId = null;
    linkedBatchId = null;
    inventorySelectedBatch = null;
    inventoryProductCode = null;
    baseProductId = null;
    baseBatchId = null;
    calendarSelectedOrderId = null;
    deliveryRecordId = null;
    returnStack.clear();
    orderOffset = 0;
    qrSession = null;
    drafts.clear();
  }
}

class DesktopWorkspaceEntry {
  DesktopWorkspaceEntry(
      {required this.id,
      required this.title,
      required this.layout,
      Map<String, dynamic> extra = const {}})
      : extra = Map.of(extra);
  final String id;
  String title;
  final DesktopWorkspace layout;
  final DesktopTaskContext task = DesktopTaskContext();
  final Map<String, dynamic> extra;
  bool get dirty => layout.dirty || task.dirty;
  Map<String, dynamic> document(
          {String? title, Map<String, dynamic>? layout}) =>
      {
        ...extra,
        'id': id,
        'title': title ?? this.title,
        'layout': layout ?? this.layout.savedDocument,
      };
}

/// Owns persistence, not business data. Only the visible task is mounted.
class DesktopWorkspaceCollection extends ChangeNotifier {
  DesktopWorkspaceCollection._(this.store);
  final DesktopPreferenceStore store;
  final List<DesktopWorkspaceEntry> _entries = [];
  Map<String, dynamic> _extra = {};
  String _activeId = 'c';
  String? _backup;
  String? warning;
  bool locked = false, _saving = false;
  int _serial = 0;
  List<DesktopWorkspaceEntry> get entries => List.unmodifiable(_entries);
  String get activeId => _activeId;
  DesktopWorkspaceEntry get active =>
      _entries.firstWhere((e) => e.id == _activeId);
  bool get saving =>
      _saving || _entries.any((e) => e.layout.saving || e.task.businessSaving);
  bool get dirty => _entries.any((e) => e.dirty);

  static Future<DesktopWorkspaceCollection> load({
    required DesktopPreferenceStore store,
    DesktopWorkspace? initialC,
  }) async {
    final result = DesktopWorkspaceCollection._(store);
    result._hostLayout = initialC;
    final raw = await store.read('workspaces');
    try {
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is! Map<String, dynamic>) {
          throw const FormatException('工作台集合格式错误');
        }
        result._extra = Map.of(data);
        if (data['schemaVersion'] is num && data['schemaVersion'] > 3) {
          result.locked = true;
          result.warning = '工作台由较新版本创建，当前只读，不会覆盖原文件。';
        } else {
          if (data['schemaVersion'] != 3 ||
              data['workspaces'] is! List ||
              (data['workspaces'] as List).isEmpty ||
              (data['workspaces'] as List).length > 12) {
            throw const FormatException('工作台集合格式错误');
          }
          final ids = <String>{};
          for (final item in data['workspaces']) {
            if (item is! Map<String, dynamic> ||
                item['id'] is! String ||
                !RegExp(r'^[a-z0-9-]{1,64}$').hasMatch(item['id']) ||
                !ids.add(item['id']) ||
                item['title'] is! String ||
                (item['title'] as String).trim().isEmpty ||
                item['layout'] is! Map ||
                ![1, 2].contains(item['layout']['schemaVersion'])) {
              throw const FormatException('工作台内容格式错误');
            }
            final layout = await DesktopWorkspace.load(
                store: _LayoutStore(jsonEncode(item['layout']),
                    persistent: store, workspaceId: item['id']));
            if (layout.warning != null) {
              throw const FormatException('工作台布局格式错误');
            }
            result._attach(DesktopWorkspaceEntry(
                id: item['id'],
                title: ['a', 'b', 'c'].contains(item['id']) &&
                        item['title'] == (item['id'] as String).toUpperCase()
                    ? '工作台 ${['a', 'b', 'c'].indexOf(item['id']) + 1}'
                    : item['title'],
                layout: layout,
                extra: item));
          }
          if (ids.contains(data['activeId'])) {
            result._activeId = data['activeId'];
          } else {
            result._activeId = result._entries.first.id;
          }
        }
      } else {
        final legacy = await store.read('workspace');
        if (legacy != null) {
          result._backup = legacy;
          final data = jsonDecode(legacy);
          if (data is! Map<String, dynamic>) {
            throw const FormatException('旧布局格式错误');
          }
          if (data['schemaVersion'] is num && data['schemaVersion'] > 2) {
            result.locked = true;
            result.warning = '旧布局由较新版本创建，当前只读，不会覆盖原文件。';
          } else {
            if (![1, 2].contains(data['schemaVersion']) ||
                data['layouts'] is! Map) {
              throw const FormatException('旧布局格式错误');
            }
            for (final id in ['a', 'b', 'c']) {
              final doc = {...data, 'preset': id == 'a' ? 'a' : 'c'};
              // B starts from the C template, not a copy of migrated C data.
              if (id == 'b') doc['layouts'] = {};
              final layout = await DesktopWorkspace.load(
                  store: _LayoutStore(jsonEncode(doc),
                      persistent: store, workspaceId: id));
              if (layout.warning != null) {
                throw const FormatException('旧布局格式错误');
              }
              result._attach(DesktopWorkspaceEntry(
                  id: id,
                  title: '工作台 ${['a', 'b', 'c'].indexOf(id) + 1}',
                  layout: layout));
            }
          }
        }
      }
    } catch (_) {
      for (final entry in result._entries) {
        entry.layout.removeListener(result.notifyListeners);
        entry.layout.dispose();
      }
      result._entries.clear();
      result._backup = raw ?? result._backup;
      result.warning = '工作台文件无法读取，已显示默认布局；保存前保留原始文件。';
    }
    if (result._entries.isEmpty) {
      final layout = initialC ??
          await DesktopWorkspace.load(
              store: _LayoutStore(
                  jsonEncode(
                      {'schemaVersion': 2, 'preset': 'c', 'layouts': {}}),
                  persistent: store,
                  workspaceId: 'c'));
      result._activeId = 'c';
      result._attach(
          DesktopWorkspaceEntry(id: 'c', title: '工作台', layout: layout));
    }
    // An explicitly injected C layout belongs to the host; it remains the same object.
    if (initialC != null &&
        !identical(result.active.layout, initialC) &&
        result._entries.any((e) => e.id == 'c')) {
      final index = result._entries.indexWhere((e) => e.id == 'c');
      final old = result._entries[index];
      if (!identical(old.layout, initialC)) {
        old.layout.removeListener(result.notifyListeners);
        old.layout.dispose();
        final replacement = DesktopWorkspaceEntry(
            id: 'c', title: old.title, layout: initialC, extra: old.extra);
        result._entries[index] = replacement;
        result._bind(replacement);
      }
    }
    return result;
  }

  void _attach(DesktopWorkspaceEntry entry) {
    _entries.add(entry);
    _bind(entry);
  }

  void _bind(DesktopWorkspaceEntry entry) {
    entry.layout.persistDocument =
        (document) => _write(_entries, layoutId: entry.id, layout: document);
    entry.layout.addListener(notifyListeners);
  }

  void select(String id) {
    if (saving || !_entries.any((e) => e.id == id)) return;
    _activeId = id;
    notifyListeners();
  }

  Future<void> _write(List<DesktopWorkspaceEntry> entries,
      {String? activeId,
      String? titleId,
      String? title,
      String? layoutId,
      Map<String, dynamic>? layout}) async {
    if (locked) throw StateError('较新版本文件只读');
    if (_saving) throw StateError('工作台正在保存');
    _saving = true;
    notifyListeners();
    try {
      if (_backup != null) {
        // Do not overwrite a previously preserved migration source.
        if (await store.read('workspaces-before-s1') == null) {
          await store.write('workspaces-before-s1', _backup!);
        }
      }
      await store.write(
          'workspaces',
          jsonEncode({
            ..._extra,
            'schemaVersion': 3,
            'activeId': activeId ?? _activeId,
            'workspaces': [
              for (final e in entries)
                e.document(
                    title: e.id == titleId ? title : null,
                    layout: e.id == layoutId ? layout : null)
            ],
          }));
      _backup = null;
      warning = null;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<void> rename(String id, String title) async {
    final value = title.trim();
    if (value.isEmpty || value.length > 24) {
      throw const FormatException('名称应为1–24个字符');
    }
    final entry = _entries.firstWhere((e) => e.id == id);
    await _write(_entries, titleId: id, title: value);
    entry.title = value;
    notifyListeners();
  }

  Future<void> reorder(String id, int offset) async {
    final index = _entries.indexWhere((e) => e.id == id);
    final target = index + offset;
    if (index < 0 || target < 0 || target >= _entries.length) return;
    final next = List.of(_entries);
    final e = next.removeAt(index);
    next.insert(target, e);
    await _write(next);
    _entries
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  Future<void> create(String title, {bool empty = false}) async {
    final value = title.trim();
    if (value.isEmpty || value.length > 24) {
      throw const FormatException('名称应为1–24个字符');
    }
    if (saving || locked) throw StateError('工作台当前不能创建');
    if (_entries.length >= 12) throw StateError('最多12个工作台');
    final id =
        'workspace-${DateTime.now().microsecondsSinceEpoch}-${_serial++}';
    final layout = await DesktopWorkspace.load(
        store: _LayoutStore(
            jsonEncode({
              'schemaVersion': 2,
              'preset': 'c',
              'layouts': empty ? {'c': []} : {},
            }),
            persistent: store,
            workspaceId: id));
    final entry = DesktopWorkspaceEntry(id: id, title: value, layout: layout);
    try {
      await _write([..._entries, entry], activeId: id);
    } catch (_) {
      layout.dispose();
      rethrow;
    }
    _attach(entry);
    _activeId = id;
    notifyListeners();
  }

  Future<void> clone(String id) async {
    if (_entries.length >= 12) throw StateError('最多12个工作台');
    final source = _entries.firstWhere((e) => e.id == id);
    final newId =
        'workspace-${DateTime.now().microsecondsSinceEpoch}-${_serial++}';
    final layout = await DesktopWorkspace.load(
        store: _LayoutStore(
            jsonEncode({
              'schemaVersion': 2,
              'preset': source.layout.preset.name,
              'layouts': {
                source.layout.preset.name:
                    source.layout.widgets.map((e) => e.toJson()).toList(),
              },
            }),
            persistent: store,
            workspaceId: newId));
    final entry = DesktopWorkspaceEntry(
        id: newId, title: '${source.title} 副本', layout: layout);
    try {
      await _write([..._entries, entry], activeId: newId);
    } catch (_) {
      layout.dispose();
      rethrow;
    }
    _attach(entry);
    _activeId = newId;
    notifyListeners();
  }

  Future<bool> close(String id, {bool discardConfirmed = false}) async {
    final entry = _entries.firstWhere((e) => e.id == id);
    if (_entries.length == 1 || (entry.dirty && !discardConfirmed)) {
      return false;
    }
    final next = _entries.where((e) => e.id != id).toList();
    final activeId = id == _activeId ? next.first.id : _activeId;
    await _write(next, activeId: activeId);
    _entries.remove(entry);
    _activeId = activeId;
    entry.layout.removeListener(notifyListeners);
    entry.layout.persistDocument = null;
    // Host disposes an injected workspace, so disposal is centralized in release().
    if (!identical(entry.layout, _hostLayout)) entry.layout.dispose();
    notifyListeners();
    return true;
  }

  DesktopWorkspace? _hostLayout;
  void retainHostLayout(DesktopWorkspace? layout) => _hostLayout = layout;
  void invalidateDatabase() {
    for (final e in _entries) {
      e.task.invalidateDatabase();
    }
    notifyListeners();
  }

  void discardDrafts() {
    for (final e in _entries) {
      e.layout.cancel();
      e.task.drafts.clear();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    for (final e in _entries) {
      e.layout.removeListener(notifyListeners);
      e.layout.persistDocument = null;
      if (!identical(e.layout, _hostLayout)) e.layout.dispose();
    }
    super.dispose();
  }
}

class _LayoutStore implements DesktopPreferenceStore {
  _LayoutStore(this.source,
      {required this.persistent, required this.workspaceId});
  final DesktopPreferenceStore persistent;
  final String workspaceId;
  final String source;
  @override
  Future<String?> read(String name) async => name == 'workspace'
      ? source
      : await persistent.read('workspace-$workspaceId-$name');
  @override
  Future<void> write(String name, String json) async {
    if (name != 'workspace') {
      await persistent.write('workspace-$workspaceId-$name', json);
    }
  }
}
