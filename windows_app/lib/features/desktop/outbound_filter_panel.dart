import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_dates.dart';
import 'outbound_filters.dart';
import 'outbound_ranking_data.dart';

Future<T?> _panel<T>(BuildContext anchor, Widget child, {double width = 392}) {
  final box = anchor.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  return showDialog<T>(
      context: anchor,
      barrierColor: Colors.black12,
      builder: (context) => CustomSingleChildLayout(
          delegate: _FilterPlacement(rect, width),
          child: Material(
              key: const ValueKey('rank-popover'),
              shape: RoundedRectangleBorder(
                  side: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(14)),
              color: Theme.of(context).colorScheme.surface,
              clipBehavior: Clip.antiAlias,
              child: child)));
}

class _FilterPlacement extends SingleChildLayoutDelegate {
  _FilterPlacement(this.anchor, this.width);
  final Rect anchor;
  final double width;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final w = math.min(width, constraints.maxWidth - 24);
    return BoxConstraints(
        minWidth: w,
        maxWidth: w,
        maxHeight: math.min(610, constraints.maxHeight - 24));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final below = anchor.bottom + 6;
    final above = anchor.top - 6 - childSize.height;
    final top = below + childSize.height <= size.height - 12 || above < 12
        ? below
        : above;
    return Offset(anchor.left.clamp(12.0, size.width - childSize.width - 12),
        top.clamp(12.0, size.height - childSize.height - 12));
  }

  @override
  bool shouldRelayout(_FilterPlacement oldDelegate) =>
      anchor != oldDelegate.anchor || width != oldDelegate.width;
}

Widget _title(BuildContext context, String title) => Row(children: [
      Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
      IconButton(
          tooltip: '关闭',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close, size: 19))
    ]);
Widget _section(BuildContext context, String name) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 6),
    child: Text(name,
        style: Theme.of(context)
            .textTheme
            .labelLarge
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)));
Widget _option(String label, bool selected, VoidCallback action) => ChoiceChip(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
    labelPadding: const EdgeInsets.symmetric(horizontal: 5),
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    label: Text(label),
    showCheckmark: false,
    selected: selected,
    onSelected: (_) => action());
Widget _group(List<Widget> children) =>
    Wrap(spacing: 6, runSpacing: 6, children: children);

class RankingTools extends StatelessWidget {
  const RankingTools(
      {super.key,
      required this.db,
      required this.filter,
      required this.range,
      required this.merchants,
      required this.onChange,
      required this.detail});
  final AppDatabase db;
  final RankFilter filter;
  final DateTimeRange? range;
  final bool merchants, detail;
  final ValueChanged<RankFilter> onChange;

