import 'dart:convert';
import 'package:flutter/material.dart' show DateTimeRange;
import 'desktop_dates.dart';

enum RankPeriod {
  follow('跟随工作台'),
  all('全部记录'),
  today('今天'),
  yesterday('昨天'),
  week('本周'),
  lastWeek('上周'),
  month('本月'),
  lastMonth('上月'),
  quarter('本季度'),
  lastQuarter('上季度'),
  year('今年'),
  lastYear('去年'),
  days7('近7天', 7),
  days30('近30天', 30),
  days90('近90天', 90),
  days180('近180天', 180),
  days365('近365天', 365),
  fixedYear('年度'),
  fixedQuarter('季度'),
  fixedMonth('月份'),
  fixedWeek('指定周'),
  custom('自定义');

  const RankPeriod(this.title, [this.days]);
  final String title;
  final int? days;
}

enum RankMetric {
  boxes('箱数', '箱'),
  pieces('件数', '件'),
  orders('订单数', '单'),
  days('出库天数', '天'),
  coverage('覆盖数', '种'),
  average('平均每单', '箱/单');

  const RankMetric(this.title, this.unit);
  final String title, unit;
  bool get additive => this == boxes || this == pieces;
  String label(bool merchants) =>
      this == coverage ? (merchants ? '产品种类' : '覆盖商家数') : title;
  String suffix(bool merchants) => this == coverage && !merchants ? '家' : unit;
}

class RankTime {
  const RankTime([this.period = RankPeriod.follow, this.anchor, this.end]);
  final RankPeriod period;
  final DateTime? anchor, end;

  DateTimeRange? resolve(DateTimeRange dashboard, DateTime now) {
    final d = desktopDay(now);
    final a = anchor ?? d;
    DateTime day(int offset) => DateTime(d.year, d.month, d.day + offset);
    DateTimeRange span(DateTime start, [DateTime? last]) =>
        DateTimeRange(start: start, end: last ?? d);
    DateTimeRange months(int first, int length) =>
        span(DateTime(a.year, first), DateTime(a.year, first + length, 0));
    final q = (a.month - 1) ~/ 3 * 3 + 1;
    final monday = 1 - d.weekday;
    return switch (period) {
      RankPeriod.follow => dashboard,
      RankPeriod.all => null,
      RankPeriod.today => span(d),
      RankPeriod.yesterday => span(day(-1), day(-1)),
      RankPeriod.week => span(day(monday)),
      RankPeriod.lastWeek => span(day(monday - 7), day(monday - 1)),
      RankPeriod.month => span(DateTime(d.year, d.month)),
      RankPeriod.lastMonth => months(d.month - 1, 1),
      RankPeriod.quarter => span(DateTime(d.year, q)),
      RankPeriod.lastQuarter => months(q - 3, 3),
      RankPeriod.year => span(DateTime(d.year)),
      RankPeriod.lastYear => span(DateTime(d.year - 1), DateTime(d.year, 1, 0)),
      RankPeriod.fixedYear => months(1, 12),
      RankPeriod.fixedQuarter => months(q, 3),
      RankPeriod.fixedMonth => months(a.month, 1),
      RankPeriod.fixedWeek => span(
          DateTime(a.year, a.month, a.day + 1 - a.weekday),
          DateTime(a.year, a.month, a.day + 7 - a.weekday)),
      RankPeriod.custom => span(a, end ?? a),
      _ => span(day(1 - period.days!))
    };
  }

  int? get stepMonths => switch (period) {
        RankPeriod.year || RankPeriod.lastYear || RankPeriod.fixedYear => 12,
        RankPeriod.quarter ||
        RankPeriod.lastQuarter ||
        RankPeriod.fixedQuarter =>
          3,
        RankPeriod.month || RankPeriod.lastMonth || RankPeriod.fixedMonth => 1,
        RankPeriod.week || RankPeriod.lastWeek || RankPeriod.fixedWeek => 0,
        _ => null
      };
  RankTime shift(DateTime start, int direction) {
    final n = stepMonths!;
    if (n == 0) {
      return RankTime(RankPeriod.fixedWeek,
          DateTime(start.year, start.month, start.day + 7 * direction));
    }
    return RankTime(
        switch (n) {
          12 => RankPeriod.fixedYear,
          3 => RankPeriod.fixedQuarter,
          _ => RankPeriod.fixedMonth
        },
        DateTime(start.year, start.month + n * direction));
  }

  String get label => switch (period) {
        RankPeriod.fixedYear => '${anchor!.year}年',
        RankPeriod.fixedQuarter =>
          '${anchor!.year}年第${(anchor!.month - 1) ~/ 3 + 1}季度',
        RankPeriod.fixedMonth => '${anchor!.year}年${anchor!.month}月',
        RankPeriod.fixedWeek => '${desktopDate(anchor!)} 所在周',
        RankPeriod.custom =>
          desktopRangeText(DateTimeRange(start: anchor!, end: end!)),
        _ => period.title
      };
}

class RankFilter {
  const RankFilter(
      {this.time = const RankTime(),
      this.metric = RankMetric.boxes,
      this.merchants = const {},
      this.codes = const {},
      this.batches = const {},
      this.limit = 0,
      this.minimum = 0});
  final RankTime time;
  final RankMetric metric;
  final Set<String> merchants, codes, batches;
  final int limit, minimum;
  static const limits = [0, 5, 10, 20, 50];
  RankFilter copy(
          {RankTime? time,
          RankMetric? metric,
          Set<String>? merchants,
          Set<String>? codes,
          Set<String>? batches,
          int? limit,
          int? minimum}) =>
      RankFilter(
          time: time ?? this.time,
          metric: metric ?? this.metric,
          merchants: merchants ?? this.merchants,
          codes: codes ?? this.codes,
          batches: batches ?? this.batches,
          limit: limit ?? this.limit,
          minimum: minimum ??
              (metric != null && metric != this.metric ? 0 : this.minimum));
  String encode() => jsonEncode({
        'period': time.period.name,
        'start': time.anchor?.toIso8601String(),
        'end': time.end?.toIso8601String(),
        'metric': metric.name,
        'merchants': merchants.toList(),
        'codes': codes.toList(),
        'batches': batches.toList(),
        'limit': limit,
        'minimum': minimum
      });
  factory RankFilter.decode(String raw) {
    final m = jsonDecode(raw) as Map;
    final period = RankPeriod.values.byName(m['period']);
    final a = DateTime.tryParse(m['start'] ?? ''),
        end = DateTime.tryParse(m['end'] ?? '');
    if (period.index >= RankPeriod.fixedYear.index && a == null ||
        period == RankPeriod.custom && (end == null || end.isBefore(a!))) {
      throw const FormatException('日期无效');
    }
    Set<String> values(String name) => (m[name] as List).cast<String>().toSet();
    return RankFilter(
        time: RankTime(period, a, end),
        metric: RankMetric.values.byName(m['metric']),
        merchants: values('merchants'),
        codes: values('codes'),
        batches: values('batches'),
        limit: limits.contains(m['limit']) ? m['limit'] : 0,
        minimum: m['minimum'] as int);
  }
}
