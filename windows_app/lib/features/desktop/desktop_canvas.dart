import 'dart:async';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'desktop_canvas_model.dart';
import 'desktop_preferences.dart';

IconData desktopComponentIcon(String type) => switch (type) {
      'summary' ||
      'inventory' ||
      'inventory-change' =>
        Icons.inventory_2_outlined,
      'pending-orders' => Icons.pending_actions,
      'picked-orders' => Icons.checklist,
      'new-orders' => Icons.add_box_outlined,
      'done-orders' => Icons.task_alt,
      'order-workbench' => Icons.receipt_long_outlined,
      'daily-report' => Icons.summarize_outlined,
      'monthly-report' => Icons.table_chart_outlined,
      'order-trend' => Icons.show_chart,
      'month-total' => Icons.bar_chart_outlined,
      'flow-trend' => Icons.swap_horiz,
      'shortcuts' => Icons.grid_view_outlined,
      'order-list' => Icons.receipt_long_outlined,
      'calendar' => Icons.calendar_month_outlined,
      'delivery' => Icons.event_note_outlined,
      'qr' => Icons.qr_code_outlined,
      'base' => Icons.edit_note_outlined,
      'transfer' => Icons.cloud_sync_outlined,
      'ai' => Icons.settings_outlined,
      'time-tools' => Icons.schedule,
      'date-range' => Icons.date_range,
      'order-status' => Icons.donut_small_outlined,
      'stock-ranking' => Icons.leaderboard_outlined,
      'merchant-ranking' => Icons.storefront_outlined,
      'product-ranking' => Icons.barcode_reader,
      _ => Icons.extension_outlined,
    };

/// Real Flutter canvas, not a WebView or an ordering Wrap.
class DesktopCanvas extends StatefulWidget {
  const DesktopCanvas(
      {super.key,
      required this.workspace,
      required this.componentBuilder,
      this.compactCards = false,
      this.contentRevision,
      this.componentTitles = const {},
      this.componentHeaderCenters = const {}});
  final DesktopWorkspace workspace;
  final bool compactCards;
  final Object? contentRevision;
  final Map<String, String> componentTitles;
  final Map<String, Widget> componentHeaderCenters;
  final Widget Function(DesktopWidgetConfig) componentBuilder;
  @override
  State<DesktopCanvas> createState() => _DesktopCanvasState();
}

class _DesktopCanvasState extends State<DesktopCanvas> {
  final _boardKey = GlobalKey();
  final _focus = FocusNode();
  String? _selected;
  late final ScrollController _vertical;
  @override
  void initState() {
    super.initState();
    _selected = widget.workspace.selectedComponentId;
    _vertical = ScrollController(
        initialScrollOffset: widget.workspace.canvasScrollOffset.dy);
    void rememberScroll() => widget.workspace.canvasScrollOffset =
        Offset(0, _vertical.hasClients ? _vertical.offset : 0);
    _vertical.addListener(rememberScroll);
  }

  bool _libraryVisible = true;
  double _widthFactor = 1;
  double _viewportHeight = 768;
  Offset _logical(Offset offset) => Offset(offset.dx / _widthFactor, offset.dy);
  Rect _displayRect(Rect rect) => Rect.fromLTWH(rect.left * _widthFactor,
      rect.top, rect.width * _widthFactor, rect.height);
  CanvasSnap? _snap;
  List<DesktopWidgetConfig>? _before;
  Rect? _startRect;
  Offset? _startPointer;
  String? _dragId;
  Timer? _edgeTimer;
  Offset? _lastPointer;
  bool _resizing = false;
  double _dragScroll = 0;
  final _viewportKey = GlobalKey();
  void _stopEdgeScroll() {
    _edgeTimer?.cancel();
    _edgeTimer = null;
  }

  void _edgeScroll() {
    if (!mounted ||
        _lastPointer == null ||
        !_vertical.hasClients ||
        _dragId == null) {
      return;
    }
    final box = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final y = box.globalToLocal(_lastPointer!).dy;
    final step = y > box.size.height - 48
        ? 18.0
        : y < 48
            ? -18.0
            : 0.0;
    if (step == 0) return;
    final before = _vertical.offset;
    _vertical
        .jumpTo((before + step).clamp(0, _vertical.position.maxScrollExtent));
    _dragScroll += _vertical.offset - before;
    final c =
        widget.workspace.widgets.where((c) => c.id == _dragId).firstOrNull;
    if (c != null) _update(c, _lastPointer!, resizing: _resizing);
  }