  @override
  Widget build(BuildContext context) {
    final time = filter.time;
    final c = Theme.of(context).colorScheme;
    void changeTime(RankTime time) => onChange(filter.copy(time: time));
    Widget step(int delta) => IconButton(
        tooltip: delta < 0 ? '上一期' : '下一期',
        visualDensity: VisualDensity.compact,
        onPressed: () => changeTime(time.shift(range!.start, delta)),
        icon: Icon(delta < 0 ? Icons.chevron_left : Icons.chevron_right,
            size: 18));
    Widget tag(String text, RankFilter clear) => InputChip(
        label: Text(text),
        onDeleted: () => onChange(clear),
        deleteButtonTooltipMessage: '清除$text',
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap);
    final tags = [
      if (filter.merchants.isNotEmpty)
        tag('${filter.merchants.length} 家商家', filter.copy(merchants: {})),
      if (filter.codes.isNotEmpty)
        tag('${filter.codes.length} 个产品码', filter.copy(codes: {})),
      if (filter.batches.isNotEmpty)
        tag('${filter.batches.length} 个批号', filter.copy(batches: {})),
      if (filter.limit > 0) tag('前 ${filter.limit} 名', filter.copy(limit: 0)),
      if (filter.minimum > 0)
        tag('总榜 ≥ ${filter.minimum} ${filter.metric.suffix(merchants)}',
            filter.copy(minimum: 0)),
      if (!filter.metric.additive)
        tag(
            detail && filter.metric == RankMetric.coverage
                ? '总榜 · ${filter.metric.label(merchants)}'
                : filter.metric.label(merchants),
            filter.copy(metric: RankMetric.boxes))
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      LayoutBuilder(builder: (context, b) {
        final wide =
            b.maxWidth >= 405 * MediaQuery.textScalerOf(context).scale(1);
        return Row(children: [
          Expanded(
              child: Row(children: [
            if (time.stepMonths != null) step(-1),
            Flexible(
                child: Builder(
                    builder: (button) => Tooltip(
                        message: '${time.label} · ${desktopRangeText(range)}',
                        child: TextButton.icon(
                            style: TextButton.styleFrom(
                                backgroundColor: c.surfaceContainerLow,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 9),
                                minimumSize: const Size(0, 34)),
                            icon: const Icon(Icons.calendar_month_outlined,
                                size: 17),
                            label:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              Flexible(
                                  child: Text(time.label,
                                      textAlign: TextAlign.center)),
                              const Icon(Icons.expand_more, size: 16)
                            ]),
                            onPressed: () async {
                              final result = await _panel<RankTime>(
                                  button, _TimePicker(db, time, range));
                              if (result != null) {
                                changeTime(result);
                              }
                            })))),
            if (time.stepMonths != null) step(1),
            if (wide &&
                time.period != RankPeriod.custom &&
                time.period != RankPeriod.fixedWeek)
              for (final p in [
                RankPeriod.all,
                RankPeriod.month,
                RankPeriod.year
              ])
                if (time.period != p)
                  TextButton(
                      style: TextButton.styleFrom(
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 9)),
                      onPressed: () => changeTime(RankTime(p)),
                      child: Text(p.title)),
          ])),
          const SizedBox(width: 4),
          Builder(
              builder: (button) => IconButton(
                  tooltip: '高级筛选',
                  onPressed: () async {
                    final result = await _panel<RankFilter>(
                        button, _Advanced(db, filter, merchants, detail),
                        width: 420);
                    if (result != null) onChange(result);
                  },
                  icon: Icon(Icons.tune_rounded,
                      size: 20,
                      color: tags.isEmpty ? c.onSurfaceVariant : c.primary)))
        ]);
      }),
      if (tags.isNotEmpty)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: _group(tags))
    ]);
  }
}

class _TimePicker extends StatefulWidget {
  const _TimePicker(this.db, this.time, this.range);
  final AppDatabase db;
  final RankTime time;
  final DateTimeRange? range;
  @override
  State<_TimePicker> createState() => _TimePickerState();
}

