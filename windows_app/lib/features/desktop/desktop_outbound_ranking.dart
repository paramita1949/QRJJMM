import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_dates.dart';
import 'desktop_preferences.dart';
import 'outbound_filter_panel.dart';
import 'outbound_filters.dart';
import 'outbound_ranking_data.dart';

String _number(num n) => (n is int ? n.toString() : n.toStringAsFixed(2))
    .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?:\.|$))'), (m) => '${m[1]},');
String _label(String id) => id.isEmpty ? '未记录商家' : id;

class DesktopOutboundRanking extends StatefulWidget {
  const DesktopOutboundRanking(
      {super.key,
      required this.merchantsFirst,
      required this.database,
      this.store,
      this.preferenceKey = 'ranking',
      this.revision = 0,
      required this.range,
      required this.retry});
  final bool merchantsFirst;
  final AppDatabase database;
  final DateTimeRange range;
  final DesktopPreferenceStore? store;
  final String preferenceKey;
  final int revision;
  final VoidCallback retry;
  @override
  State<DesktopOutboundRanking> createState() => _RankingState();
}

class _RankingState extends State<DesktopOutboundRanking> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  RankFilter _filter = const RankFilter();
  Timer? _midnight;
  String? _parent, _parentName;
  late bool _merchants = widget.merchantsFirst;
  Future<List<OutboundRank>>? _ranks;
  DateTimeRange? _range;
  bool _ready = false;
  RankFilter get _active => _parent == null
      ? _filter
      : _filter.copy(
          minimum: 0,
          metric: _filter.metric == RankMetric.coverage
              ? RankMetric.boxes
              : _filter.metric);
  RankMetric get _metric => _active.metric;
  String get _unit => _metric.suffix(_merchants);

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final store = widget.store, key = widget.preferenceKey;
    RankFilter filter = const RankFilter();
    try {
      final raw = await store?.read(key);
      if (raw != null) filter = RankFilter.decode(raw);
    } catch (e) {
      debugPrint('排行榜筛选读取失败 $e');
    }
    if (!mounted || key != widget.preferenceKey || store != widget.store) {
      return;
    }
    setState(() {
      _filter = filter;
      _ready = true;
      _reload();
    });
  }

  void _reload() {
    if (!_ready) return;
    final now = DateTime.now();
    _range = _filter.time.resolve(widget.range, now);
    _ranks = loadOutboundRanks(widget.database, _range,
        merchants: _merchants, filter: _active, parent: _parent);
    _midnight?.cancel();
    if (_filter.time.period.index >= RankPeriod.today.index &&
        _filter.time.period.index < RankPeriod.fixedYear.index) {
      _midnight =
          Timer(DateTime(now.year, now.month, now.day + 1).difference(now), () {
        if (mounted) setState(_reload);
      });
    }
  }

  @override
  void didUpdateWidget(DesktopOutboundRanking old) {
    super.didUpdateWidget(old);
    if (old.store != widget.store ||
        old.preferenceKey != widget.preferenceKey) {
      _ready = false;
      _parent = null;
      _merchants = widget.merchantsFirst;
      _search.clear();
      _ranks = null;
      _restore();
    } else if (old.revision != widget.revision ||
        old.database != widget.database ||
        old.range != widget.range && _filter.time.period == RankPeriod.follow) {
      _reload();
    }
  }

  Future<void> _apply(RankFilter next) async {
    if (!mounted) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      if (_parent != null &&
          (next.metric == RankMetric.coverage &&
                  next.metric != _filter.metric ||
              next.minimum != _filter.minimum ||
              (_merchants ? next.codes : next.merchants).isNotEmpty &&
                  !(_merchants ? next.codes : next.merchants)
                      .contains(_parent))) {
        _parent = null;
        _merchants = widget.merchantsFirst;
        _search.clear();
      }
      _filter = next;
      _reload();
    });
    try {
      await widget.store?.write(widget.preferenceKey, next.encode());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('筛选已生效，未能保存')));
      }
    }
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _open(String? id, [String? name]) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _parent = id;
      _parentName = name;
      _merchants = id == null ? widget.merchantsFirst : !_merchants;
      _search.clear();
      _reload();
    });
  }

  Future<void> _sources(BuildContext row, OutboundRank rank) async {
    final merchant = _merchants ? rank.id : _parent!;
    final code = _merchants ? _parent! : rank.id;
    final box = context.findRenderObject()! as RenderBox;
    final card = box.localToGlobal(Offset.zero) & box.size;
    final top =
        (row.findRenderObject()! as RenderBox).localToGlobal(Offset.zero).dy;
    final db = widget.database, filter = _active, range = _range;
    var offset = 0;
    Future<List<OutboundSource>> page() =>
        loadOutboundSources(db, range, merchant, code,
            filter: filter, offset: offset);
    var sources = page();
    final reverse = await showDialog<bool>(
        context: context,
        barrierColor: Colors.black12,
        builder: (context) => LayoutBuilder(builder: (context, bounds) {
              final width = math.min(392.0, bounds.maxWidth - 32);
              final height = math.min(400.0, bounds.maxHeight - 32);
              final left = card.right + 8 + width <= bounds.maxWidth - 8
                  ? card.right + 8
                  : card.left - 8 - width >= 8
                      ? card.left - 8 - width
                      : (bounds.maxWidth - width) / 2;
              return Stack(children: [
                Positioned(
                    left: left,
                    top: top.clamp(8.0, bounds.maxHeight - height - 8),
                    width: width,
                    child: Material(
                        key: const ValueKey('outbound-sources'),
                        shape: RoundedRectangleBorder(
                            side: BorderSide(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant),
                            borderRadius: BorderRadius.circular(12)),
                        color: Theme.of(context).colorScheme.surface,
                        child: ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: height),
                            child: ListView(
                                shrinkWrap: true,
                                padding: const EdgeInsets.all(16),
                                children: [
                                  Row(children: [
                                    Expanded(
                                        child: Text('出库明细',
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium)),
                                    IconButton(
                                        tooltip: '关闭',
                                        onPressed: () => Navigator.pop(context),
                                        icon: const Icon(Icons.close, size: 18))
                                  ]),
                                  Text('${_label(merchant)} · $code',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall),
                                  Text(desktopRangeText(range),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall),
                                  Align(
                                      alignment: Alignment.centerLeft,
                                      child: TextButton.icon(
                                          onPressed: () =>
                                              Navigator.pop(context, true),
                                          icon: const Icon(Icons.swap_horiz,
                                              size: 18),
                                          label: Text(_merchants
                                              ? '查看该商家的产品榜'
                                              : '查看该产品的商家榜'))),
                                  StatefulBuilder(
                                      builder: (context, refresh) =>
                                          FutureBuilder<List<OutboundSource>>(
                                              future: sources,
                                              builder: (context, s) {
                                                if (s.hasError) {
                                                  return const Text(
                                                      '出库明细读取失败，请关闭后重试');
                                                }
                                                if (s.connectionState !=
                                                        ConnectionState.done ||
                                                    !s.hasData) {
                                                  return const LinearProgressIndicator();
                                                }
                                                if (s.data!.isEmpty) {
                                                  return const Text('暂无出库明细');
                                                }
                                                return Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      for (final source
                                                          in s.data!.take(
                                                              sourcePageSize)) ...[
                                                        const Divider(),
                                                        Text(
                                                            '${desktopDate(source.date)} · 运单 ${source.waybill}'),
                                                        Text(
                                                            '批号 ${source.batch}   ${_number(source.boxes)} 箱 · ${_number(source.pieces)} 件',
                                                            style: Theme.of(
                                                                    context)
                                                                .textTheme
                                                                .bodySmall)
                                                      ],
                                                      if (offset > 0 ||
                                                          s.data!.length >
                                                              sourcePageSize)
                                                        Wrap(children: [
                                                          for (final step in [
                                                            -1,
                                                            1
                                                          ])
                                                            TextButton(
                                                                onPressed: (step < 0
                                                                        ? offset >
                                                                            0
                                                                        : s.data!.length >
                                                                            sourcePageSize)
                                                                    ? () =>
                                                                        refresh(
                                                                            () {
                                                                          offset +=
                                                                              step * sourcePageSize;
                                                                          sources =
                                                                              page();
                                                                          Scrollable.of(context)
                                                                              .position
                                                                              .jumpTo(0);
                                                                        })
                                                                    : null,
                                                                child: Text(
                                                                    step < 0
                                                                        ? '上一页'
                                                                        : '下一页'))
                                                        ])
                                                    ]);
                                              }))
                                ]))))
              ]);
            }));
    if (mounted && reverse == true) _open(rank.id, rank.name);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<OutboundRank>>(
      future: _ranks,
      builder: (context, s) {
        if (s.hasError) {
          return Center(
              child: TextButton(
                  onPressed: widget.retry, child: const Text('读取失败，点击重试')));
        }
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final ranks = s.data!;
        final total = _metric.additive
            ? ranks.fold<num>(0, (n, r) => n + r.quantity)
            : ranks.firstOrNull?.quantity ?? 0;
        final productName = _merchants && _parent != null ? _parentName : null;
        final parentLabel = [
          if (_parent != null) _label(_parent!),
          if (productName != null && productName.isNotEmpty) productName,
          _merchants ? '商家榜' : '产品码榜'
        ].join(' · ');
        final query = _search.text.trim().toLowerCase();
        final visible = (_filter.limit == 0 ? ranks : ranks.take(_filter.limit))
            .indexed
            .where((e) => query.isNotEmpty
                ? _label(e.$2.id).toLowerCase().contains(query) ||
                    e.$2.name.toLowerCase().contains(query)
                : true)
            .toList();
        final theme = Theme.of(context), c = theme.colorScheme;
        final accent = _merchants ? c.primary : c.tertiary;
        final count =
            _merchants ? '${ranks.length} 家商家' : '${ranks.length} 个产品码';
        return Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: LayoutBuilder(builder: (context, b) {
                  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                  final narrow = b.maxWidth < 340 * scale;
                  final inset = b.maxWidth < 280 ? 6.0 : 14.0;
                  final field = TextField(
                      controller: _search,
                      style: theme.textTheme.bodySmall,
                      onChanged: (_) {
                        if (_scroll.hasClients) _scroll.jumpTo(0);
                        setState(() {});
                      },
                      onSubmitted: (_) {
                        if (_parent == null && visible.isNotEmpty) {
                          _open(visible.first.$2.id, visible.first.$2.name);
                        }
                      },
                      decoration: InputDecoration(
                          hintText: _merchants ? '搜索商家' : '搜索产品码或品名',
                          hintMaxLines: 1,
                          prefixIcon: const Icon(Icons.search, size: 18),
                          prefixIconConstraints:
                              const BoxConstraints(minWidth: 34),
                          suffixIcon: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清空搜索',
                                  onPressed: () => setState(_search.clear),
                                  icon: const Icon(Icons.close, size: 16)),
                          suffixIconConstraints:
                              const BoxConstraints(minWidth: 32, minHeight: 32),
                          contentPadding: const EdgeInsets.symmetric(
                              vertical: 10, horizontal: 4),
                          enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9),
                              borderSide:
                                  BorderSide(color: c.outlineVariant))));
                  final switcher = Material(
                      color: c.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(9),
                      child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Wrap(children: [
                            for (final metric in [
                              RankMetric.boxes,
                              RankMetric.pieces
                            ])
                              TextButton(
                                  style: TextButton.styleFrom(
                                      minimumSize: const Size(0, 32),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 6),
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(7)),
                                      backgroundColor:
                                          _metric == metric ? accent : null,
                                      foregroundColor: _metric == metric
                                          ? (_merchants
                                              ? c.onPrimary
                                              : c.onTertiary)
                                          : c.onSurfaceVariant),
                                  onPressed: () =>
                                      _apply(_filter.copy(metric: metric)),
                                  child: Semantics(
                                      selected: _metric == metric,
                                      child: Text(metric.title)))
                          ])));
                  final header = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        RankingTools(
                            db: widget.database,
                            filter: _filter,
                            range: _range,
                            merchants: widget.merchantsFirst,
                            detail: _parent != null,
                            onChange: _apply),
                        if (_parent != null)
                          Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              children: [
                                TextButton.icon(
                                    onPressed: () => _open(null),
                                    icon:
                                        const Icon(Icons.arrow_back, size: 17),
                                    label: const Text('总榜')),
                                Text(parentLabel,
                                    style: theme.textTheme.titleMedium)
                              ]),
                        Padding(
                            padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                            child: Wrap(
                                spacing: 10,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                      _metric.additive
                                          ? '累计出库'
                                          : '榜首${_metric.label(_merchants)}',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                              color: c.onSurfaceVariant)),
                                  Text('${_number(total)} $_unit',
                                      style: TextStyle(
                                          color: accent,
                                          fontSize: 23,
                                          height: 1.35,
                                          fontWeight: FontWeight.bold)),
                                  Text(count,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(color: c.onSurfaceVariant))
                                ])),
                        if (narrow) ...[
                          field,
                          const SizedBox(height: 6),
                          Align(
                              alignment: Alignment.centerLeft, child: switcher)
                        ] else
                          Row(children: [
                            Expanded(child: field),
                            const SizedBox(width: 12),
                            switcher
                          ]),
                        const SizedBox(height: 12)
                      ]);
                  final pin = b.maxHeight >= 450 * scale &&
                      !narrow &&
                      _parent == null &&
                      _filter.merchants.isEmpty &&
                      _filter.codes.isEmpty &&
                      _filter.batches.isEmpty &&
                      _filter.minimum == 0 &&
                      _filter.limit == 0 &&
                      _metric.additive;
                  final list = ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: Scrollbar(
                          controller: _scroll,
                          thumbVisibility: true,
                          thickness: 5,
                          child: ListView.builder(
                              controller: _scroll,
                              primary: false,
                              padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
                              itemCount:
                                  math.max(visible.length, 1) + (pin ? 0 : 1),
                              itemBuilder: (row, i) {
                                if (!pin && i == 0) return header;
                                if (visible.isEmpty) {
                                  return Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 24),
                                      child: Center(
                                          child: Text(query.isNotEmpty
                                              ? '没有匹配的结果'
                                              : _filter.minimum > 0 ||
                                                      _filter.merchants
                                                          .isNotEmpty ||
                                                      _filter
                                                          .codes.isNotEmpty ||
                                                      _filter.batches.isNotEmpty
                                                  ? '没有符合条件的出库记录'
                                                  : '所选日期暂无出库记录')));
                                }
                                final (index, r) = visible[pin ? i : i - 1];
                                return _RankRow(
                                    rank: r,
                                    index: index,
                                    total: _metric.additive ? total : null,
                                    maximum: ranks.first.quantity,
                                    accent: accent,
                                    unit: _unit,
                                    narrow: narrow,
                                    action: _parent == null
                                        ? (_) => _open(r.id, r.name)
                                        : (context) => _sources(context, r));
                              })));
                  return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: pin
                          ? Column(children: [
                              Padding(
                                  padding:
                                      EdgeInsets.symmetric(horizontal: inset),
                                  child: header),
                              Expanded(child: list)
                            ])
                          : list);
                })));
      });
}

