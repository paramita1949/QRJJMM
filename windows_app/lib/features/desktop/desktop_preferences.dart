import 'dart:convert';
import 'dart:io';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'desktop_canvas_model.dart';

import 'package:flutter/material.dart';
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';

/// Injectable storage keeps preferences testable without platform channels.
abstract class DesktopPreferenceStore {
  Future<String?> read(String name);
  Future<void> write(String name, String json);
}

class FileDesktopPreferenceStore implements DesktopPreferenceStore {
  FileDesktopPreferenceStore({Future<Directory> Function()? directory})
      : _directory = directory ?? appDocumentsDirectory;

  final Future<Directory> Function() _directory;
  // Different mounted workspaces can own separate stores for the same file.
  // Serialize by resolved path, not by widget/store instance or temporary name.
  static final _operations = <String, Future<void>>{};

  Future<T> _serialized<T>(File file, Future<T> Function() action) {
    final path = Platform.isWindows
        ? file.absolute.path.toLowerCase()
        : file.absolute.path;
    final operation =
        (_operations[path] ?? Future<void>.value()).then((_) => action());
    final tail =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _operations[path] = tail;
    tail.then((_) {
      if (identical(_operations[path], tail)) _operations.remove(path);
    });
    return operation;
  }

  Future<T> _retrySharing<T>(Future<T> Function() action) async {
    for (var attempt = 0;; attempt++) {
      try {
        return await action();
      } on FileSystemException catch (error) {
        final code = error.osError?.errorCode;
        if (!Platform.isWindows || (code != 32 && code != 33) || attempt >= 4) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 40 * (attempt + 1)));
      }
    }
  }

  Future<File> _file(String name) async {
    final root = await _directory();
    final directory = Directory('${root.path}/desktop');
    await directory.create(recursive: true);
    return File('${directory.path}/$name.json');
  }

  @override
  Future<String?> read(String name) async {
    final file = await _file(name);
    // Reads use the current/backup document directly. They must not wait on a
    // caller-zone write continuation (for example a widget lifecycle save).
    return _retrySharing(() async {
      if (await file.exists()) return SecurityFiles.readText(file);
      final backup = File('${file.path}.bak');
      return await backup.exists() ? SecurityFiles.readText(backup) : null;
    });
  }

  @override
  Future<void> write(String name, String json) async {
    final file = await _file(name);
    await _serialized(file, () => _write(file, json));
  }

  Future<void> _write(File file, String json) async {
    final temporary = File('${file.path}.tmp');
    final backup = File('${file.path}.bak');
    if (VaultSession.active == null) {
      // A fresh tmp must not replace/delete a locked encrypted document.
      if (await file.exists()) await SecurityFiles.readBytes(file);
      if (await backup.exists()) await SecurityFiles.readBytes(backup);
    }
    await _retrySharing(() => SecurityFiles.writeText(temporary, json));
    // Windows cannot reliably rename over an existing file. Keep recoverable
    // bytes until the new document has been moved into place.
    if (await backup.exists()) await _retrySharing(backup.delete);
    final existed = await file.exists();
    if (existed) await _retrySharing(() => file.rename(backup.path));
    try {
      await _retrySharing(() => temporary.rename(file.path));
    } catch (_) {
      if (existed && await backup.exists()) {
        await _retrySharing(() => backup.rename(file.path));
      }
      rethrow;
    }
    // A cleanup failure must not report a successfully persisted write as
    // failed. The current document takes precedence over the backup on read.
    try {
      if (await backup.exists()) await backup.delete();
    } on FileSystemException {
      // A future write will retry cleanup before replacing any current bytes.
    }
  }
}

enum DesktopThemeChoice { blue, jade, dark, system }

enum DesktopDensity { compact, comfortable }

enum DesktopPreset { c, a }

T _enumValue<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.where((value) => value.name == name).firstOrNull ?? fallback;

Map<String, dynamic> _document(String? source) {
  if (source == null) return {};
  final decoded = jsonDecode(source);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('设置必须是 JSON 对象');
  }
  return decoded;
}

/// Parent listens to this notifier when constructing MaterialApp.
class DesktopPreferences extends ChangeNotifier {
  DesktopPreferences({DesktopPreferenceStore? store})
      : store = store ?? FileDesktopPreferenceStore();