class _TimePickerState extends State<_TimePicker> {
  late final years = rankYears(widget.db);
  late int year = widget.range?.end.year ?? DateTime.now().year;
  late RankPeriod tab = switch (widget.time.period) {
    RankPeriod.fixedQuarter => RankPeriod.fixedQuarter,
    RankPeriod.fixedMonth => RankPeriod.fixedMonth,
    _ => RankPeriod.fixedYear
  };
  void pick(RankTime time) => Navigator.pop(context, time);
  @override
  Widget build(BuildContext context) {
    Widget quick(List<RankPeriod> options, {int columns = 4}) =>
        LayoutBuilder(builder: (context, b) {
          final n =
              MediaQuery.textScalerOf(context).scale(14) > 16 ? 2 : columns;
          final w = (b.maxWidth - (n - 1) * 6) / n;
          return _group([
            for (final p in options)
              SizedBox(
                  width: w,
                  child: TextButton(
                      style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 2, vertical: 8),
                          foregroundColor: p == widget.time.period
                              ? Theme.of(context).colorScheme.onPrimaryContainer
                              : Theme.of(context).colorScheme.onSurface,
                          backgroundColor: p == widget.time.period
                              ? Theme.of(context).colorScheme.primaryContainer
                              : Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerLow,
                          minimumSize: const Size(0, 34),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8))),
                      onPressed: () => pick(RankTime(p)),
                      child: Text(p.title, textAlign: TextAlign.center)))
          ]);
        });
    if (tab == RankPeriod.custom || tab == RankPeriod.fixedWeek) {
      final week = tab == RankPeriod.fixedWeek;
      return SingleChildScrollView(
          child: DesktopDatePanel(
              title: week ? '选择所在周的任意一天' : '自定义出库日期',
              value: widget.range,
              allowAll: false,
              immediateSelection: week,
              onCancel: () => Navigator.pop(context),
              onApply: (r) {
                if (r != null) pick(RankTime(tab, r.start, r.end));
              }));
    }
    return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _title(context, '统计时间'),
              quick([
                RankPeriod.follow,
                RankPeriod.all,
                RankPeriod.today,
                RankPeriod.yesterday
              ]),
              const SizedBox(height: 6),
              quick([
                RankPeriod.week,
                RankPeriod.month,
                RankPeriod.quarter,
                RankPeriod.year,
                RankPeriod.lastWeek,
                RankPeriod.lastMonth,
                RankPeriod.lastQuarter,
                RankPeriod.lastYear
              ]),
              _section(context, '最近 · 含今天'),
              quick(RankPeriod.values.where((e) => e.days != null).toList(),
                  columns: 5),
              const Divider(height: 26),
              _group([
                for (final p in [
                  RankPeriod.fixedYear,
                  RankPeriod.fixedQuarter,
                  RankPeriod.fixedMonth,
                  RankPeriod.fixedWeek,
                  RankPeriod.custom
                ])
                  _option(p.title, tab == p, () => setState(() => tab = p))
              ]),
              const SizedBox(height: 12),
              if (tab == RankPeriod.fixedYear)
                FutureBuilder<List<int>>(
                    future: years,
                    builder: (context, s) {
                      if (s.hasError) return const Text('年份读取失败，请重新打开');
                      if (!s.hasData) return const LinearProgressIndicator();
                      if (s.data!.isEmpty) return const Text('暂无出库记录');
                      return _group([
                        for (final y in s.data!)
                          _option(
                              '$y年',
                              widget.time.period == tab &&
                                  widget.time.anchor?.year == y,
                              () => pick(RankTime(tab, DateTime(y))))
                      ]);
                    })
              else ...[
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(
                      tooltip: '上一年',
                      onPressed: () => setState(() => year--),
                      icon: const Icon(Icons.chevron_left)),
                  Text('$year 年',
                      style: Theme.of(context).textTheme.titleMedium),
                  IconButton(
                      tooltip: '下一年',
                      onPressed: () => setState(() => year++),
                      icon: const Icon(Icons.chevron_right))
                ]),
                _group([
                  for (int i = 1;
                      i <= 12;
                      i += tab == RankPeriod.fixedMonth ? 1 : 3)
                    _option(
                        tab == RankPeriod.fixedMonth
                            ? '$i月'
                            : '第${(i - 1) ~/ 3 + 1}季度',
                        widget.time.period == tab &&
                            widget.time.anchor == DateTime(year, i),
                        () => pick(RankTime(tab, DateTime(year, i))))
                ])
              ]
            ]));
  }
}

class _Advanced extends StatefulWidget {
  const _Advanced(this.db, this.filter, this.merchants, this.detail);
  final AppDatabase db;
  final RankFilter filter;
  final bool merchants, detail;
  @override
  State<_Advanced> createState() => _AdvancedState();
}

class _AdvancedState extends State<_Advanced> {
  late RankFilter draft = widget.filter;
  late final minimum =
      TextEditingController(text: draft.minimum == 0 ? '' : '${draft.minimum}');
  @override
  void dispose() {
    minimum.dispose();
    super.dispose();
  }

