import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'desktop_dates.dart';
import 'outbound_ranking_data.dart';

String _number(int n) => n
    .toString()
    .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
String _label(String id) => id.isEmpty ? '未记录商家' : id;

class DesktopOutboundRanking extends StatefulWidget {
  const DesktopOutboundRanking(
      {super.key,
      required this.merchantsFirst,
      required this.database,
      required this.pairs,
      required this.range,
      required this.retry});
  final bool merchantsFirst;
  final AppDatabase database;
  final Future<List<OutboundPair>> pairs;
  final DateTimeRange range;
  final VoidCallback retry;
  @override
  State<DesktopOutboundRanking> createState() => _RankingState();
}

class _RankingState extends State<DesktopOutboundRanking> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  bool _pieces = false, _all = false;
  String? _parent;
  late bool _merchants = widget.merchantsFirst;
  String get _unit => _pieces ? '件' : '箱';

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _open(String? id) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _parent = id;
      _merchants = id == null ? widget.merchantsFirst : !_merchants;
      _search.clear();
      _all = false;
    });
  }

  Future<void> _sources(BuildContext row, OutboundRank rank) async {
    final merchant = _merchants ? rank.id : _parent!;
    final code = _merchants ? _parent! : rank.id;
    final box = context.findRenderObject()! as RenderBox;
    final card = box.localToGlobal(Offset.zero) & box.size;
    final top =
        (row.findRenderObject()! as RenderBox).localToGlobal(Offset.zero).dy;
    final sources =
        loadOutboundSources(widget.database, widget.range, merchant, code);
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
                                  Text(desktopRangeText(widget.range),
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
                                  FutureBuilder<List<OutboundSource>>(
                                      future: sources,
                                      builder: (context, s) {
                                        if (s.hasError) {
                                          return const Text('出库明细读取失败，请关闭后重试');
                                        }
                                        if (!s.hasData) {
                                          return const LinearProgressIndicator();
                                        }
                                        if (s.data!.isEmpty) {
                                          return const Text('暂无出库明细');
                                        }
                                        return Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              for (final source in s.data!) ...[
                                                const Divider(),
                                                Text(
                                                    '${desktopDate(source.date)} · 运单 ${source.waybill}'),
                                                Text(
                                                    '批号 ${source.batch}   ${_number(source.boxes)} 箱 · ${_number(source.pieces)} 件',
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall)
                                              ]
                                            ]);
                                      })
                                ]))))
              ]);
            }));
    if (mounted && reverse == true) _open(rank.id);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<OutboundPair>>(
      future: widget.pairs,
      builder: (context, s) {
        if (s.hasError) {
          return Center(
              child: TextButton(
                  onPressed: widget.retry, child: const Text('读取失败，点击重试')));
        }
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final ranks = rankOutbound(s.data!,
            merchants: _merchants, pieces: _pieces, parent: _parent);
        final total = ranks.fold<int>(0, (n, r) => n + r.quantity);
        final productName = _merchants && _parent != null
            ? s.data!.where((p) => p.code == _parent).firstOrNull?.name
            : null;
        final parentLabel = [
          if (_parent != null) _label(_parent!),
          if (productName != null && productName.isNotEmpty) productName,
          _merchants ? '商家榜' : '产品码榜'
        ].join(' · ');
        final query = _search.text.trim().toLowerCase();
        final visible = ranks.indexed
            .where((e) => query.isNotEmpty
                ? _label(e.$2.id).toLowerCase().contains(query) ||
                    e.$2.name.toLowerCase().contains(query)
                : _all || e.$1 < 5)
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
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) {
                        if (_parent == null && visible.isNotEmpty) {
                          _open(visible.first.$2.id);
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
                            for (final pieces in [false, true])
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
                                          _pieces == pieces ? accent : null,
                                      foregroundColor: _pieces == pieces
                                          ? (_merchants
                                              ? c.onPrimary
                                              : c.onTertiary)
                                          : c.onSurfaceVariant),
                                  onPressed: () =>
                                      setState(() => _pieces = pieces),
                                  child: Semantics(
                                      selected: _pieces == pieces,
                                      child: Text(pieces ? '件数' : '箱数')))
                          ])));
                  return ListView.builder(
                      controller: _scroll,
                      primary: false,
                      padding:
                          EdgeInsets.symmetric(horizontal: inset, vertical: 12),
                      itemCount: visible.length + 2,
                      itemBuilder: (row, i) {
                        if (i == 0) {
                          return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_parent != null)
                                  Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 8,
                                      children: [
                                        TextButton.icon(
                                            onPressed: () => _open(null),
                                            icon: const Icon(Icons.arrow_back,
                                                size: 17),
                                            label: const Text('总榜')),
                                        Text(parentLabel,
                                            style: theme.textTheme.titleMedium)
                                      ]),
                                Padding(
                                    padding:
                                        const EdgeInsets.fromLTRB(6, 0, 6, 12),
                                    child: Wrap(
                                        spacing: 10,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text('累计出库',
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                      color:
                                                          c.onSurfaceVariant)),
                                          Text('${_number(total)} $_unit',
                                              style: TextStyle(
                                                  color: accent,
                                                  fontSize: 23,
                                                  height: 1.35,
                                                  fontWeight: FontWeight.bold)),
                                          Text(count,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                      color:
                                                          c.onSurfaceVariant))
                                        ])),
                                if (narrow) ...[
                                  field,
                                  const SizedBox(height: 6),
                                  Align(
                                      alignment: Alignment.centerLeft,
                                      child: switcher)
                                ] else
                                  Row(children: [
                                    Expanded(child: field),
                                    const SizedBox(width: 12),
                                    switcher
                                  ]),
                                const SizedBox(height: 12)
                              ]);
                        }
                        if (i > visible.length) {
                          if (visible.isEmpty) {
                            return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 24),
                                child: Center(
                                    child: Text(query.isEmpty
                                        ? '所选日期暂无出库记录'
                                        : '没有匹配的结果')));
                          }
                          if (query.isNotEmpty || ranks.length <= 5) {
                            return const SizedBox.shrink();
                          }
                          return TextButton.icon(
                              onPressed: () {
                                if (_all) _scroll.jumpTo(0);
                                setState(() => _all = !_all);
                              },
                              icon: Icon(
                                  _all ? Icons.expand_less : Icons.expand_more,
                                  size: 18),
                              label: Text(_all ? '收起' : '查看全部 $count'));
                        }
                        final (index, r) = visible[i - 1];
                        return _RankRow(
                            rank: r,
                            index: index,
                            total: total,
                            maximum: ranks.first.quantity,
                            accent: accent,
                            unit: _unit,
                            narrow: narrow,
                            action: _parent == null
                                ? (_) => _open(r.id)
                                : (context) => _sources(context, r));
                      });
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
  final int index, total, maximum;
  final String unit;
  final bool narrow;
  final Color accent;
  final ValueChanged<BuildContext> action;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final percent = total == 0
        ? '0%'
        : '${(100 * rank.quantity / total).toStringAsFixed(1)}%';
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
                                                    FontFeature.tabularFigures()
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