  final DesktopPreferenceStore store;
  DesktopThemeChoice _choice = DesktopThemeChoice.blue;
  DesktopDensity _density = DesktopDensity.compact;
  String? loadWarning;
  bool _saving = false;
  bool get saving => _saving;
  DesktopThemeChoice get choice => _choice;
  DesktopDensity get density => _density;

  static Future<DesktopPreferences> load(
      {DesktopPreferenceStore? store}) async {
    final result = DesktopPreferences(store: store);
    try {
      final data = _document(await result.store.read('appearance'));
      result._choice = _enumValue(
          DesktopThemeChoice.values, data['theme'], DesktopThemeChoice.blue);
      result._density = _enumValue(
          DesktopDensity.values, data['density'], DesktopDensity.compact);
    } catch (_) {
      result.loadWarning = '外观设置无法读取，已使用清朗蓝；重新选择后保存。';
    }
    return result;
  }

  ThemeMode get themeMode => switch (_choice) {
        DesktopThemeChoice.dark => ThemeMode.dark,
        DesktopThemeChoice.system => ThemeMode.system,
        _ => ThemeMode.light,
      };

  ThemeData get theme => _theme(Brightness.light);
  ThemeData get darkTheme => _theme(Brightness.dark);

  ThemeData _theme(Brightness brightness) {
    final seed = _choice == DesktopThemeChoice.jade
        ? const Color(0xFF146954)
        : const Color(0xFF3F5F85);
    final colors = ColorScheme.fromSeed(seedColor: seed, brightness: brightness)
        .copyWith(
            primaryContainer: brightness == Brightness.dark
                ? const Color(0xFF314151)
                : _choice == DesktopThemeChoice.jade
                    ? const Color(0xFFE7F2ED)
                    : const Color(0xFFEAF0F6),
            onPrimaryContainer: brightness == Brightness.dark
                ? const Color(0xFFE1EAF4)
                : _choice == DesktopThemeChoice.jade
                    ? const Color(0xFF245C47)
                    : const Color(0xFF294766),
            surface: brightness == Brightness.dark
                ? const Color(0xFF1C222A)
                : Colors.white,
            surfaceContainerLowest: brightness == Brightness.dark
                ? const Color(0xFF14191F)
                : const Color(0xFFF5F6F8),
            surfaceContainerLow: brightness == Brightness.dark
                ? const Color(0xFF232A33)
                : const Color(0xFFF8F9FB),
            outlineVariant: brightness == Brightness.dark
                ? const Color(0xFF3A434E)
                : const Color(0xFFE0E3E8));
    return ThemeData(
      useMaterial3: true,
      textTheme: const TextTheme(
          bodyMedium: TextStyle(fontSize: 16, height: 1.45),
          bodySmall: TextStyle(fontSize: 14, height: 1.4),
          titleMedium:
              TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w600),
          titleLarge:
              TextStyle(fontSize: 20, height: 1.3, fontWeight: FontWeight.w600),
          titleSmall: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: colors.surfaceContainerLow,
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12)),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)))),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 40),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)))),
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surfaceContainerLowest,
      fontFamily: 'Microsoft YaHei UI',
      visualDensity: _density == DesktopDensity.compact
          ? VisualDensity.compact
          : VisualDensity.standard,
      cardTheme: CardThemeData(
        elevation: 0,
        color: colors.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  Future<void> setAppearance({
    DesktopThemeChoice? choice,
    DesktopDensity? density,
  }) async {
    if (_saving) return;
    final nextChoice = choice ?? _choice;
    final nextDensity = density ?? _density;
    _saving = true;
    notifyListeners();
    try {
      await store.write(
          'appearance',
          jsonEncode({
            'schemaVersion': 1,
            'theme': nextChoice.name,
            'density': nextDensity.name,
          }));
      _choice = nextChoice;
      _density = nextDensity;
      loadWarning = null;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }
}

const desktopWidgetTitles = {
  'summary': '实时库存',
  'order-workbench': '订单速览',
  'daily-report': '出库日报',
  'monthly-report': '出库月报',
  'inventory': '实时库存',
  'inventory-change': '区间库存变化',
  'pending-orders': '待拣货',
  'picked-orders': '已拣货',
  'new-orders': '新增订单',
  'done-orders': '已出库',
  'shortcuts': '常用操作',
  'order-trend': '订单趋势',
  'month-total': '区间订单量',
  'flow-trend': '库存流水趋势',
  'order-list': '订单信息',
  'calendar': '出库日历',
  'delivery': '交货计划',
  'qr': 'QR 箱码',
  'base': '入库详情',
  'transfer': '备份传输',
  'ai': 'AI 设置',
  'time-tools': '时间筛选',
  'date-range': '时间范围',
  'order-status': '运单状态分布',
  'stock-ranking': '产品库存排名',
  'merchant-ranking': '商家出库榜',
  'product-ranking': '产品码出库榜',
};

/// Existing business entry points: add a registry entry, not another sidebar page.
const desktopComponentModules = <String, String>{
  'order-workbench': 'orders',
  'inventory': 'inventory',
  'order-list': 'orders',
  'calendar': 'calendar',
  'delivery': 'delivery',
  'qr': 'qr',
  'base': 'base',
  'transfer': 'transfer',
  'ai': 'ai',
};

const repeatableDesktopWidgets = {
  'order-trend',
  'month-total',
  'flow-trend',
  'merchant-ranking',
  'product-ranking',
};

class DesktopWidgetConfig {
  const DesktopWidgetConfig({
    required this.id,
    required this.type,
    this.span = 4,
    this.period = 'week',
    this.extra = const {},
  });
  final String id;
  final String type;
  final int span;
  final String period;

  /// Retain opaque settings and future fields without interpreting them.
  final Map<String, dynamic> extra;
  bool get known => desktopWidgetTitles.containsKey(type);
  bool get positionLocked => extra['locked'] == true;
  String get title =>
      extra['title'] is String && (extra['title'] as String).trim().isNotEmpty
          ? extra['title'] as String
          : desktopWidgetTitles[type] ?? '不可用组件 · $type';
  Rect? get rect {
    final r = extra['rect'];
    if (r is! Map ||
        !['x', 'y', 'w', 'h']
            .every((k) => r[k] is num && (r[k] as num).isFinite)) {
      return null;
    }
    final raw = Rect.fromLTWH(
        (r['x'] as num).toDouble(),
        (r['y'] as num).toDouble(),
        (r['w'] as num).toDouble(),
        (r['h'] as num).toDouble());
    return DesktopGeometry.clamp(raw, type,
        canvasWidth: raw.right > DesktopGeometry.width
            ? raw.right
            : DesktopGeometry.width);
  }

  DesktopWidgetConfig withSettings(
          {Rect? rect, bool? locked, String? title, String? period}) =>
      DesktopWidgetConfig(
          id: id,
          type: type,
          span: span,
          period: period ?? this.period,
          extra: {
            ...extra,
            if (rect != null)
              'rect': {
                'x': rect.left,
                'y': rect.top,
                'w': rect.width,
                'h': rect.height
              },
            if (locked != null) 'locked': locked,
            if (title != null) 'title': title
          });

  DesktopWidgetConfig copyWith({int? span, String? period}) =>
      DesktopWidgetConfig(
        id: id,
        type: type,
        span: span ?? this.span,
        period: period ?? this.period,
        extra: extra,
      );

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'type': type,
        'span': span,
        'period': period,
      };

  static List<DesktopWidgetConfig> parse(Object? source) {
    if (source is! List) throw const FormatException('组件必须是列表');
    final ids = <String>{};
    final types = <String>{};
    final result = <DesktopWidgetConfig>[];
    for (final entry in source.take(24)) {
      if (entry is! Map || entry['type'] is! String) continue;
      final type = entry['type'] as String;
      if (!RegExp(r'^[a-z][a-z0-9-]{0,63}$').hasMatch(type) ||
          (!types.add(type) && !repeatableDesktopWidgets.contains(type))) {
        continue;
      }
      final rawId = entry['id'];
      final id = rawId is String && rawId.isNotEmpty && !ids.contains(rawId)
          ? rawId
          : '$type-${result.length}';
      ids.add(id);
      var span =
          [4, 6, 8, 12].contains(entry['span']) ? entry['span'] as int : 4;
      if (type == 'summary') span = 12;
      if (type == 'order-workbench' && span < 8) span = 8;
      result.add(DesktopWidgetConfig(
        id: id,
        type: type,
        span: span,
        period: entry['period'] == 'month' ? 'month' : 'week',
        extra: Map.unmodifiable(Map<String, dynamic>.from(entry)
          ..remove('id')
          ..remove('type')
          ..remove('span')
          ..remove('period')),
      ));
    }
    return List.unmodifiable(result);
  }
}

