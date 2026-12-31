import 'desktop_select.dart';
import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'dart:async';
import 'dart:convert';
import 'desktop_preferences.dart';
import 'desktop_stocktake.dart';
import 'inventory_export.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/shared/platform/file_export.dart';
import 'package:flutter/gestures.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stock_dao.dart';
import 'desktop_dates.dart';
import 'desktop_single_date.dart';
import 'desktop_workspaces.dart';

/// Compact desktop selection with explicit semantics and no checkmark glyph.
class InventoryFacet extends StatefulWidget {
  const InventoryFacet(
      {super.key,
      required this.label,
      required this.selected,
      required this.onSelected,
      this.listOption = false});
  final Widget label;
  final bool selected, listOption;
  final ValueChanged<bool> onSelected;
  @override
  State<InventoryFacet> createState() => _InventoryFacetState();
}

class _InventoryFacetState extends State<InventoryFacet> {
  bool _hover = false, _focus = false, _pressed = false;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = widget.selected ? colors.onPrimary : colors.onSurface;
    final background = widget.selected
        ? colors.primary
        : _hover || _pressed
            ? colors.surfaceContainerHighest
            : colors.surfaceContainerLow;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 140);
    return Semantics(
        button: true,
        selected: widget.selected,
        child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            constraints: BoxConstraints(minHeight: widget.listOption ? 32 : 26),
            decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                    width: 1,
                    color: _focus
                        ? widget.selected
                            ? colors.onSurface
                            : colors.primary
                        : widget.selected
                            ? colors.primary
                            : colors.outlineVariant),
                boxShadow: widget.selected && !_pressed
                    ? [
                        BoxShadow(
                            color: colors.shadow.withValues(alpha: .10),
                            offset: const Offset(0, 2),
                            blurRadius: 4)
                      ]
                    : const []),
            child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                    borderRadius: BorderRadius.circular(7),
                    mouseCursor: SystemMouseCursors.click,
                    onHover: (v) => setState(() => _hover = v),
                    onFocusChange: (v) => setState(() => _focus = v),
                    onTapDown: (_) => setState(() => _pressed = true),
                    onTapUp: (_) => setState(() => _pressed = false),
                    onTapCancel: () => setState(() => _pressed = false),
                    onTap: () => widget.onSelected(!widget.selected),
                    child: Padding(
                        padding: EdgeInsets.symmetric(
                            horizontal: widget.listOption ? 12 : 10,
                            vertical: widget.listOption ? 9 : 3),
                        child: DefaultTextStyle.merge(
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: widget.selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: foreground),
                            child: widget.listOption
                                ? Row(children: [
                                    Expanded(child: widget.label),
                                    if (widget.selected)
                                      Padding(
                                          padding:
                                              const EdgeInsets.only(left: 8),
                                          child: Text('已选',
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  color: foreground)))
                                  ])
                                : widget.label))))));
  }
}

enum _InventoryColumn {
  code('产品码', 104),
  name('品名', 160),
  batch('批号', 150),
  date('失效日期', 130),
  received('入库日期', 140),
  initial('入库数（箱）', 120, number: true),
  total('实物件', 96, number: true),
  physical('实物箱', 96, number: true),
  boards('整板', 88, number: true),
  loose('零散箱', 96, number: true),
  reserved('占用箱', 96, number: true),
  frozen('冻结箱', 96, number: true),
  available('可用箱', 96, number: true),
  location('库位', 130),
  piecesPerBox('每箱件数', 112, number: true),
  boxesPerBoard('每板箱数', 112, number: true),
  remark('备注', 180);

  const _InventoryColumn(this.label, this.width, {this.number = false});
  final String label;
  final double width;
  final bool number;
}

class DesktopInventory extends StatefulWidget {
  const DesktopInventory(
      {super.key,
      required this.database,
      this.task,
      this.onOpenOrders,
      this.onEditBase,
      this.onExport,
      this.layoutStore});
  final Future<void> Function(List<int> bytes, String name)? onExport;
  final DesktopPreferenceStore? layoutStore;
  final AppDatabase database;
  final DesktopTaskContext? task;
  final ValueChanged<int>? onOpenOrders, onEditBase;
  @override
  State<DesktopInventory> createState() => _DesktopInventoryState();
}

class _DesktopInventoryState extends State<DesktopInventory> {
  late final DesktopPreferenceStore _layoutStore =
      widget.layoutStore ?? FileDesktopPreferenceStore();
  bool _layoutLoaded = false;
  String? _layoutJson;
  Future<void> _layoutWrites = Future.value();
  Map<String, Object> _layoutDocument() => {
        'columns': _columns.map((c) => c.name).toList(),
        'collapsed': _collapsed.map((c) => c.name).toList(),
        'widths': {for (final e in _columnWidths.entries) e.key.name: e.value},
        'expandedDays': _expandedDays.toList(),
        'initialPieces': _initialPieces,
      };
  Future<void> _restoreLayout() async {
    try {
      final text = await _layoutStore.read('inventory_layout');
      if (!mounted) return;
      if (text != null) {
        final data = jsonDecode(text) as Map<String, dynamic>;
        final names = (data['columns'] as List?) ?? [];
        final columns = names
            .map((name) => _InventoryColumn.values
                .where((c) => c.name == name)
                .firstOrNull)
            .whereType<_InventoryColumn>()
            .toSet()
            .toList();
        _columns
          ..clear()
          ..addAll(columns)
          ..addAll(_InventoryColumn.values.where((c) => !columns.contains(c)));
        _collapsed.addAll(_InventoryColumn.values.where(
            (c) => ((data['collapsed'] as List?) ?? []).contains(c.name)));
        final widths = (data['widths'] as Map?) ?? {};
        for (final c in _InventoryColumn.values) {
          final width = widths[c.name];
          if (width is num && width.isFinite && width >= 64) {
            _columnWidths[c] = width.toDouble();
          }
        }
        _expandedDays.addAll(
            ((data['expandedDays'] as List?) ?? []).whereType<String>());
        _initialPieces = data['initialPieces'] == true;
      }
      _layoutJson = jsonEncode(_layoutDocument());
    } catch (_) {
      if (mounted) _error = '库存布局读取失败，已使用默认布局';
    }
    if (mounted) {
      _layoutLoaded = true;
      super.setState(() {});
    }
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (!_layoutLoaded) return;
    final json = jsonEncode(_layoutDocument());
    if (json == _layoutJson) return;
    _layoutJson = json;
    _layoutWrites = _layoutWrites
        .then((_) => _layoutStore.write('inventory_layout', json))
        .catchError((Object e) {
      _layoutJson = null;
      if (mounted) super.setState(() => _error = '库存布局保存失败，请重试');
    });
  }