class _RankRow extends StatelessWidget {
  const _RankRow(
      {required this.rank,
      required this.index,
      required this.total,
      required this.maximum,
      required this.unit,
      required this.narrow,
      required this.accent,
      required this.action});
  final OutboundRank rank;
  final int index;
  final num maximum;
  final num? total;
  final String unit;
  final bool narrow;
  final Color accent;
  final ValueChanged<BuildContext> action;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final percent = total == null
        ? null
        : total == 0
            ? '0%'
            : rank.quantity > 0 && rank.quantity * 2000 < total!
                ? '<0.1%'
                : '${(100 * rank.quantity / total!).toStringAsFixed(1)}%';
    final number = '${_number(rank.quantity)} $unit';
    final title = Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(_label(rank.id), style: theme.textTheme.titleMedium),
          if (rank.name.isNotEmpty)
            Text(rank.name,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: c.onSurfaceVariant)),
        ]);
    final amount = Text(number,
        textAlign: TextAlign.end,
        style: theme.textTheme.titleMedium?.copyWith(
            color: index == 0 ? accent : c.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()]));
    final medal = [
      const Color(0xfff4bc47),
      const Color(0xffc4d1e0),
      const Color(0xffe6a67d)
    ];
    final badge = Container(
        alignment: Alignment.center,
        constraints: BoxConstraints(minHeight: 26 * scale),
        width: (index < 99 ? 26 : 40) * scale,
        decoration: index >= 3
            ? null
            : BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.lerp(medal[index], Colors.white, .54)!,
                      medal[index]
                    ]),
                border: Border.all(color: medal[index], width: 1.5)),
        child: Text('${index + 1}',
            style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color:
                    index < 3 ? const Color(0xff3c3027) : c.onSurfaceVariant)));
    return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
            color: index == 0
                ? Color.alphaBlend(accent.withValues(alpha: .09), c.surface)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => action(context),
                child: Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: narrow ? 4 : 10, vertical: 9),
                    child: Row(children: [
                      badge,
                      SizedBox(width: narrow ? 6 : 12),
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                            if (narrow || number.length > 11) ...[
                              title,
                              amount
                            ] else
                              Row(children: [
                                Expanded(child: title),
                                const SizedBox(width: 8),
                                amount
                              ]),
                            const SizedBox(height: 4),
                            LayoutBuilder(
                                builder: (context, bounds) => Row(children: [
                                      Expanded(
                                          child: TweenAnimationBuilder<double>(
                                              duration:
                                                  MediaQuery.disableAnimationsOf(context)
                                                      ? Duration.zero
                                                      : const Duration(
                                                          milliseconds: 220),
                                              curve: Curves.easeOutCubic,
                                              tween: Tween(
                                                  begin: 0,
                                                  end: maximum > 0
                                                      ? rank.quantity / maximum
                                                      : 0),
                                              builder: (context, value, _) => ExcludeSemantics(
                                                  child: LinearProgressIndicator(
                                                      value: value,
                                                      minHeight: 6,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              6),
                                                      color: accent.withValues(
                                                          alpha: index == 0
                                                              ? 1
                                                              : .75),
                                                      backgroundColor:
                                                          Colors.transparent)))),
                                      if (percent != null)
                                        SizedBox(
                                            width: math.min(
                                                62 * scale, bounds.maxWidth),
                                            child: Text(percent,
                                                textAlign: TextAlign.end,
                                                style: TextStyle(
                                                    color: c.onSurfaceVariant,
                                                    fontSize: 13,
                                                    height: 1.25,
                                                    fontFeatures: const [
                                                      FontFeature
                                                          .tabularFigures()
                                                    ])))
                                    ]))
                          ])),
                      if (!narrow) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.chevron_right,
                            size: 18, color: c.onSurfaceVariant)
                      ]
                    ])))));
  }
}