/// Edits are isolated from saved layouts and from appearance preferences.
class DesktopWorkspace extends ChangeNotifier {
  DesktopWorkspace({DesktopPreferenceStore? store})
      : store = store ?? FileDesktopPreferenceStore();
  final DesktopPreferenceStore store;
  Future<void> Function(Map<String, dynamic>)? persistDocument;
  Map<String, dynamic> _extraDocument = {};
  Map<String, dynamic> get savedDocument => {
        ..._extraDocument,
        'schemaVersion': 2,
        'canvasWidths': {
          for (final e in _designWidths.entries) e.key.name: e.value
        },
        'preset': _preset.name,
        'layouts': {
          for (final p in DesktopPreset.values)
            p.name: (_layouts[p] ?? defaults(p))
                .asMap()
                .entries
                .map((e) => e.value
                    .withSettings(
                        rect: e.value.rect ??
                            DesktopGeometry.initial(e.value.type, e.key))
                    .toJson())
                .toList()
        },
      };
  String? selectedComponentId;
  Offset canvasScrollOffset = Offset.zero;
  DesktopPreset _preset = DesktopPreset.c;
  final Map<DesktopPreset, List<DesktopWidgetConfig>> _layouts = {};
  // Factory layouts are design-space layouts, not fixed-width screen content.
  // Persist the basis so opening/editing/saving use the same transform.
  final Map<DesktopPreset, double> _designWidths = {
    for (final p in DesktopPreset.values) p: DesktopGeometry.width,
  };
  List<DesktopWidgetConfig>? _draft;
  bool _saving = false;
  bool _locked = false;
  String? warning;
  String? _legacySource;
  final List<List<DesktopWidgetConfig>> _history = [], _future = [];
  bool get canUndo => editing && _history.isNotEmpty && !saving;
  bool get canRedo => editing && _future.isNotEmpty && !saving;
  bool get layoutLocked => !editing;
  double _viewportWidth = DesktopGeometry.width;
  void fitViewport(double width) => _viewportWidth = width
      .clamp(DesktopGeometry.width, DesktopGeometry.maximumWidth)
      .toDouble();
  double get canvasWidth => widgets
          .fold<double>(_designWidths[_preset] ?? _viewportWidth, (value, c) {
        final right = (c.rect ?? DesktopGeometry.initial(c.type, 0)).right;
        return right > value ? right : value;
      });
  Rect geometry(DesktopWidgetConfig c) =>
      c.rect ?? DesktopGeometry.initial(c.type, widgets.indexOf(c));
  double get canvasHeight => widgets.fold<double>(
      800, (h, c) => geometry(c).bottom + 24 > h ? geometry(c).bottom + 24 : h);
  DesktopPreset get preset => _preset;
  bool get editing => _draft != null;
  bool get saving => _saving;
  bool get locked => _locked;
  List<DesktopWidgetConfig> get widgets =>
      List.unmodifiable(_draft ?? _layouts[_preset] ?? defaults(_preset));
  bool get dirty =>
      editing &&
      jsonEncode(_draft!.map((x) => x.toJson()).toList()) !=
          jsonEncode((_layouts[_preset] ?? defaults(_preset))
              .map((x) => x.toJson())
              .toList());

