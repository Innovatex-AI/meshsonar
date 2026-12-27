// What a repeater's card in My repeaters draws (Andy 12-26: "on the card, not hid behind a bunch of clicks"): battery over time, packets
// passed on per day, the hours it was heard, then neighbors and its share of the region. Website twin:
// src/components/analyzer/repeater-facts/repeater-facts.tsx. Words come from the card; this file lays them out and draws.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/time_format.dart';
import '../../core/v1/repeater_cards.dart';
import '../design/adaptive_tiles.dart' show largeAccessibilityText;
import '../theme.dart';
import '../region/region_common.dart' show groupInt;
import '../../core/v1/repeater_facts.dart' show FactDay;

/// (label, value, lines under it); an empty value is not known.
typedef CardFigure = ({String label, String value, List<String> lines});

class RepeaterGraphs extends StatelessWidget {
  final CardFigure battery, passedOn, heard, neighbors, share;
  final List<FactDay> days;
  final RepeaterCardSeries? series;
  const RepeaterGraphs({super.key, required this.battery, required this.passedOn, required this.heard, required this.neighbors, required this.share, this.days = const [], this.series});

  @override
  Widget build(BuildContext context) {
    final s = series, line = s?.battery ?? const <(DateTime, int)>[], hours = s?.hours ?? const <int?>[];
    final parts = [
      _Part(battery, chart: line.length < 2 ? null : BatteryLine(line)),
      _Part(passedOn, chart: days.length < 2 || days.every((d) => d.relayed == 0) ? null : DayColumns(days)),
      _Part(heard, chart: hours.any((n) => (n ?? 0) > 0) ? HourStrip(hours) : null),
      _Part(neighbors),
      _Part(share),
    ];
    const gap = SizedBox(height: Gap.l);
    Widget pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: Gap.m), Expanded(child: b)]);
    if (largeAccessibilityText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final (i, p) in parts.indexed) ...[if (i > 0) gap, p]]);
    }
    return LayoutBuilder(
      builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (box.maxWidth >= 520) pair(parts[0], parts[1]) else ...[parts[0], gap, parts[1]],
        gap,
        parts[2],
        gap,
        pair(parts[3], parts[4]),
      ]),
    );
  }
}

class _Part extends StatelessWidget {
  final CardFigure f;
  final Widget? chart;
  const _Part(this.f, {this.chart});
  @override
  Widget build(BuildContext context) {
    final muted = _muted(context);
    return SizedBox(
      width: double.infinity,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MergeSemantics(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(f.label, style: muted),
            if (f.value.isNotEmpty) Text(f.value, style: numberStyle(context, size: 18)),
            for (final l in f.lines) Text(l, style: muted),
          ]),
        ),
        if (chart != null) Padding(padding: const EdgeInsets.only(top: Gap.s), child: chart),
      ]),
    );
  }
}

TextStyle? _muted(BuildContext context) {
  final t = Theme.of(context);
  return t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
}

class _Paint extends CustomPainter {
  final Object data;
  final void Function(Canvas, Size) draw;
  const _Paint(this.data, this.draw);
  @override
  void paint(Canvas canvas, Size size) => draw(canvas, size);
  @override
  bool shouldRepaint(_Paint old) => old.data != data;
}

Widget _canvas(double height, Object data, void Function(Canvas, Size) draw) =>
    SizedBox(width: double.infinity, height: height, child: CustomPaint(painter: _Paint(data, draw)));

String _volts(int mv) => '${(mv / 1000).toStringAsFixed(2)} V';