  late Future<List<InventoryDetailRow>> _rows;
  final _search = TextEditingController();
  String _query = '', _filter = '有库存';
  int? _selected;
  String? _productCode;
  DateTimeRange? _range;
  String? _error;
  bool _saving = false, _exporting = false, _initialPieces = false;
  final _collapsed = <_InventoryColumn>{};
  OverlayEntry? _columnMenuEntry;
  Rect? _columnMenuBounds;
  Offset? _columnMenuAnchor;
  final _filterKeys = <_InventoryColumn, GlobalKey>{};
  void _closeColumnMenu() {
    _columnMenuEntry?.remove();
    _columnMenuEntry = null;
    _columnMenuBounds = null;
  }

  void _outsideColumnMenu(PointerEvent event) {
    if (event is PointerDownEvent &&
        _columnMenuEntry != null &&
        event.position != _columnMenuAnchor &&
        !(_columnMenuBounds?.contains(event.position) ?? false)) {
      _closeColumnMenu();
    }
  }

  final _movementFutures = <int, Future<List<(StockMovement, Order?)>>>{};
  bool _columnMenuKey(KeyEvent event) {
    if (_columnMenuEntry != null &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _closeColumnMenu();
      return true;
    }
    return false;
  }

  final _dayControllers = <String, ExpansibleController>{};
  final _expandedDays = <String>{};
  String _label(_InventoryColumn column) => column == _InventoryColumn.initial
      ? '入库数（${_initialPieces ? "件" : "箱"}）'
      : column.label;
  void _setUnit(bool pieces) => setState(() {
        _initialPieces = pieces;
        _fittedWidths.remove(_InventoryColumn.initial);
        _columnFilters.remove(_InventoryColumn.initial);
      });
  Future<void> _exportRows(List<InventoryDetailRow> rows) async {
    setState(() => _exporting = true);
    Directory? temporary;
    try {
      final columns = _columns.where((c) => !_collapsed.contains(c)).toList();
      final bytes = inventoryWorkbook(
          columns.map(_label).toList(),
          rows
              .map((r) => columns
                  .map((c) => c.number &&
                          !(c == _InventoryColumn.loose &&
                              (r.batch.boxesPerLayer) != null)
                      ? _value(r, c) ?? ''
                      : _display(r, c))
                  .toList())
              .toList(),
          columnWidths: columns
              .map((c) => _columnWidths[c] ?? _fittedWidths[c] ?? c.width)
              .toList());
      final name = '库存明细-${desktopDate(DateTime.now())}.xlsx';
      if (widget.onExport != null) {
        await widget.onExport!(bytes, name);
      } else {
        temporary = await Directory.systemTemp.createTemp('inventory-export-');
        final file = File('${temporary.path}/$name');
        await file.writeAsBytes(bytes, flush: true);
        final saved =
            await exportAppFile(file.path, fileName: name, title: '导出库存表格');
        if (!saved) return;
      }
      if (mounted) {
        DesktopNotice.of(context)
            .showSnackBar(const SnackBar(content: Text('库存表格已导出')));
      }
    } catch (_) {
      if (mounted) {
        DesktopNotice.of(context)
            .showSnackBar(const SnackBar(content: Text('导出失败，请重试')));
      }
    } finally {
      if (temporary != null) await temporary.delete(recursive: true);
      if (mounted) setState(() => _exporting = false);
    }
  }