  static List<DesktopWidgetConfig> defaults(DesktopPreset preset) => [
        for (final (i, type) in [
          'inventory',
          'pending-orders',
          'picked-orders',
          'new-orders',
          'done-orders'
        ].indexed)
          DesktopWidgetConfig(id: type, type: type, extra: {
            'rect': {'x': 24 + i * 216, 'y': 24, 'w': 208, 'h': 168}
          }),
        const DesktopWidgetConfig(
            id: 'order-workbench',
            type: 'order-workbench',
            span: 8,
            extra: {
              'rect': {'x': 24, 'y': 208, 'w': 520, 'h': 304}
            }),
        const DesktopWidgetConfig(
            id: 'daily-report',
            type: 'daily-report',
            extra: {
              'rect': {'x': 560, 'y': 208, 'w': 536, 'h': 304}
            }),
        const DesktopWidgetConfig(
            id: 'order-trend',
            type: 'order-trend',
            extra: {
              'rect': {'x': 24, 'y': 528, 'w': 520, 'h': 240}
            }),
        const DesktopWidgetConfig(id: 'flow-trend', type: 'flow-trend', extra: {
          'rect': {'x': 560, 'y': 528, 'w': 536, 'h': 240}
        }),
        if (preset == DesktopPreset.a)
          const DesktopWidgetConfig(id: 'shortcuts', type: 'shortcuts', extra: {
            'rect': {'x': 24, 'y': 784, 'w': 1072, 'h': 184}
          }),
      ];