  Widget _field(RankField field, Set<String> values,
          RankFilter Function(Set<String>) update) =>
      Builder(
          builder: (button) => ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(field.title),
              trailing: const Icon(Icons.chevron_right),
              subtitle: Text(
                  values.isEmpty
                      ? '全部${field.title}'
                      : '已选 ${values.length} 项 · ${values.take(3).map((s) => s.isEmpty ? '未记录商家' : s).join('、')}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
              onTap: () async {
                final picked = await _panel<Set<String>>(
                    button, _Options(widget.db, field, values));
                if (mounted && picked != null) {
                  setState(() => draft = update(picked));
                }
              }));
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 12),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _title(context, '高级筛选'),
            Flexible(
                child: SingleChildScrollView(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                  _section(context, widget.detail ? '总榜排名依据' : '排名依据'),
                  LayoutBuilder(builder: (context, b) {
                    final columns = b.maxWidth >=
                            330 * MediaQuery.textScalerOf(context).scale(1)
                        ? 3
                        : 2;
                    final w = (b.maxWidth - 6 * (columns - 1)) / columns;
                    return _group([
                      for (final m in RankMetric.values)
                        SizedBox(
                            width: w,
                            child: _option(
                                m.label(widget.merchants),
                                draft.metric == m,
                                () => setState(() {
                                      if (m != draft.metric) minimum.clear();
                                      draft = draft.copy(metric: m);
                                    })))
                    ]);
                  }),
                  _section(context, '显示排名'),
                  _group([
                    for (final n in RankFilter.limits)
                      _option(n == 0 ? '全部排名' : '前$n', draft.limit == n,
                          () => setState(() => draft = draft.copy(limit: n)))
                  ]),
                  const Divider(height: 20),
                  _field(RankField.merchant, draft.merchants,
                      (v) => draft.copy(merchants: v)),
                  _field(
                      RankField.code, draft.codes, (v) => draft.copy(codes: v)),
                  _field(RankField.batch, draft.batches,
                      (v) => draft.copy(batches: v)),
                  const SizedBox(height: 8),
                  TextField(
                      controller: minimum,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(12)
                      ],
                      decoration: InputDecoration(
                          labelText:
                              '总榜最低${draft.metric.label(widget.merchants)}',
                          hintText: '不限',
                          suffixText: draft.metric.suffix(widget.merchants),
                          border: const OutlineInputBorder())),
                  const SizedBox(height: 8)
                ]))),
            Wrap(alignment: WrapAlignment.end, spacing: 10, children: [
              TextButton(
                  onPressed: () => setState(() {
                        draft = RankFilter(time: draft.time);
                        minimum.clear();
                      }),
                  child: const Text('重置筛选')),
              FilledButton(
                  onPressed: () => Navigator.pop(context,
                      draft.copy(minimum: int.tryParse(minimum.text) ?? 0)),
                  child: const Text('应用筛选'))
            ])
          ]));
}

class _Options extends StatefulWidget {
  const _Options(this.db, this.field, this.values);
  final AppDatabase db;
  final RankField field;
  final Set<String> values;
  @override
  State<_Options> createState() => _OptionsState();
}

class _OptionsState extends State<_Options> {
  late final choices = rankOptions(widget.db, widget.field);
  late final selected = widget.values.toSet();
  String query = '';
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.all(14),
      child: Column(children: [
        _title(context, '选择${widget.field.title}'),
        TextField(
            autofocus: true,
            decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                labelText: widget.field == RankField.code
                    ? '搜索产品码或品名'
                    : '搜索${widget.field.title}'),
            onChanged: (s) => setState(() => query = s.trim().toLowerCase())),
        Expanded(
            child: FutureBuilder<Map<String, String>>(
                future: choices,
                builder: (context, s) {
                  if (s.hasError) {
                    return const Center(child: Text('选项读取失败，请重新打开'));
                  }
                  if (!s.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final labels = {
                    for (final v in widget.values) v: '',
                    ...s.data!
                  };
                  String label(String v) =>
                      v.isEmpty ? '未记录商家' : '$v  ${labels[v]}'.trim();
                  final options = labels.keys
                      .where((v) => label(v).toLowerCase().contains(query))
                      .toList();
                  if (options.isEmpty) {
                    return const Center(child: Text('没有匹配的记录'));
                  }
                  return ListView.builder(
                      itemCount: options.length,
                      itemBuilder: (context, i) {
                        final v = options[i];
                        return CheckboxListTile(
                            value: selected.contains(v),
                            title: Text(label(v)),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                            onChanged: (yes) => setState(() {
                                  if (yes == true) {
                                    selected.add(v);
                                  } else {
                                    selected.remove(v);
                                  }
                                }));
                      });
                })),
        Wrap(spacing: 8, children: [
          TextButton(
              onPressed: () => setState(selected.clear),
              child: const Text('清空选择')),
          FilledButton(
              onPressed: () => Navigator.pop(context, selected),
              child: Text(selected.isEmpty ? '不限' : '确定（${selected.length}）'))
        ])
      ]));
}