  final _horizontal = ScrollController();
  final _columnFilters = <_InventoryColumn, Set<String>>{};
  _InventoryColumn? _sort;
  bool _ascending = true;
  int? _receivedYear;
  bool _unknownReceived = false;
  final _columns = List<_InventoryColumn>.of(_InventoryColumn.values);
  final _columnWidths = <_InventoryColumn, double>{};
  List<InventoryDetailRow>? _fitRows;
  TextScaler? _fitScaler;
  TextStyle? _fitTextStyle;
  final _fittedWidths = <_InventoryColumn, double>{};
  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_outsideColumnMenu);
    HardwareKeyboard.instance.addHandler(_columnMenuKey);
    _horizontal.addListener(_closeColumnMenu);
    _range = widget.task?.inventoryRange;
    _filter = widget.task?.inventoryStockFilter ?? '有库存';
    _query = widget.task?.inventoryQuery ?? '';
    _productCode = widget.task?.inventoryProductCode;
    _search.text = _query;
    _selected =
        widget.task?.linkedBatchId ?? widget.task?.inventorySelectedBatch;
    _load();
    unawaited(_restoreLayout());
  }

  bool get _historical =>
      _range != null &&
      desktopDay(_range!.end).isBefore(desktopDay(DateTime.now()));
  void _changeDate(DateTime? date) => setState(() {
        final day = date == null ? null : desktopDay(date);
        _range = day == null ? null : DateTimeRange(start: day, end: day);
        _selected = null;
        _freezeDraft = null;
        widget.task?.inventorySelectedBatch = null;
        widget.task?.inventoryRange = _range;
        _load();
      });
  void _load() {
    _movementFutures.clear();
    _rows = StockDao(widget.database).inventoryDetailRows(
        snapshotAt: _range == null
            ? null
            : DateTime(_range!.end.year, _range!.end.month, _range!.end.day + 1)
                .subtract(const Duration(seconds: 1)));
  }

  @override
  void didUpdateWidget(DesktopInventory old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database) _load();
  }

  @override
  void dispose() {
    _closeColumnMenu();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_outsideColumnMenu);
    HardwareKeyboard.instance.removeHandler(_columnMenuKey);
    _horizontal.dispose();
    _search.dispose();
    super.dispose();
  }

  Object? _value(InventoryDetailRow r, _InventoryColumn column) =>
      switch (column) {
        _InventoryColumn.code => r.product.code,
        _InventoryColumn.name => r.product.name,
        _InventoryColumn.batch => r.batch.actualBatch,
        _InventoryColumn.date => _dateKey(r.batch.dateBatch),
        _InventoryColumn.received => r.batch.receivedAt?.millisecondsSinceEpoch,
        _InventoryColumn.total => r.totalPieces,
        _InventoryColumn.initial =>
          r.batch.initialBoxes * (_initialPieces ? r.product.piecesPerBox : 1),
        _InventoryColumn.physical => r.currentBoxes,
        _InventoryColumn.piecesPerBox => r.product.piecesPerBox,
        _InventoryColumn.boxesPerBoard => r.batch.boxesPerBoard,
        _InventoryColumn.boards => r.batch.boxesPerBoard > 0
            ? r.currentBoxes ~/ r.batch.boxesPerBoard
            : null,
        _InventoryColumn.loose => r.batch.boxesPerBoard > 0
            ? r.currentBoxes % r.batch.boxesPerBoard
            : null,
        _InventoryColumn.reserved => _historical ? null : r.reservedBoxes,
        _InventoryColumn.frozen => _historical ? null : r.frozenBoxes,
        _InventoryColumn.available => _historical ? null : r.availableBoxes,
        _InventoryColumn.location => r.batch.location?.trim() ?? '',
        _InventoryColumn.remark => r.batch.remark?.trim() ?? '',
      };

  int? _dateKey(String text) {
    final numbers = text.split(RegExp(r'[./-]')).map(int.tryParse).toList();
    int? year, month, day;
    if (numbers.length == 3 && numbers.every((n) => n != null)) {
      year = numbers[0];
      month = numbers[1];
      day = numbers[2];
    } else if (RegExp(r'^\d{6}$').hasMatch(text)) {
      year = 2000 + int.parse(text.substring(0, 2));
      month = int.parse(text.substring(2, 4));
      day = int.parse(text.substring(4));
    }
    if (year == null || month == null || day == null) return null;
    final date = DateTime(year, month, day);
    return date.year == year && date.month == month && date.day == day
        ? year * 10000 + month * 100 + day
        : null;
  }

  String _display(InventoryDetailRow r, _InventoryColumn column) {
    if (column == _InventoryColumn.date) return r.batch.dateBatch;
    if (column == _InventoryColumn.received) {
      return r.batch.receivedAt == null
          ? '—'
          : desktopDate(r.batch.receivedAt!);
    }
    final value = _value(r, column);
    if (column == _InventoryColumn.boards) {
      return value == null ? '—' : '$value板';
    }
    if (column == _InventoryColumn.loose) {
      return value == null
          ? '—'
          : BoardCalculator.formatLoose(
              boxes: value as int, boxesPerLayer: r.batch.boxesPerLayer);
    }
    return value == null || value == '' ? '—' : value.toString();
  }

  void _sortBy(_InventoryColumn column) => setState(() {
        if (_sort != column) {
          _sort = column;
          _ascending = true;
        } else if (_ascending) {
          _ascending = false;
        } else {
          _sort = null;
          _ascending = true;
        }
      });

  void _moveColumn(_InventoryColumn from, _InventoryColumn before) =>
      setState(() {
        if (from == before) return;
        final forward = _columns.indexOf(from) < _columns.indexOf(before);
        _columns.remove(from);
        _columns.insert(_columns.indexOf(before) + (forward ? 1 : 0), from);
      });

  void _resetLayout() => setState(() {
        _columns
          ..clear()
          ..addAll(_InventoryColumn.values);
        _columnWidths.clear();
        _collapsed.clear();
        if (_horizontal.hasClients) _horizontal.jumpTo(0);
      });

  void _columnMenu(
      _InventoryColumn column, List<InventoryDetailRow> all, Offset position) {
    _closeColumnMenu();
    final overlay = Overlay.of(context);
    final box = overlay.context.findRenderObject()! as RenderBox;
    final origin = box.globalToLocal(position);
    const width = 210.0;
    final left = origin.dx
        .clamp(8.0, (box.size.width - width - 8).clamp(8.0, double.infinity))
        .toDouble();
    final maxHeight = (box.size.height - 16).clamp(100.0, 360.0).toDouble();
    final top = (origin.dy + 6)
        .clamp(
            8.0, (box.size.height - maxHeight - 8).clamp(8.0, double.infinity))
        .toDouble();
    _columnMenuAnchor = position;
    _columnMenuBounds = (Offset(left, top) & Size(width, maxHeight))
        .shift(box.localToGlobal(Offset.zero));
    final index = _columns.indexOf(column);
    _columnMenuEntry = OverlayEntry(builder: (ctx) {
      final colors = Theme.of(ctx).colorScheme;
      Widget action(String text, VoidCallback? run) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          child: InkWell(
              borderRadius: BorderRadius.circular(7),
              onTap: run == null
                  ? null
                  : () {
                      _closeColumnMenu();
                      run();
                    },
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  child: Text(text,
                      style: TextStyle(
                          fontSize: 13,
                          color: run == null
                              ? colors.onSurface.withValues(alpha: .38)
                              : colors.onSurface)))));
      return Positioned(
          left: left,
          top: top,
          width: width,
          child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  _closeColumnMenu();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Material(
                  key: const ValueKey('inventory-context-menu'),
                  elevation: 8,
                  color: colors.surfaceContainerLow,
                  shadowColor: colors.shadow.withValues(alpha: .18),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: colors.outlineVariant)),
                  clipBehavior: Clip.antiAlias,
                  child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxHeight),
                      child: SingleChildScrollView(
                          child: FocusTraversalGroup(
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                            Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 12, 16, 8),
                                child: Text('${_label(column)} · 列操作',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: colors.primary))),
                            action('折叠此列',
                                () => setState(() => _collapsed.add(column))),
                            action('筛选此列', () => _filterColumn(column, all)),
                            Divider(height: 12, color: colors.outlineVariant),
                            action(
                                '左移此列',
                                index > 0
                                    ? () =>
                                        _moveColumn(column, _columns[index - 1])
                                    : null),
                            action(
                                '右移此列',
                                index + 1 < _columns.length
                                    ? () => setState(() {
                                          _columns.remove(column);
                                          _columns.insert(index + 1, column);
                                        })
                                    : null),
                            action(
                                '恢复此列宽度',
                                () => setState(
                                    () => _columnWidths.remove(column))),
                            const SizedBox(height: 6)
                          ])))))));
    });
    overlay.insert(_columnMenuEntry!);
  }

  Widget _columnHeader(_InventoryColumn column, List<InventoryDetailRow> all,
      double width, double scale) {
    final colors = Theme.of(context).colorScheme;
    if (_collapsed.contains(column)) {
      return SizedBox(
          key: ValueKey('inventory-header-${column.name}'), width: 28);
    }
    final header = DragTarget<_InventoryColumn>(
        onWillAcceptWithDetails: (d) => d.data != column,
        onAcceptWithDetails: (d) => _moveColumn(d.data, column),
        builder: (ctx, candidates, rejected) => Container(
            key: ValueKey('inventory-header-${column.name}'),
            width: width,
            color: candidates.isEmpty ? null : colors.primaryContainer,
            child: Stack(children: [
              Positioned.fill(
                  right: 6,
                  child: Center(
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                    LongPressDraggable<_InventoryColumn>(
                        data: column,
                        feedback: Material(
                            elevation: 4,
                            color: colors.primaryContainer,
                            child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Text(_label(column)))),
                        child: GestureDetector(
                            child: Semantics(
                                label: column == _InventoryColumn.initial
                                    ? '${_label(column)}：右键直接切换箱或件，点击排序，长按换位'
                                    : '${column.label}：点击排序，长按换位，右键列操作',
                                child: InkWell(
                                    key: ValueKey(
                                        'inventory-sort-${column.name}'),
                                    onTap: () => _sortBy(column),
                                    child: SizedBox(
                                        height: 32,
                                        child: Center(
                                            child: Text(_label(column),
                                                maxLines: 1,
                                                softWrap: false,
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                    fontSize: 14,
                                                    fontWeight:
                                                        FontWeight.w600)))))))),
                    const SizedBox(width: 2),
                    Container(
                        key: _filterKeys.putIfAbsent(column, GlobalKey.new),
                        child: IconButton(
                            key: ValueKey('inventory-filter-${column.name}'),
                            tooltip: '筛选${column.label}',
                            style: IconButton.styleFrom(
                                tapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap),
                            constraints: const BoxConstraints.tightFor(
                                width: 20, height: 32),
                            padding: EdgeInsets.zero,
                            onPressed: () => _filterColumn(column, all),
                            icon: Icon(
                                _columnFilters.containsKey(column)
                                    ? Icons.filter_alt
                                    : Icons.filter_alt_outlined,
                                size: 14,
                                color: _columnFilters.containsKey(column)
                                    ? colors.primary
                                    : null))),
                    if (_sort == column)
                      Icon(
                          _ascending
                              ? Icons.arrow_upward
                              : Icons.arrow_downward,
                          size: 14),
                  ]))),
              Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 6,
                  child: MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: GestureDetector(
                          key: ValueKey('inventory-resize-${column.name}'),
                          behavior: HitTestBehavior.opaque,
                          dragStartBehavior: DragStartBehavior.down,
                          onDoubleTap: () =>
                              setState(() => _columnWidths.remove(column)),
                          onHorizontalDragUpdate: (d) => setState(() {
                                final next =
                                    (_columnWidths[column] ?? width / scale) +
                                        d.delta.dx / scale;
                                _columnWidths[column] = next < 64 ? 64 : next;
                              }),
                          child: Tooltip(
                              message: '拖动调整${column.label}列宽；双击恢复',
                              child: Center(
                                  child: Container(
                                      width: 1,
                                      color: colors.outlineVariant))))))
            ])));
    return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (event.buttons & kSecondaryMouseButton == 0) return;
          final filterBox = _filterKeys[column]
              ?.currentContext
              ?.findRenderObject() as RenderBox?;
          final onFilter = filterBox != null &&
              (filterBox.localToGlobal(Offset.zero) & filterBox.size)
                  .contains(event.position);
          if (column == _InventoryColumn.initial && !onFilter) {
            _closeColumnMenu();
            _setUnit(!_initialPieces);
          } else {
            _columnMenu(column, all, event.position);
          }
        },
        child: header);
  }

  int _compare(InventoryDetailRow a, InventoryDetailRow b) {
    final av = _value(a, _sort!), bv = _value(b, _sort!);
    if (av == null || bv == null) {
      if (av != bv) return av == null ? 1 : -1;
    } else {
      final result = av is int && bv is int
          ? av.compareTo(bv)
          : av.toString().compareTo(bv.toString());
      if (result != 0) return _ascending ? result : -result;
    }
    return a.batch.id.compareTo(b.batch.id);
  }

  Future<void> _filterColumn(
      _InventoryColumn column, List<InventoryDetailRow> all) async {
    final values = all.map((r) => _display(r, column)).toSet().toList()..sort();
    final chosen = Set<String>.of(_columnFilters[column] ?? values.toSet());
    var query = '';
    final result = await showDialog<Set<String>>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                  title: Text('筛选：${column.label}'),
                  content: SizedBox(
                      width: 320,
                      height: 340,
                      child: Column(children: [
                        TextField(
                            key: const ValueKey('inventory-filter-search'),
                            decoration: const InputDecoration(
                                hintText: '搜索筛选值',
                                prefixIcon: Icon(Icons.search)),
                            onChanged: (v) => update(() => query = v)),
                        Wrap(spacing: 8, children: [
                          TextButton(
                              onPressed: () =>
                                  update(() => chosen.addAll(values)),
                              child: const Text('全选')),
                          TextButton(
                              onPressed: () => update(chosen.clear),
                              child: const Text('清空选择')),
                        ]),
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(children: [
                              Expanded(
                                  child: Text(
                                      '已选 ${chosen.length} / ${values.length}',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600))),
                              const Text('点击保留 / 排除',
                                  style: TextStyle(fontSize: 12)),
                            ])),
                        Expanded(
                            child: ListView(children: [
                          for (final value in values.where((v) => v
                              .toLowerCase()
                              .contains(query.trim().toLowerCase())))
                            Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: InventoryFacet(
                                    key: ValueKey(
                                        'inventory-filter-option-$value'),
                                    listOption: true,
                                    label: Text(value),
                                    selected: chosen.contains(value),
                                    onSelected: (checked) => update(() {
                                          if (checked) {
                                            chosen.add(value);
                                          } else {
                                            chosen.remove(value);
                                          }
                                        }))),
                        ])),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, chosen),
                        child: const Text('应用'))
                  ],
                )));
    if (!mounted || result == null) return;
    setState(() {
      if (result.containsAll(values)) {
        _columnFilters.remove(column);
      } else {
        _columnFilters[column] = result;
      }
    });
  }

  Widget _table(List<InventoryDetailRow> rows, List<InventoryDetailRow> all,
      AsyncSnapshot<List<InventoryDetailRow>> snapshot) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final scaler = MediaQuery.textScalerOf(context);
    final painter =
        TextPainter(textDirection: TextDirection.ltr, textScaler: scaler);
    final measured = <(String, bool, bool), double>{};
    double measure(String text, {bool header = false, bool identity = false}) {
      return measured.putIfAbsent((text, header, identity), () {
        painter.text = TextSpan(
            text: text,
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                fontSize: header ? 14 : 16,
                fontWeight: FontWeight.w600,
                fontFamily: identity
                    ? 'Consolas'
                    : Theme.of(context).textTheme.bodyMedium?.fontFamily));
        painter.layout();
        return painter.width;
      });
    }

    final widths = <_InventoryColumn, double>{};
    final fitRows = snapshot.data ?? all;
    final style = Theme.of(context).textTheme.bodyMedium;
    final refit = !identical(_fitRows, fitRows) ||
        _fitScaler != scaler ||
        _fitTextStyle != style;
    // Size every column from its header and full inventory values, not a fixed
    // flex share or the current filtered row. Keep manual widths authoritative.
    for (final column in _columns) {
      if (_collapsed.contains(column)) {
        widths[column] = 28;
        continue;
      }
      final headerWidth = measure(_label(column), header: true) + 50;
      if (refit || !_fittedWidths.containsKey(column)) {
        var contentWidth = 0.0;
        for (final r in fitRows) {
          final valueWidth = measure(_display(r, column),
              identity: column == _InventoryColumn.batch);
          if (valueWidth > contentWidth) contentWidth = valueWidth;
        }
        final limit = switch (column) {
          _InventoryColumn.name => 240 * scale,
          _InventoryColumn.remark => 260 * scale,
          _InventoryColumn.location => 180 * scale,
          _ => double.infinity,
        };
        _fittedWidths[column] = (contentWidth + 20)
            .clamp(headerWidth, limit < headerWidth ? headerWidth : limit)
            .toDouble();
      }
      var preferred = _fittedWidths[column]!;
      if (_columnWidths.containsKey(column)) {
        preferred = (_columnWidths[column]! * scale)
            .clamp(headerWidth, double.infinity)
            .toDouble();
      }
      widths[column] = preferred.ceilToDouble();
    }
    _fitRows = fitRows;
    _fitScaler = scaler;
    _fitTextStyle = style;
    painter.dispose();
    return Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(builder: (ctx, bounds) {
          final minimum = widths.values.fold<double>(0, (a, b) => a + b);
          final width = bounds.maxWidth > minimum ? bounds.maxWidth : minimum;
          final actual = widths;
          Widget cell(_InventoryColumn column, InventoryDetailRow r) {
            final isCode = column == _InventoryColumn.code;
            final isTotal = column == _InventoryColumn.total;
            Widget content = column == _InventoryColumn.batch
                ? DefaultTextStyle.merge(
                    textAlign: TextAlign.center,
                    child: BatchCodeText(
                        database: widget.database,
                        productCode: r.product.code,
                        dateBatch: r.batch.dateBatch,
                        batch: r.batch.actualBatch))
                : Text(_display(r, column),
                    textAlign: TextAlign.center,
                    maxLines: column == _InventoryColumn.name ||
                            column == _InventoryColumn.remark
                        ? 2
                        : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: isTotal || column == _InventoryColumn.available
                            ? colors.primary
                            : null,
                        fontWeight: isTotal ||
                                isCode ||
                                column == _InventoryColumn.date
                            ? FontWeight.w600
                            : null));
            if (isCode) {
              final name = r.product.name.trim();
              if (name.isNotEmpty && name != r.product.code) {
                content = Tooltip(message: name, child: content);
              }
            }
            return Container(
                key: ValueKey('inventory-cell-${column.name}-${r.batch.id}'),
                width: actual[column],
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: content);
          }
          return Scrollbar(
              controller: _horizontal,
              thumbVisibility: true,
              notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
              child: SingleChildScrollView(
                  key: const ValueKey('inventory-table-scroll'),
                  controller: _horizontal,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                      width: width,
                      height: bounds.maxHeight,
                      child: Column(children: [
                        if (_collapsed.isNotEmpty)
                          SizedBox(
                              key: const ValueKey('inventory-restore-rail'),
                              height: 24,
                              child: Row(children: [
                                for (final column in _columns)
                                  SizedBox(
                                      width: actual[column],
                                      child: _collapsed.contains(column)
                                          ? IconButton(
                                              key: ValueKey(
                                                  'inventory-expand-${column.name}'),
                                              tooltip: '展开${_label(column)}',
                                              padding: EdgeInsets.zero,
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                      width: 28, height: 24),
                                              style: IconButton.styleFrom(
                                                  tapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap),
                                              onPressed: () => setState(() =>
                                                  _collapsed.remove(column)),
                                              icon: const Icon(
                                                  Icons.chevron_right,
                                                  size: 16))
                                          : null)
                              ])),
                        Container(
                            height: 58 * scale,
                            color: colors.surfaceContainerLow,
                            child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (final column in _columns)
                                    _columnHeader(
                                        column, all, actual[column]!, scale),
                                ])),
                        Expanded(
                            child: snapshot.hasError
                                ? Center(
                                    child: TextButton(
                                        onPressed: () => setState(_load),
                                        child: const Text('库存读取失败，重试')))
                                : !snapshot.hasData
                                    ? const Center(
                                        child: CircularProgressIndicator())
                                    : rows.isEmpty
                                        ? const Center(child: Text('没有符合条件的库存'))
                                        : ListView.builder(
                                            key: const ValueKey(
                                                'desktop-inventory-rows'),
                                            primary: false,
                                            itemExtent: 64 * scale,
                                            itemCount: rows.length,
                                            itemBuilder: (ctx, i) {
                                              final r = rows[i];
                                              return Material(
                                                  color: r.batch.id == _selected
                                                      ? colors.primaryContainer
                                                      : i.isOdd
                                                          ? colors
                                                              .surfaceContainerLow
                                                          : colors.surface,
                                                  child: InkWell(
                                                      key: ValueKey(
                                                          'desktop-inventory-${r.batch.id}'),
                                                      onTap: () => setState(() {
                                                            _selected =
                                                                r.batch.id;
                                                            _freezeDraft = null;
                                                            _error = null;
                                                            widget.task
                                                                    ?.inventorySelectedBatch =
                                                                r.batch.id;
                                                          }),
                                                      child: DecoratedBox(
                                                          decoration: BoxDecoration(
                                                              border: Border(
                                                                  bottom: BorderSide(
                                                                      color: colors
                                                                          .outlineVariant
                                                                          .withValues(
                                                                              alpha:
                                                                                  .35)))),
                                                          child: Row(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment
                                                                      .stretch,
                                                              children: [
                                                                for (final column
                                                                    in _columns)
                                                                  if (_collapsed
                                                                      .contains(
                                                                          column))
                                                                    const SizedBox(
                                                                        width:
                                                                            28)
                                                                  else
                                                                    cell(column, r),
                                                              ]))));
                                            })),
                      ]))));
        }));
  }

  Widget _context(InventoryDetailRow r) => Card(
      key: const ValueKey('desktop-inventory-context'),
      margin: EdgeInsets.zero,
      child: SingleChildScrollView(
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      const Icon(Icons.inventory_2_outlined, size: 20),
                      const SizedBox(width: 8),
                      const Expanded(
                          child: Text('批次操作',
                              style: TextStyle(fontWeight: FontWeight.w600))),
                      IconButton(
                          tooltip: '关闭批号详情',
                          onPressed: () => setState(() => _selected = null),
                          icon: const Icon(Icons.close, size: 18))
                    ]),
                    LocationPhotoPreview(
                        key: ValueKey('inventory-photo-preview-${r.batch.id}'),
                        images: decodeLocationPhotos(r.batch.locationImages)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      OutlinedButton.icon(
                          key: ValueKey(
                              'inventory-related-orders-${r.batch.id}'),
                          onPressed: widget.onOpenOrders == null
                              ? null
                              : () => widget.onOpenOrders!(r.batch.id),
                          icon:
                              const Icon(Icons.receipt_long_outlined, size: 18),
                          label: const Text('关联订单')),
                      if (widget.onEditBase != null)
                        OutlinedButton.icon(
                            key: ValueKey('inventory-edit-batch-${r.batch.id}'),
                            onPressed: () => widget.onEditBase!(r.batch.id),
                            icon: const Icon(Icons.edit_note_outlined),
                            label: const Text('编辑资料')),
                    ]),
                    const SizedBox(height: 8),
                    TextFormField(
                        enabled: !_historical,
                        key: ValueKey('freeze-${r.batch.id}-${r.frozenBoxes}'),
                        initialValue: _freezeDraft ?? r.frozenBoxes.toString(),
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                            labelText: '冻结箱数', errorText: _error),
                        onFieldSubmitted: (v) => _freeze(r, v),
                        onChanged: (v) => _freezeDraft = v),
                    Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                            onPressed: _saving || _historical
                                ? null
                                : () => _freeze(r,
                                    _freezeDraft ?? r.frozenBoxes.toString()),
                            child: Text(_saving ? '保存中…' : '保存冻结'))),
                    const Divider(),
                    _movements(r.batch.id),
                  ]))));
  String? _freezeDraft;
  Future<void> _freeze(InventoryDetailRow r, String text) async {
    final value = int.tryParse(text);
    if (value == null || value < 0) {
      setState(() => _error = '请输入非负整数');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await StockDao(widget.database)
          .updateFrozenBoxes(batchId: r.batch.id, frozenBoxes: value);
      if (mounted) setState(_load);
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请检查输入后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _movementTitle(StockMovementType type) => switch (type) {
        StockMovementType.initial => '初始入库',
        StockMovementType.inAdjust => '调整入库',
        StockMovementType.orderOut => '订单出库',
        StockMovementType.transferOut => '调拨出库',
        StockMovementType.lossOut => '损耗出库'
      };
  Future<List<(StockMovement, Order?)>> _movementRows(int batchId) async {
    final movements =
        await (widget.database.select(widget.database.stockMovements)
              ..where((m) =>
                  m.batchId.equals(batchId) &
                  (_range == null
                      ? const Constant(true)
                      : m.movementDate.isSmallerThanValue(DateTime(
                          _range!.end.year,
                          _range!.end.month,
                          _range!.end.day + 1))))
              ..orderBy([(m) => OrderingTerm.desc(m.movementDate)]))
            .get();
    final ids = movements.map((m) => m.orderId).whereType<int>().toSet();
    final orders = ids.isEmpty
        ? <Order>[]
        : await (widget.database.select(widget.database.orders)
              ..where((o) => o.id.isIn(ids)))
            .get();
    final byId = {for (final order in orders) order.id: order};
    return [for (final m in movements) (m, byId[m.orderId])];
  }

  ({int inbound, int outbound}) _movementTotals(
      List<(StockMovement, Order?)> rows) {
    var inbound = 0, outbound = 0;
    for (final (movement, _) in rows) {
      if (movement.type == StockMovementType.initial ||
          movement.type == StockMovementType.inAdjust) {
        inbound += movement.boxes;
      } else {
        outbound += movement.boxes;
      }
    }
    return (inbound: inbound, outbound: outbound);
  }

  Widget _movements(int batchId) => FutureBuilder<
          List<(StockMovement, Order?)>>(
      key: ValueKey(batchId),
      future:
          _movementFutures.putIfAbsent(batchId, () => _movementRows(batchId)),
      builder: (context, snapshot) {
        final groups = <String, List<(StockMovement, Order?)>>{};
        final rows = snapshot.data ?? const <(StockMovement, Order?)>[];
        final totals = _movementTotals(rows);
        for (final entry in rows) {
          (groups[desktopDate(entry.$1.movementDate)] ??= []).add(entry);
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    const Text('历史库存 / 订单流水',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    if (groups.isNotEmpty)
                      TextButton(
                          key: const ValueKey('inventory-history-toggle-all'),
                          style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8)),
                          onPressed: () {
                            final close = groups.keys.every(
                                (d) => _expandedDays.contains('$batchId/$d'));
                            for (final d in groups.keys) {
                              final controller = _dayControllers['$batchId/$d'];
                              if (close) {
                                controller?.collapse();
                              } else {
                                controller?.expand();
                              }
                            }
                          },
                          child: Text(groups.keys.every(
                                  (d) => _expandedDays.contains('$batchId/$d'))
                              ? '全部收起'
                              : '全部展开'))
                  ]),
              if (groups.isNotEmpty)
                DefaultTextStyle.merge(
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.primary),
                    child: Wrap(spacing: 16, runSpacing: 4, children: [
                      Text('累计出库 ${totals.outbound} 箱', softWrap: false),
                      if (totals.inbound != 0)
                        Text('累计入库 ${totals.inbound} 箱', softWrap: false),
                    ])),
              const SizedBox(height: 8),
              if (snapshot.hasError) const Text('流水读取失败'),
              if (snapshot.hasData && groups.isEmpty) const Text('暂无库存流水'),
              for (final group in groups.entries)
                Builder(builder: (context) {
                  final (:inbound, :outbound) = _movementTotals(group.value);
                  return ExpansionTile(
                      key: PageStorageKey('inventory-day-${group.key}'),
                      controller: _dayControllers.putIfAbsent(
                          '$batchId/${group.key}', ExpansibleController.new),
                      initiallyExpanded:
                          _expandedDays.contains('$batchId/${group.key}'),
                      onExpansionChanged: (value) => setState(() {
                            final key = '$batchId/${group.key}';
                            if (value) {
                              _expandedDays.add(key);
                            } else {
                              _expandedDays.remove(key);
                            }
                          }),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 8),
                      title: Text(group.key,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                      subtitle: Text(
                          [
                            '出库 $outbound 箱',
                            if (inbound != 0) '入库 $inbound 箱',
                            '${group.value.length} 笔'
                          ].join(' · '),
                          style: const TextStyle(fontSize: 12)),
                      children: [
                        for (final (movement, order) in group.value)
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                        child: Text(movement.type ==
                                                    StockMovementType
                                                        .orderOut &&
                                                order != null
                                            ? '${order.waybillNo} · ${order.merchantName}'
                                            : _movementTitle(movement.type))),
                                    const SizedBox(width: 8),
                                    Text('${movement.boxes} 箱',
                                        key: ValueKey(
                                            'inventory-movement-boxes-${movement.id}'),
                                        maxLines: 1,
                                        softWrap: false,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600)),
                                  ]))
                      ]);
                }),
            ]);
      });
  @override
  Widget build(BuildContext context) => FutureBuilder<List<InventoryDetailRow>>(
      future: _rows,
      builder: (context, s) {
        final all = s.data ?? <InventoryDetailRow>[];
        final baseRows = all
            .where(
                (r) => _productCode == null || r.product.code == _productCode)
            .where((r) => [
                  r.product.code,
                  r.product.name,
                  r.batch.actualBatch,
                  r.batch.dateBatch,
                  r.batch.location ?? '',
                  r.batch.remark ?? ''
                ].join(' ').contains(_query))
            .where((r) =>
                _filter == '全部' ||
                _filter == '有库存' && r.availableBoxes > 0 ||
                _filter == '无可用' && r.availableBoxes == 0 ||
                _filter == '冻结' && r.frozenBoxes > 0)
            .toList();
        final years = all
            .map((r) => r.batch.receivedAt?.year)
            .whereType<int>()
            .toSet()
            .toList()
          ..sort();
        Widget yearsPicker() => Wrap(spacing: 6, runSpacing: 4, children: [
              InventoryFacet(
                  key: const ValueKey('inventory-year-all'),
                  label: const Text('全部年份'),
                  selected: _receivedYear == null && !_unknownReceived,
                  onSelected: (_) => setState(() {
                        _receivedYear = null;
                        _unknownReceived = false;
                      })),
              for (final year in years)
                InventoryFacet(
                    key: ValueKey('inventory-year-$year'),
                    label: Text('$year'),
                    selected: _receivedYear == year,
                    onSelected: (_) => setState(() {
                          _receivedYear = year == _receivedYear ? null : year;
                          _unknownReceived = false;
                        })),
              if (all.any((r) => r.batch.receivedAt == null))
                InventoryFacet(
                    key: const ValueKey('inventory-year-unknown'),
                    label: const Text('历史记录'),
                    selected: _unknownReceived,
                    onSelected: (v) => setState(() {
                          _unknownReceived = v;
                          _receivedYear = null;
                        })),
            ]);
        final rows = baseRows
            .where((r) => _unknownReceived
                ? r.batch.receivedAt == null
                : _receivedYear == null ||
                    r.batch.receivedAt?.year == _receivedYear)
            .where((r) => _columnFilters.entries.every(
                (filter) => filter.value.contains(_display(r, filter.key))))
            .toList();
        if (_sort != null) rows.sort(_compare);
        if (s.hasData &&
            _selected != null &&
            !rows.any((r) => r.batch.id == _selected)) {
          _selected = null;
          _freezeDraft = null;
          _error = null;
          widget.task?.inventorySelectedBatch = null;
        }
        final selected = rows.where((r) => r.batch.id == _selected).firstOrNull;
        final products = {for (final r in all) r.product.code: r.product.name};
        final codes = products.keys.toList()..sort();
        void chooseProduct(String? code) => setState(() {
              _productCode = code == _productCode ? null : code;
              _selected = null;
              widget.task?.inventoryProductCode = _productCode;
              widget.task?.inventorySelectedBatch = null;
            });
        return LayoutBuilder(
            builder: (context, c) => Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: LayoutBuilder(builder: (context, bounds) {
                                const title = Text('库存明细',
                                    style: TextStyle(
                                        fontSize: 24,
                                        fontWeight: FontWeight.w700));
                                final search = TextField(
                                    key: const ValueKey(
                                        'desktop-inventory-search'),
                                    controller: _search,
                                    onChanged: (v) => setState(() {
                                          _query = v.trim();
                                          _selected = null;
                                          _freezeDraft = null;
                                          widget.task?.inventorySelectedBatch =
                                              null;
                                          widget.task?.inventoryQuery = _query;
                                        }),
                                    decoration: const InputDecoration(
                                        hintText: '产品码、品名、批号、日期、库位、备注',
                                        prefixIcon: Icon(Icons.search),
                                        isDense: true));
                                final states = SegmentedButton<String>(
                                    key: const ValueKey(
                                        'desktop-inventory-stock-filter'),
                                    showSelectedIcon: false,
                                    style: desktopFilterButtonStyle(context),
                                    segments: [
                                      for (final f in [
                                        '全部',
                                        '有库存',
                                        '无可用',
                                        '冻结'
                                      ])
                                        ButtonSegment(value: f, label: Text(f))
                                    ],
                                    selected: {_filter},
                                    onSelectionChanged: (v) => setState(() {
                                          _filter = v.first;
                                          _selected = null;
                                          _freezeDraft = null;
                                          widget.task?.inventorySelectedBatch =
                                              null;
                                          widget.task?.inventoryStockFilter =
                                              _filter;
                                        }));
                                final stocktake = IconButton(
                                    key: const ValueKey(
                                        'desktop-inventory-stocktake'),
                                    tooltip: '库存盘点',
                                    onPressed: () => showDialog<void>(
                                        context: context,
                                        builder: (ctx) => Dialog(
                                            child: SizedBox(
                                                width: 1040,
                                                height: MediaQuery.sizeOf(ctx)
                                                            .height >
                                                        780
                                                    ? 700
                                                    : MediaQuery.sizeOf(ctx)
                                                            .height -
                                                        80,
                                                child: DesktopStocktake(
                                                    database:
                                                        widget.database)))),
                                    icon:
                                        const Icon(Icons.fact_check_outlined));
                                final resetLayout = IconButton(
                                    key: const ValueKey(
                                        'inventory-reset-layout'),
                                    tooltip: '恢复默认列布局',
                                    onPressed: _resetLayout,
                                    icon:
                                        const Icon(Icons.view_column_outlined));
                                final resetSort = IconButton(
                                    key: const ValueKey('inventory-reset-sort'),
                                    tooltip: '恢复默认排序（保留筛选）',
                                    onPressed: () => setState(() {
                                          _sort = null;
                                          _ascending = true;
                                        }),
                                    icon: const Icon(Icons.sort));
                                final exportButton = IconButton(
                                    key: const ValueKey('inventory-export'),
                                    tooltip: _exporting
                                        ? '正在导出库存表格'
                                        : '导出库存表格（当前可见列）',
                                    onPressed: _exporting || !s.hasData
                                        ? null
                                        : () => _exportRows(rows),
                                    icon: const Icon(
                                        Icons.file_download_outlined));
                                final refresh = IconButton(
                                    tooltip: '刷新库存',
                                    onPressed: () => setState(_load),
                                    icon: const Icon(Icons.refresh));
                                final dates = DesktopSingleDateControl(
                                    key: const ValueKey(
                                        'desktop-inventory-dates'),
                                    value: _range?.end,
                                    label: '库存日期',
                                    showLabel: true,
                                    emptyText: '全部',
                                    buttonKey: const ValueKey(
                                        'desktop-inventory-date-picker'),
                                    onCleared: () => _changeDate(null),
                                    onChanged: _changeDate);
                                final toolbarScale =
                                    MediaQuery.textScalerOf(context).scale(14) /
                                        14;
                                if (bounds.maxWidth >= 1040 * toolbarScale) {
                                  return Row(children: [
                                    title,
                                    const SizedBox(width: 16),
                                    Expanded(child: search),
                                    const SizedBox(width: 16),
                                    states,
                                    const SizedBox(width: 16),
                                    dates,
                                    const SizedBox(width: 8),
                                    stocktake,
                                    resetLayout,
                                    exportButton,
                                    if (_sort != null) resetSort,
                                    refresh
                                  ]);
                                }
                                return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(children: [
                                        title,
                                        const SizedBox(width: 16),
                                        Expanded(child: search),
                                        Flexible(
                                            child: Wrap(
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                              stocktake,
                                              resetLayout,
                                              exportButton,
                                              if (_sort != null) resetSort,
                                              refresh
                                            ]))
                                      ]),
                                      const SizedBox(height: 8),
                                      Wrap(
                                          spacing: 16,
                                          runSpacing: 8,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [states, dates])
                                    ]);
                              }))),
                      if (codes.isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: SizedBox(
                                height: 28 *
                                    MediaQuery.textScalerOf(context).scale(14) /
                                    14,
                                child: ListView(
                                    key: const ValueKey(
                                        'inventory-product-tags'),
                                    scrollDirection: Axis.horizontal,
                                    children: [
                                      InventoryFacet(
                                          key: const ValueKey(
                                              'inventory-product-tag-all'),
                                          label: const Text('全部产品'),
                                          selected: _productCode == null,
                                          onSelected: (_) =>
                                              chooseProduct(null)),
                                      for (final code in codes)
                                        Padding(
                                            padding:
                                                const EdgeInsets.only(left: 8),
                                            child: Tooltip(
                                                message: products[code]!,
                                                child: InventoryFacet(
                                                    key: ValueKey(
                                                        'inventory-product-tag-$code'),
                                                    label: Text(code),
                                                    selected:
                                                        _productCode == code,
                                                    onSelected: (_) =>
                                                        chooseProduct(code))))
                                    ]))),
                      const SizedBox(height: 8),
                      Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: LayoutBuilder(builder: (context, bounds) {
                                final total = Text(
                                    '总库存 ${all.fold<int>(0, (n, r) => n + r.totalPieces)} 件',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium);
                                final filtered = Text(
                                    '筛选 ${rows.length} 批 · ${rows.fold<int>(0, (n, r) => n + r.totalPieces)} 件 · 含占用和冻结',
                                    style:
                                        Theme.of(context).textTheme.bodySmall);
                                if (bounds.maxWidth >= 1100) {
                                  return Row(children: [
                                    Expanded(child: total),
                                    filtered,
                                    const SizedBox(width: 16),
                                    Flexible(child: yearsPicker())
                                  ]);
                                }
                                return Row(children: [
                                  Flexible(
                                      child: Tooltip(
                                          message:
                                              '筛选 ${rows.length} 批 · ${rows.fold<int>(0, (n, r) => n + r.totalPieces)} 件',
                                          child: total)),
                                  const SizedBox(width: 16),
                                  Expanded(
                                      child: SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: yearsPicker()))
                                ]);
                              }))),
                      const SizedBox(height: 12),
                      if (_columnFilters.isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  for (final filter in _columnFilters.entries)
                                    InputChip(
                                        label: Text(
                                            '${filter.key.label}：${filter.value.length}项'),
                                        onDeleted: () => setState(() =>
                                            _columnFilters.remove(filter.key))),
                                  TextButton(
                                      onPressed: () =>
                                          setState(_columnFilters.clear),
                                      child: const Text('清除列筛选')),
                                ])),
                      Expanded(
                          child: selected != null && c.maxWidth < 900
                              ? _context(selected)
                              : Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                      Expanded(
                                          child: _table(rows, baseRows, s)),
                                      if (selected != null) ...[
                                        const SizedBox(width: 16),
                                        SizedBox(
                                            width: 340,
                                            child: _context(selected)),
                                      ],
                                    ])),
                    ])));
      });
}