  static Future<DesktopWorkspace> load({DesktopPreferenceStore? store}) async {
    final result = DesktopWorkspace(store: store);
    try {
      final raw = await result.store.read('workspace');
      final data = _document(raw);
      result._extraDocument = Map.of(data);
      if (data['schemaVersion'] == 1) result._legacySource = raw;
      if (data.isEmpty) return result;
      if (data['schemaVersion'] is num && data['schemaVersion'] > 2) {
        result._locked = true;
        result.warning = '布局由较新版本创建；仅显示默认布局。确认恢复默认后才会覆盖。';
        return result;
      }
      if (![1, 2].contains(data['schemaVersion']) || data['layouts'] is! Map) {
        throw const FormatException('布局格式无法识别');
      }
      result._preset =
          _enumValue(DesktopPreset.values, data['preset'], DesktopPreset.c);
      for (final preset in DesktopPreset.values) {
        final source = (data['layouts'] as Map)[preset.name];
        if (source != null) {
          final upgraded = _upgradeCompactCore(source, preset);
          if (upgraded != null) {
            result._layouts[preset] = List.unmodifiable(upgraded);
            result._designWidths[preset] = upgraded.fold<double>(
                DesktopGeometry.width,
                (width, c) =>
                    (c.rect?.right ?? 0) > width ? c.rect!.right : width);
            continue;
          }
          // Only the exact former factory layout is upgraded. User positions,
          // titles, locks and additional settings must never be reset.
          if (_isPreviousDefault(source, preset)) {
            result._layouts[preset] = List.unmodifiable(defaults(preset));
            continue;
          }
          final widths = data['canvasWidths'];
          final savedWidth = widths is Map ? widths[preset.name] : null;
          if (savedWidth is num &&
              savedWidth.isFinite &&
              savedWidth >= DesktopGeometry.width &&
              savedWidth <= DesktopGeometry.maximumWidth) {
            result._designWidths[preset] = savedWidth.toDouble();
          } else if (_isCurrentFactory(source, preset)) {
            result._designWidths[preset] = DesktopGeometry.width;
          } else {
            // Existing customized layouts remain at their saved coordinates.
            result._designWidths.remove(preset);
          }
          final parsed = DesktopWidgetConfig.parse(source),
              placed = <DesktopWidgetConfig>[];
          for (var i = 0; i < parsed.length; i++) {
            final c = parsed[i];
            var rect = c.rect ??
                DesktopGeometry.vacant(DesktopGeometry.initial(c.type, i),
                    c.type, placed.map((x) => x.rect!));
            if (placed.any((x) => DesktopGeometry.overlaps(rect, x.rect!))) {
              final extent = parsed.fold<double>(DesktopGeometry.width,
                  (v, x) => (x.rect?.right ?? 0) > v ? x.rect!.right : v);
              rect = DesktopGeometry.vacant(
                  rect, c.type, placed.map((x) => x.rect!),
                  canvasWidth: extent);
              result.warning = '已整理重叠组件，保存后保留新位置';
            }
            placed.add(c.withSettings(rect: rect));
          }
          result._layouts[preset] = List.unmodifiable(placed);
        }
      }
    } catch (_) {
      result._layouts.clear();
      result._preset = DesktopPreset.c;
      result.warning = '布局无法读取，已显示 C 默认布局；保存布局会替换损坏设置。';
    }
    return result;
  }