/// Battery over time. At least 0.2 V from bottom to top, as on the website, so the last digit of a steady battery does not look like a fall.
/// The words beside it are the ends of that scale.
class BatteryLine extends StatelessWidget {
  final List<(DateTime, int)> points;
  const BatteryLine(this.points, {super.key});
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary, small = _muted(context);
    final mv = [for (final p in points) p.$2], low = mv.reduce(math.min), high = mv.reduce(math.max);
    final t0 = points.first.$1, t1 = points.last.$1, all = math.max(1, t1.difference(t0).inSeconds);
    final mid = (low + high) / 2, span = math.max(200, high - low) * 1.0;
    final oneDay = dateOnly(t0) == dateOnly(t1);
    String end(DateTime t) => oneDay ? shortDateTime(t, showZone: false) : dateOnly(t, year: false);
    return Semantics(
      label: 'Battery, ${points.length} readings from ${end(t0)} to ${end(t1)}: lowest ${_volts(low)}, highest ${_volts(high)}',
      excludeSemantics: true,
      child: Column(children: [
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: _canvas(56, (points, color), (c, s) {
                final pts = [for (final p in points) Offset(3 + (s.width - 6) * p.$1.difference(t0).inSeconds / all, 4 + (s.height - 8) * (0.5 - (p.$2 - mid) / span))];
                c.drawPath(
                    Path()..addPolygon(pts, false),
                    Paint()
                      ..color = color
                      ..strokeWidth = 2
                      ..strokeJoin = StrokeJoin.round
                      ..style = PaintingStyle.stroke);
                if (pts.length <= 14) {
                  for (final p in pts) {
                    c.drawCircle(p, 3, Paint()..color = color);
                  }
                }
              }),
            ),
            const SizedBox(width: Gap.s),
            Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(_volts((mid + span / 2).round()), style: small), Text(_volts((mid - span / 2).round()), style: small)]),
          ]),
        ),
        const SizedBox(height: Gap.xs),
        _Ends([end(t0), end(t1)]),
      ]),
    );
  }
}

/// Words under a chart, spread from its left edge to its right one.
class _Ends extends StatelessWidget {
  final List<String> words;
  const _Ends(this.words);
  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        for (final w in words) Flexible(child: Text(w, style: _muted(context), maxLines: 1, overflow: TextOverflow.fade, softWrap: false)),
      ]);
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Packets passed on, one bar a day, the last one today.
class DayColumns extends StatelessWidget {
  final List<FactDay> days;
  const DayColumns(this.days, {super.key});
  @override
  Widget build(BuildContext context) {
    final large = largeAccessibilityText(context), color = Theme.of(context).colorScheme.primary, top = math.max(1, days.map((d) => d.relayed).reduce(math.max));
    String word(int i) => i == days.length - 1 ? 'Today' : _weekdays[days[i].day.weekday - 1];
    return Semantics(
      label: 'Passed on each day: ${[for (var i = 0; i < days.length; i++) '${word(i)} ${groupInt(days[i].relayed)}'].join(', ')}',
      excludeSemantics: true,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final (i, d) in days.indexed) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: Column(children: [
              Container(height: d.relayed > 0 ? math.max(2, 56 * d.relayed / top) : 0, decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(2)))),
              const SizedBox(height: Gap.xs),
              Text(large ? word(i).substring(0, 1) : word(i), style: _muted(context), maxLines: 1, softWrap: false, overflow: TextOverflow.visible),
            ]),
          ),
        ],
      ]),
    );
  }
}

/// The last 168 hours: the taller, the more packets; a short gray step is an hour it was not heard, a gap one in which nothing was.
class HourStrip extends StatelessWidget {
  final List<int?> hours;
  const HourStrip(this.hours, {super.key});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, large = largeAccessibilityText(context);
    return Semantics(
      label: 'Packets heard in each of the last ${hours.length} hours',
      excludeSemantics: true,
      child: Column(children: [
        _canvas(36, (hours, cs.primary, cs.outline), (c, s) {
          final top = math.max(1, hours.fold<int>(0, (m, n) => math.max(m, n ?? 0))), w = s.width / hours.length;
          for (final (i, n) in hours.indexed) {
            if (n == null) continue;
            final h = n > 0 ? math.max(6.0, math.sqrt(n / top) * s.height) : 2.0;
            c.drawRect(Rect.fromLTWH(i * w + w * 0.1, s.height - h, w * 0.8, h), Paint()..color = n > 0 ? cs.primary : cs.outline);
          }
        }),
        const SizedBox(height: Gap.xs),
        _Ends(large ? const ['7 days ago', 'Now'] : const ['7 days ago', '5 days', '3 days', '1 day', 'Now']),
      ]),
    );
  }
}