  final _content = <String, (String, Object?, Widget)>{};
  @override
  void didUpdateWidget(DesktopCanvas old) {
    super.didUpdateWidget(old);
    if (old.workspace != widget.workspace ||
        old.contentRevision != widget.contentRevision ||
        (widget.contentRevision == null &&
            old.componentBuilder != widget.componentBuilder)) {
      _content.clear();
    }
  }

  Widget _body(DesktopWidgetConfig c) {
    final settings = c.toJson()
      ..remove('rect')
      ..remove('locked');
    settings['compactDate'] = ['time-tools', 'date-range'].contains(c.type) &&
        widget.workspace.geometry(c).height < 540;
    final signature = jsonEncode(settings), cached = _content[c.id];
    if (cached != null &&
        cached.$1 == signature &&
        cached.$2 == widget.contentRevision) {
      return cached.$3;
    }
    final body = RepaintBoundary(child: widget.componentBuilder(c));
    _content[c.id] = (signature, widget.contentRevision, body);
    return body;
  }

  @override
  void dispose() {
    _stopEdgeScroll();
    _focus.dispose();
    _vertical.dispose();
    super.dispose();
  }

  void _message(String value) {
    if (mounted) {
      DesktopNotice.of(context).showSnackBar(SnackBar(content: Text(value)));
    }
  }

  void _add(String type, {Offset? position}) {
    try {
      final w = widget.workspace;
      final existing = w.widgets.where((c) => c.type == type).firstOrNull;
      if (existing != null &&
          !['order-trend', 'month-total', 'flow-trend'].contains(type)) {
        _reveal(existing.id);
        return;
      }
      final id = w.addAt(type, position: position);
      if (id == null) {
        _message(w.widgets.length >= 24 ? '组件已达上限，请先移除不用的组件' : '请先开启布局编辑');
        return;
      }
      _reveal(id);
    } catch (_) {
      _message('画布空间不足，请移除不用的组件后再添加');
    }
  }