  static bool _isCompactFactory(Object? source, DesktopPreset preset) {
    if (source is! List ||
        source.length != (preset == DesktopPreset.a ? 7 : 6)) {
      return false;
    }
    const rects = {
      'summary': [24, 24, 344, 272],
      'order-workbench': [392, 24, 344, 272],
      'daily-report': [760, 24, 336, 272],
      'order-trend': [24, 320, 520, 240],
      'month-total': [24, 584, 344, 240],
      'flow-trend': [568, 320, 528, 240],
      'shortcuts': [392, 584, 704, 184],
    };
    final seen = <String>{};
    for (final item in source) {
      if (item is! Map ||
          item['id'] != item['type'] ||
          item['period'] != 'week' ||
          item.keys.any(
              (k) => !['id', 'type', 'span', 'period', 'rect'].contains(k))) {
        return false;
      }
      final r = item['rect'], values = rects[item['type']];
      if (values == null ||
          r is! Map ||
          r.length != 4 ||
          !seen.add(item['id'] as String)) {
        return false;
      }
      for (var i = 0; i < 4; i++) {
        if (r[['x', 'y', 'w', 'h'][i]] != values[i]) return false;
      }
    }
    return seen.containsAll([
          'summary',
          'order-workbench',
          'daily-report',
          'order-trend',
          'month-total',
          'flow-trend'
        ]) &&
        (preset == DesktopPreset.a
            ? seen.contains('shortcuts')
            : !seen.contains('shortcuts'));
  }

  static bool _isCurrentFactory(Object? source, DesktopPreset preset) {
    if (source is! List || source.length != defaults(preset).length) {
      return false;
    }
    final expected = {for (final c in defaults(preset)) c.id: c};
    final seen = <String>{};
    for (final item in source) {
      if (item is! Map ||
          item['id'] != item['type'] ||
          item['period'] != 'week' ||
          item.keys.any(
              (k) => !['id', 'type', 'span', 'period', 'rect'].contains(k))) {
        return false;
      }
      final c = expected[item['id']], r = item['rect'];
      if (c == null || r is! Map || r.length != 4 || !seen.add(c.id)) {
        return false;
      }
      final rect = c.rect!;
      if (r['x'] != rect.left ||
          r['y'] != rect.top ||
          r['w'] != rect.width ||
          r['h'] != rect.height) {
        return false;
      }
    }
    return seen.length == expected.length;
  }

  /// A user-added component must not prevent upgrading untouched factory tiles.
  /// Only the exact old core is replaced; extra IDs/settings/rectangles survive.
  static List<DesktopWidgetConfig>? _upgradeCompactCore(
      Object? source, DesktopPreset preset) {
    if (source is! List) return null;
    final coreIds = <String>{
      'summary',
      'order-workbench',
      'daily-report',
      'order-trend',
      'month-total',
      'flow-trend',
      if (preset == DesktopPreset.a) 'shortcuts'
    };
    final core =
        source.where((e) => e is Map && coreIds.contains(e['id'])).toList();
    if (!_isCompactFactory(core, preset)) return null;
    final extras =
        source.where((e) => e is! Map || !coreIds.contains(e['id'])).toList();
    final parsed = DesktopWidgetConfig.parse(extras);
    if (parsed.length != extras.length ||
        parsed.any((e) =>
            coreIds.contains(e.type) ||
            defaults(preset).any((c) => c.type == e.type))) {
      return null;
    }
    final placed = [...defaults(preset)];
    for (final extra in parsed) {
      var rect =
          extra.rect ?? DesktopGeometry.initial(extra.type, placed.length);
      if (placed.any((c) => DesktopGeometry.overlaps(c.rect!, rect))) {
        // Never move a locked custom widget as an incidental migration.
        if (extra.positionLocked) return null;
        rect = DesktopGeometry.vacant(
            rect, extra.type, placed.map((c) => c.rect!),
            canvasWidth: rect.right > DesktopGeometry.width
                ? rect.right
                : DesktopGeometry.width);
      }
      placed.add(extra.rect == rect ? extra : extra.withSettings(rect: rect));
    }
    return placed.length <= 24 ? placed : null;
  }

  static bool _isPreviousDefault(Object? source, DesktopPreset preset) {
    if (_isCompactFactory(source, preset)) return true;
    if (preset != DesktopPreset.c || source is! List || source.length != 6) {
      return false;
    }
    const rects = {
      'summary': [24, 24, 1072, 128],
      'order-workbench': [24, 176, 688, 328],
      'time-tools': [736, 176, 360, 568],
      'month-total': [736, 768, 360, 256],
      'order-trend': [24, 1048, 1072, 256],
      'flow-trend': [24, 528, 688, 240],
    };
    final seen = <String>{};
    for (final item in source) {
      if (item is! Map ||
          item['id'] != item['type'] ||
          item['period'] != 'week' ||
          item.keys.any(
              (k) => !['id', 'type', 'span', 'period', 'rect'].contains(k))) {
        return false;
      }
      final expected = rects[item['id']], r = item['rect'];
      if (expected == null ||
          r is! Map ||
          r.length != 4 ||
          !seen.add(item['id'] as String)) {
        return false;
      }
      for (var i = 0; i < 4; i++) {
        if (r[['x', 'y', 'w', 'h'][i]] != expected[i]) return false;
      }
    }
    return seen.length == rects.length;
  }

  void beginEdit() {
    if (saving || locked) return;
    if (editing) return;
    _draft = List.of(widgets);
    _history.clear();
    _future.clear();
    notifyListeners();
  }

  void cancel() {
    if (saving) return;
    _draft = null;
    _history.clear();
    _future.clear();
    notifyListeners();
  }

  void add(String type, {String? before}) {
    if (!editing ||
        saving ||
        !desktopWidgetTitles.containsKey(type) ||
        _draft!.any((x) => x.type == type)) {
      return;
    }
    final index = _draft!.indexWhere((x) => x.id == before);
    _draft!.insert(
        index < 0 ? _draft!.length : index,
        DesktopWidgetConfig(
          id: type,
          type: type,
          span: type == 'summary'
              ? 12
              : type == 'order-workbench'
                  ? 8
                  : 4,
        ));
    notifyListeners();
  }

  void remove(String id) {
    if (!editing || saving) return;
    remember();
    _draft!.removeWhere((x) => x.id == id);
    notifyListeners();
  }

  /// Place an existing widget before another; null means the end.
  void move(String id, {String? before}) {
    if (!editing || saving || id == before) return;
    final index = _draft!.indexWhere((x) => x.id == id);
    if (index < 0 || (before != null && !_draft!.any((x) => x.id == before))) {
      return;
    }
    if (_draft![index].positionLocked) return;
    final item = _draft!.removeAt(index);
    final target = _draft!.indexWhere((x) => x.id == before);
    _draft!.insert(target < 0 ? _draft!.length : target, item);
    notifyListeners();
  }

  void resize(String id, int span) {
    if (!editing || saving || ![4, 6, 8, 12].contains(span)) return;
    final index = _draft!.indexWhere((x) => x.id == id);
    if (index < 0) return;
    final item = _draft![index];
    if (item.positionLocked) return;
    if (item.type == 'summary') span = 12;
    if (item.type == 'order-workbench' && span < 8) span = 8;
    _draft![index] = item.copyWith(span: span);
    notifyListeners();
  }

  void setPeriod(String id, String period) {
    if (!editing || saving) return;
    final index = _draft!.indexWhere((x) => x.id == id);
    if (index < 0) return;
    _draft![index] =
        _draft![index].copyWith(period: period == 'month' ? 'month' : 'week');
    notifyListeners();
  }

  void remember([List<DesktopWidgetConfig>? before]) {
    if (!editing || saving) return;
    _history.add(List.of(before ?? _draft!));
    if (_history.length > 40) _history.removeAt(0);
    _future.clear();
  }

  void undo() {
    if (!canUndo) return;
    _future.add(List.of(_draft!));
    _draft = _history.removeLast();
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _history.add(List.of(_draft!));
    _draft = _future.removeLast();
    notifyListeners();
  }

  void restoreGesture(List<DesktopWidgetConfig> before) {
    if (!editing || saving) return;
    _draft = List.of(before);
    notifyListeners();
  }

  bool place(String id, Rect rect, {bool allowCollision = false}) {
    if (!editing || saving) return false;
    final i = _draft!.indexWhere((c) => c.id == id);
    if (i < 0 || _draft![i].positionLocked) return false;
    final c = _draft![i],
        next = DesktopGeometry.clamp(rect, c.type, canvasWidth: canvasWidth);
    if (!allowCollision &&
        _draft!.any(
            (o) => o.id != id && DesktopGeometry.overlaps(next, geometry(o)))) {
      return false;
    }
    _draft![i] = c.withSettings(rect: next);
    notifyListeners();
    return true;
  }