  void _reveal(String id) {
    _selected = id;
    widget.workspace.selectedComponentId = id;
    _focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_vertical.hasClients) return;
      final c = widget.workspace.widgets.where((c) => c.id == id).firstOrNull;
      if (c == null) return;
      final target = (widget.workspace.geometry(c).top - 12)
          .clamp(0.0, _vertical.position.maxScrollExtent)
          .toDouble();
      _vertical.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.workspace,
      builder: (context, _) {
        final w = widget.workspace, colors = Theme.of(context).colorScheme;
        _content.removeWhere((id, _) => !w.widgets.any((c) => c.id == id));
        return Focus(
            focusNode: _focus,
            onKeyEvent: _key,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: LayoutBuilder(builder: (context, c) {
                    final showLibrary = w.editing && _libraryVisible;
                    final libraryWidth = c.maxWidth >= 900 ? 200.0 : 160.0;
                    return Stack(fit: StackFit.expand, children: [
                      LayoutBuilder(builder: (context, viewport) {
                        // Persisted x/width are design-space coordinates, not a screen cap.
                        // Expand card geometry horizontally, never scale text or controls.
                        _viewportHeight = viewport.maxHeight;
                        final width = (viewport.maxWidth - 32)
                            .clamp(1.0, double.infinity);
                        w.fitViewport(widget.compactCards
                            ? width
                            : DesktopGeometry.width);
                        _widthFactor = width / w.canvasWidth;
                        final height =
                            w.canvasHeight + (_dragId == null ? 0 : 480);
                        return ColoredBox(
                            key: _viewportKey,
                            color: colors.surfaceContainerLow,
                            child: SingleChildScrollView(
                              controller: _vertical,
                              child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: SizedBox(
                                    width: width,
                                    height: height,
                                    child: DragTarget<String>(
                                        onAcceptWithDetails: (d) {
                                          final box = _boardKey.currentContext
                                                  ?.findRenderObject()
                                              as RenderBox?;
                                          _add(d.data,
                                              position: box == null
                                                  ? null
                                                  : _logical(box.globalToLocal(
                                                      d.offset)));
                                        },
                                        builder: (context, candidates,
                                                rejected) =>
                                            Stack(key: _boardKey, children: [
                                              Positioned.fill(
                                                  child: RepaintBoundary(
                                                      child: CustomPaint(
                                                          painter: _GridPainter(
                                                              colors
                                                                  .outlineVariant,
                                                              colors.surface,
                                                              w.editing)))),
                                              for (final config in [
                                                ...w.widgets.where((c) =>
                                                    !w.editing ||
                                                    c.id != _selected),
                                                if (w.editing)
                                                  ...w.widgets.where(
                                                      (c) => c.id == _selected),
                                              ])
                                                if (!w.editing &&
                                                    config.type ==
                                                        'monthly-report')
                                                  AnimatedBuilder(
                                                      key: ValueKey(
                                                          'monthly-viewport-${config.id}'),
                                                      animation: _vertical,
                                                      builder: (context, _) =>
                                                          _card(config))
                                                else
                                                  _card(config),
                                              if (_snap?.x != null)
                                                Positioned(
                                                    left: _snap!.x! *
                                                        _widthFactor,
                                                    top: 0,
                                                    bottom: 0,
                                                    child: Container(
                                                        width: 1,
                                                        color: colors.primary)),
                                              if (_snap?.y != null)
                                                Positioned(
                                                    left: 0,
                                                    right: 0,
                                                    top: _snap!.y,
                                                    child: Container(
                                                        height: 1,
                                                        color: colors.primary)),
                                              if (candidates.isNotEmpty)
                                                Positioned.fill(
                                                    child: IgnorePointer(
                                                        child: DecoratedBox(
                                                            decoration: BoxDecoration(
                                                                border: Border.all(
                                                                    color: colors
                                                                        .primary,
                                                                    width:
                                                                        3))))),
                                              if (w.widgets.isEmpty)
                                                const Positioned(
                                                    left: 24,
                                                    top: 24,
                                                    child: Text(
                                                        '画布暂无组件，点击编辑组件并添加')),
                                            ])),
                                  )),
                            ));
                      }),
                      if (showLibrary)
                        Positioned(
                            right: 8,
                            top: 40,
                            bottom: 8,
                            width: libraryWidth,
                            child: Material(
                                elevation: 6,
                                borderRadius: BorderRadius.circular(8),
                                clipBehavior: Clip.antiAlias,
                                child: _library())),
                      if (w.warning != null)
                        Positioned(
                            left: 8,
                            top: 0,
                            right: 56,
                            child: Material(
                                color: colors.surfaceContainerLow,
                                child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    child: Text(w.warning!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis)))),
                      if (w.editing)
                        Positioned(
                            right: 8,
                            top: 0,
                            child: Material(
                                color: colors.surfaceContainerLow,
                                child: IconButton(
                                    tooltip: '收起组件库',
                                    onPressed: () => setState(() =>
                                        _libraryVisible = !_libraryVisible),
                                    icon: Icon(
                                        _libraryVisible
                                            ? Icons.chevron_left
                                            : Icons.widgets_outlined,
                                        size: 18)))),
                    ]);
                  }))
                ]));
      });
  Widget _library() => Material(
      color: Theme.of(context).colorScheme.surface,
      child: ListView(
          key: const ValueKey('desktop-component-library'),
          padding: const EdgeInsets.all(12),
          children: [
            const Text('组件库',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            const SizedBox(height: 8),
            const SizedBox(height: 16),
            for (final entry
                in desktopWidgetTitles.entries.where((e) => e.key != 'summary'))
              Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Draggable<String>(
                      data: entry.key,
                      maxSimultaneousDrags: _existing(entry.key) ? 0 : 1,
                      feedback: Material(
                          elevation: 4,
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(entry.value))),
                      child: Container(
                          decoration: BoxDecoration(
                              border: Border.all(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .outlineVariant),
                              borderRadius: BorderRadius.circular(8)),
                          child: Column(children: [
                            Container(
                                height: 56,
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerLow,
                                child: Center(
                                    child: Icon(desktopComponentIcon(entry.key),
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary))),
                            Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Row(children: [
                                  Expanded(
                                      child: Text(entry.value,
                                          style:
                                              const TextStyle(fontSize: 12))),
                                  IconButton(
                                      key: ValueKey('canvas-add-${entry.key}'),
                                      tooltip: _existing(entry.key)
                                          ? '已添加，点击定位'
                                          : '添加${entry.value}',
                                      onPressed: widget.workspace.saving
                                          ? null
                                          : () => _add(entry.key),
                                      icon: Icon(
                                          _existing(entry.key)
                                              ? Icons.check
                                              : Icons.add,
                                          size: 18))
                                ]))
                          ])))),
          ]));
  bool _existing(String type) =>
      !['order-trend', 'month-total', 'flow-trend'].contains(type) &&
      widget.workspace.widgets.any((c) => c.type == type);
  Widget _card(DesktopWidgetConfig c) {
    final w = widget.workspace,
        r = w.geometry(c),
        colors = Theme.of(context).colorScheme,
        selected = _selected == c.id;
    var display = _displayRect(r);
    // Keep a tall report inside the visible canvas without editing saved geometry.
    if (!w.editing && c.type == 'monthly-report') {
      final offset = _vertical.hasClients ? _vertical.offset : 0.0;
      final available = (_viewportHeight - 32).clamp(240.0, double.infinity);
      final height = display.height < available ? display.height : available;
      final top = offset.clamp(display.top, display.bottom - height);
      display = Rect.fromLTWH(display.left, top, display.width, height);
    }
    return Positioned.fromRect(
        key: ValueKey('canvas-position-${c.id}'),
        rect: display,
        child: Semantics(
            label: c.title + (c.positionLocked ? '，已锁定' : ''),
            child: Material(
                key: ValueKey('canvas-card-${c.id}'),
                color: colors.surface,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(color: colors.outlineVariant, width: 1)),
                clipBehavior: Clip.antiAlias,
                child: Stack(children: [
                  Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        GestureDetector(
                            key: ValueKey('canvas-handle-${c.id}'),
                            behavior: HitTestBehavior.opaque,
                            dragStartBehavior: DragStartBehavior.down,
                            onTap: () => setState(() {
                                  _selected = c.id;
                                  widget.workspace.selectedComponentId = c.id;
                                  _focus.requestFocus();
                                }),
                            onPanStart:
                                w.editing && !c.positionLocked && !w.saving
                                    ? (d) => _begin(c, d.globalPosition)
                                    : null,
                            onPanUpdate:
                                w.editing && !c.positionLocked && !w.saving
                                    ? (d) => _update(c, d.globalPosition)
                                    : null,
                            onPanEnd:
                                w.editing && !c.positionLocked && !w.saving
                                    ? (d) => _end()
                                    : null,
                            onPanCancel: _cancel,
                            child: Container(
                                height: 48,
                                padding:
                                    const EdgeInsets.only(left: 16, right: 8),
                                decoration: BoxDecoration(
                                    border: Border(
                                        bottom: BorderSide(
                                            color: colors.outlineVariant))),
                                child: Stack(
                                  alignment: c.type == 'merchant-ranking' ||
                                          c.type == 'product-ranking'
                                      ? Alignment.centerLeft
                                      : AlignmentDirectional.topStart,
                                  children: [
                                  Row(children: [
                                    Icon(desktopComponentIcon(c.type),
                                        size: 18, color: colors.primary),
                                    const SizedBox(width: 10),
                                    Expanded(
                                        child: Text(
                                            widget.componentTitles[c.type] ??
                                                c.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w600))),
                                    if (w.editing &&
                                        (selected || r.width >= 300)) ...[
                                      _icon(c, 'edit', '编辑',
                                          Icons.edit_outlined, () => _edit(c)),
                                      _icon(
                                          c,
                                          'lock',
                                          c.positionLocked ? '解锁' : '锁定',
                                          c.positionLocked
                                              ? Icons.lock
                                              : Icons.lock_open,
                                          () => w.togglePositionLock(c.id)),
                                      _icon(c, 'delete', '删除', Icons.close, () {
                                        w.remove(c.id);
                                      }),
                                    ] else if (c.positionLocked)
                                      const Padding(
                                          padding: EdgeInsets.all(8),
                                          child: Icon(Icons.lock_outline,
                                              size: 16)),
                                  ]),
                                  if (!w.editing &&
                                      r.width >=
                                          900 *
                                              MediaQuery.textScalerOf(context)
                                                  .scale(14) /
                                              14 &&
                                      widget.componentHeaderCenters
                                          .containsKey(c.type))
                                    Positioned(
                                        left: 164,
                                        right: 172,
                                        top: 0,
                                        bottom: 0,
                                        child: Center(
                                            child:
                                                widget.componentHeaderCenters[
                                                    c.type]!)),
                                ]))),
                        Expanded(
                            child: AbsorbPointer(
                                absorbing: w.editing,
                                child: ExcludeFocus(
                                    excluding: w.editing, child: _body(c)))),
                      ]),
                  if (w.editing && selected && !c.positionLocked)
                    Positioned(
                        right: 0,
                        bottom: 0,
                        child: GestureDetector(
                            key: ValueKey('canvas-resize-${c.id}'),
                            behavior: HitTestBehavior.opaque,
                            dragStartBehavior: DragStartBehavior.down,
                            onPanStart: (d) => _begin(c, d.globalPosition),
                            onPanUpdate: (d) =>
                                _update(c, d.globalPosition, resizing: true),
                            onPanEnd: (_) => _end(),
                            onPanCancel: _cancel,
                            child: Tooltip(
                                message: '拖动调整大小',
                                child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Icon(Icons.open_in_full,
                                        size: 18, color: colors.primary))))),
                ]))));
  }

  Widget _icon(DesktopWidgetConfig c, String key, String label, IconData icon,
          VoidCallback? action) =>
      SizedBox(
          width: 32,
          height: 36,
          child: IconButton(
              key: ValueKey('canvas-$key-${c.id}'),
              tooltip: label + c.title,
              onPressed: widget.workspace.saving ? null : action,
              padding: EdgeInsets.zero,
              icon: Icon(icon, size: 16)));
  void _begin(DesktopWidgetConfig c, Offset pointer) {
    _focus.requestFocus();
    _dragScroll = 0;
    _lastPointer = pointer;
    _stopEdgeScroll();
    _edgeTimer =
        Timer.periodic(const Duration(milliseconds: 40), (_) => _edgeScroll());
    setState(() {
      _selected = c.id;
      widget.workspace.selectedComponentId = c.id;
      _dragId = c.id;
      _libraryVisible = false;
      _before = List.of(widget.workspace.widgets);
      _startRect = widget.workspace.geometry(c);
      _startPointer = pointer;
    });
  }

  void _update(DesktopWidgetConfig c, Offset pointer, {bool resizing = false}) {
    if (_startPointer == null || _dragId != c.id) return;
    _lastPointer = pointer;
    _resizing = resizing;
    final delta = _logical(pointer - _startPointer!) + Offset(0, _dragScroll),
        r = _startRect!;
    final raw = resizing
        ? Rect.fromLTWH(r.left, r.top, r.width + delta.dx, r.height + delta.dy)
        : r.shift(delta);
    final snap = DesktopGeometry.snap(
        raw,
        c.type,
        widget.workspace.widgets
            .where((o) => o.id != c.id)
            .map(widget.workspace.geometry),
        scale: 1,
        horizontalScale: _widthFactor,
        canvasWidth: widget.workspace.canvasWidth,
        bypass: HardwareKeyboard.instance.isShiftPressed,
        resizing: resizing);
    widget.workspace.place(c.id, snap.rect, allowCollision: true);
    setState(() {
      _snap = snap;
    });
  }

  void _end() {
    _stopEdgeScroll();
    final before = _before, id = _dragId;
    if (before == null || id == null) return;
    final w = widget.workspace,
        c = w.widgets.where((c) => c.id == id).firstOrNull;
    if (c != null) {
      final r = w.geometry(c);
      if (w.widgets.any(
          (o) => o.id != id && DesktopGeometry.overlaps(r, w.geometry(o)))) {
        w.restoreGesture(before);
        _message('发生重叠，已回退；请移动到空白处');
      } else {
        w.remember(before);
      }
    }
    setState(() {
      _before = null;
      _dragId = null;
      _startPointer = null;
      _snap = null;
    });
  }

  void _cancel() {
    _stopEdgeScroll();
    if (_before != null) widget.workspace.restoreGesture(_before!);
    if (mounted) {
      setState(() {
        _before = null;
        _dragId = null;
        _startPointer = null;
        _snap = null;
      });
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !widget.workspace.editing) {
      return KeyEventResult.ignored;
    }
    final w = widget.workspace, key = event.logicalKey;
    if (HardwareKeyboard.instance.isControlPressed &&
        key == LogicalKeyboardKey.keyZ) {
      HardwareKeyboard.instance.isShiftPressed ? w.redo() : w.undo();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _cancel();
      return KeyEventResult.handled;
    }
    final c = w.widgets.where((c) => c.id == _selected).firstOrNull;
    if (c == null || c.positionLocked) return KeyEventResult.ignored;
    final step = HardwareKeyboard.instance.isShiftPressed ? 8.0 : 1.0;
    final delta = key == LogicalKeyboardKey.arrowLeft
        ? Offset(-step, 0)
        : key == LogicalKeyboardKey.arrowRight
            ? Offset(step, 0)
            : key == LogicalKeyboardKey.arrowUp
                ? Offset(0, -step)
                : key == LogicalKeyboardKey.arrowDown
                    ? Offset(0, step)
                    : null;
    if (delta == null) return KeyEventResult.ignored;
    final before = List.of(w.widgets);
    if (w.place(c.id, w.geometry(c).shift(delta))) {
      w.remember(before);
    } else {
      _message('该方向空间不足，位置未改变');
    }
    return KeyEventResult.handled;
  }

  Future<void> _edit(DesktopWidgetConfig c) async {
    final title = TextEditingController(text: c.title);
    var period = c.period, wide = false;
    String? error;
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: const Text('编辑组件'),
                    content: SizedBox(
                        width: 360,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          TextField(
                              controller: title,
                              maxLength: 40,
                              decoration:
                                  const InputDecoration(labelText: '组件标题')),
                          if (['order-trend', 'month-total', 'flow-trend']
                              .contains(c.type))
                            DropdownButtonFormField<String>(
                                initialValue: period,
                                decoration:
                                    const InputDecoration(labelText: '统计范围'),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'week', child: Text('近7天')),
                                  DropdownMenuItem(
                                      value: 'month', child: Text('近6个月'))
                                ],
                                onChanged: (v) => period = v ?? period),
                          if (!c.positionLocked)
                            CheckboxListTile(
                                value: wide,
                                onChanged: (v) =>
                                    update(() => wide = v ?? false),
                                title: const Text('加宽组件'),
                                contentPadding: EdgeInsets.zero),
                          if (error != null)
                            Text(error!,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                          const Text('位置直接拖动，无需填写坐标。锁定只固定位置和大小。',
                              style: TextStyle(fontSize: 12)),
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () {
                            if (title.text.trim().isEmpty) {
                              update(() => error = '请填写组件标题');
                              return;
                            }
                            if (!widget.workspace.configure(c.id,
                                title: title.text,
                                period: period,
                                wide: wide)) {
                              update(() => error = '空间不足，请先移动组件再加宽');
                              return;
                            }
                            Navigator.pop(context);
                          },
                          child: const Text('应用修改'))
                    ])));
    // Dispose after the dialog has unmounted its editable subtree.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    title.dispose();
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter(this.line, this.surface, this.editing);
  final Color line, surface;
  final bool editing;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = surface);
    if (!editing) return;
    final p = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 8) {
      for (double y = 0; y < size.height; y += 8) {
        canvas.drawCircle(Offset(x, y), .6, p);
      }
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.line != line || old.surface != surface || old.editing != editing;
}