  String? addAt(String type, {Offset? position}) {
    if (!editing ||
        saving ||
        !desktopWidgetTitles.containsKey(type) ||
        widgets.length >= 24) {
      return null;
    }
    if (!repeatableDesktopWidgets.contains(type) &&
        widgets.any((c) => c.type == type)) {
      return null;
    }
    final initial = DesktopGeometry.initial(type, widgets.length);
    final rect = DesktopGeometry.vacant(
        position == null
            ? Rect.fromLTWH(24, 24, initial.width, initial.height)
            : Rect.fromLTWH(
                position.dx, position.dy, initial.width, initial.height),
        type,
        widgets.map(geometry),
        canvasWidth: canvasWidth);
    remember();
    var stamp = DateTime.now().microsecondsSinceEpoch;
    while (widgets.any((item) => item.id == '$type-$stamp')) {
      stamp++;
    }
    _draft!.add(DesktopWidgetConfig(
            id: '$type-$stamp',
            type: type,
            span: type == 'summary'
                ? 12
                : type == 'order-workbench'
                    ? 8
                    : 4)
        .withSettings(rect: rect));
    notifyListeners();
    return _draft!.last.id;
  }

  void togglePositionLock(String id) {
    if (!editing || saving) return;
    final i = _draft!.indexWhere((c) => c.id == id);
    if (i < 0) return;
    remember();
    _draft![i] = _draft![i].withSettings(locked: !_draft![i].positionLocked);
    notifyListeners();
  }

  bool configure(String id,
      {required String title, required String period, bool wide = false}) {
    if (!editing || saving) return false;
    final i = _draft!.indexWhere((c) => c.id == id);
    if (i < 0) return false;
    final c = _draft![i], r = geometry(c);
    final rect = c.positionLocked || !wide
        ? r
        : DesktopGeometry.clamp(
            Rect.fromLTWH(r.left, r.top, r.width + 120, r.height), c.type,
            canvasWidth: canvasWidth);
    if (rect != r &&
        widgets.any(
            (o) => o.id != id && DesktopGeometry.overlaps(rect, geometry(o)))) {
      return false;
    }
    remember();
    _draft![i] =
        c.withSettings(rect: rect, title: title.trim(), period: period);
    notifyListeners();
    return true;
  }

  Future<void> _persist(Map<DesktopPreset, List<DesktopWidgetConfig>> layouts,
      DesktopPreset preset) async {
    if (saving) throw StateError('布局正在保存');
    _saving = true;
    notifyListeners();
    try {
      if (_legacySource != null) {
        await store.write('workspace-v1', _legacySource!);
      }
      final document = {
        ..._extraDocument,
        'schemaVersion': 2,
        'canvasWidths': {
          for (final e in _designWidths.entries) e.key.name: e.value
        },
        'preset': preset.name,
        'layouts': {
          for (final entry in layouts.entries)
            entry.key.name: entry.value
                .asMap()
                .entries
                .map((e) => e.value
                    .withSettings(
                        rect: e.value.rect ??
                            DesktopGeometry.initial(e.value.type, e.key))
                    .toJson())
                .toList()
        },
      };
      if (persistDocument != null) {
        await persistDocument!(document);
      } else {
        await store.write('workspace', jsonEncode(document));
      }
      _layouts
        ..clear()
        ..addAll({
          for (final entry in layouts.entries)
            entry.key: List.unmodifiable(entry.value.asMap().entries.map((e) =>
                e.value.withSettings(
                    rect: e.value.rect ??
                        DesktopGeometry.initial(e.value.type, e.key))))
        });
      _preset = preset;
      _draft = null;
      _locked = false;
      _legacySource = null;
      _history.clear();
      _future.clear();
      warning = null;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<void> save() async {
    if (!editing || locked) return;
    await _persist({..._layouts, _preset: List.of(_draft!)}, _preset);
  }

  Future<void> choosePreset(DesktopPreset preset) async {
    if (editing || locked) return;
    await _persist({
      ..._layouts,
      _preset: widgets,
      preset: _layouts[preset] ?? defaults(preset)
    }, preset);
  }

  /// UI must explicitly confirm; resetting never resets theme or database.
  Future<void> reset({required bool confirmed}) async {
    if (!confirmed) return;
    await _persist({..._layouts, _preset: defaults(_preset)}, _preset);
  }
}
