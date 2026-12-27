// The owner's facts drawn: five tiles first on a repeater's page (battery, last heard, passed on, neighbors, share of the region's
// traffic), then the hour grid, the traffic bars, what it carries and its share by day. Numbers and times only: no verdict, no advice.
// Website twin: `/nodes/:key`. Words: project "Repeater pages: facts, not advice" (Andy 12-26). Data: core/v1/repeater_facts.dart.
//
// Keys: 'fact-battery', 'fact-heard', 'fact-traffic', 'fact-neighbours', 'fact-share', 'fact-hours', 'fact-hours-pick', 'fact-traffic-chart',
// 'fact-carries', 'fact-share-days'.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/time_format.dart';
import '../../../core/units.dart' show Units;
import '../../../core/v1/insights_api.dart';
import '../../../core/v1/nodes_api.dart';
import '../../design/adaptive_tiles.dart' show largeAccessibilityText;
import '../../my_repeaters/my_repeaters_common.dart' show hubUrlOf;
import '../../region/region_common.dart' show groupInt;
import '../../theme.dart';
import '../packets/packet_ui.dart' show snrText;
import 'node_ui.dart' show readableName, trimNumber, voltsText;

// ---------------------------------------------------------------- words

/// 0.057 -> "5.7", 0.104 -> "10.4", 0 -> "0".
String sharePercent(double v) {
  final p = v.clamp(0.0, 1.0) * 100;
  return p > 0 && p < 0.05 ? 'under 0.1' : trimNumber(p, 1);
}

/// The same for a second line or a bar: whole numbers from 10 up.
String shareShort(double v) => v >= 0.0995 ? '${(v.clamp(0.0, 1.0) * 100).round()}%' : '${sharePercent(v)}%';

/// 1 -> "1st", 12 -> "12th", 23 -> "23rd".
String ordinal(int n) => '$n${n % 100 >= 11 && n % 100 <= 13 ? 'th' : switch (n % 10) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' }}';

String? hoursHeardText(RepeaterFacts f) {
  final h = f.hoursHeard7d, k = f.hoursKnown7d;
  if (h == null || k == null || k <= 0) return null;
  return h >= k && k >= 160 ? 'Heard every hour for 7 days' : 'Heard in ${groupInt(math.min(h, k))} of the last ${groupInt(k)} hours';
}

String sharedIdText(RepeaterFacts f) => 'Its 1-byte Short ID is also used by ${f.sharedOthers} other ${f.sharedOthers == 1 ? 'repeater' : 'repeaters'}.';

/// How many neighbors were seen in the last 2 days, and how many more were not; the first alone when the server does not tell them apart.
(int?, int?) neighbourCounts(RepeaterFacts f) {
  final n = f.neighbours, out = f.neighboursNotSeen2d;
  return n == null || out == null ? (n, null) : (math.max(0, n - out), out);
}

/// The neighbor count and the line under it, the same words everywhere. [heardAt]: when the repeater itself was last heard. One not heard
/// for 2 days has no neighbors now; the count is then what it had before.
(String?, String) neighbourWords(RepeaterFacts f, {DateTime? heardAt, DateTime? now}) {
  final n = f.neighbours, at = heardAt ?? f.lastHeardAt;
  if (at != null && (now ?? DateTime.now()).difference(at) > const Duration(hours: 48)) return ('None now', (n ?? 0) == 0 ? '' : '${groupInt(n!)} before it went quiet');
  if (n == null) return (null, 'Not known');
  if (n == 0) return ('0', 'None seen in 7 days');
  final (seen, unseen) = neighbourCounts(f);
  return (
    groupInt(seen!),
    unseen == null
        ? ''
        : unseen == 0
            ? 'All seen in the last 2 days'
            : '${groupInt(unseen)} ${seen == 0 ? '' : 'more '}not seen in 2 days',
  );
}

String rankText(RepeaterFacts f) => f.regionRank == null || f.regionRankOf == null ? '' : '${ordinal(f.regionRank!)} of ${groupInt(f.regionRankOf!)}';

/// "3.90 V, 27 h ago", or "No reading".
String batteryWords(RepeaterFacts f, {DateTime? now}) =>
    f.batteryMv == null ? 'No reading' : ['${(f.batteryMv! / 1000).toStringAsFixed(2)} V', if (f.batteryAt != null) relativeTime(f.batteryAt, now: now)].join(', ');

/// "386", or why there is no number.
String trafficWords(RepeaterFacts f) => f.heardOutside && f.relayed24h == null
    ? 'Not counted, none of our observers heard it'
    : f.trafficShared
        ? 'Not counted, its Short ID is shared'
        : f.relayed24h == null
            ? 'Not known'
            : groupInt(f.relayed24h!);

/// Asks the server for the facts of [nodeKey], again when it left figures out, and builds with them; null until they are there, and when
/// they do not come.
class RepeaterFactsLoader extends StatefulWidget {
  final String nodeKey;
  final Widget Function(BuildContext context, RepeaterFacts? facts) builder;
  const RepeaterFactsLoader({super.key, required this.nodeKey, required this.builder});

  @override
  State<RepeaterFactsLoader> createState() => _RepeaterFactsLoaderState();
}

class _RepeaterFactsLoaderState extends State<RepeaterFactsLoader> {
  RepeaterFacts? _facts;
  String? _asked;
  FactsRead? _read;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(RepeaterFactsLoader old) {
    super.didUpdateWidget(old);
    _load();
  }

  void _load() {
    final key = widget.nodeKey.toLowerCase();
    if (key == _asked) return;
    _asked = key;
    _facts = null;
    _read?.cancel();
    if (key.length != 64) return;
    // Offline, or a repeater the network does not know: the card keeps what it has.
    _read = FactsRead(nodesApiFactory(hubUrlOf(context)), key, (f) => setState(() => _facts = f));
  }

  @override
  void dispose() {
    _read?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _facts);
}

// ---------------------------------------------------------------- tiles

class FactTile extends StatelessWidget {
  final String title, value, unit;
  final List<String> lines;
  final Widget? chart;

  /// The value is words ("No reading"), not a number.
  final bool missing;
  const FactTile({super.key, required this.title, required this.value, this.unit = '', this.lines = const [], this.chart, this.missing = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return Semantics(
      container: true,
      label: [title, unit.isEmpty ? value : '$value $unit', ...lines].join(', '),
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(Gap.m),
        decoration: BoxDecoration(color: t.colorScheme.surface, borderRadius: BorderRadius.circular(Corners.card), border: Border.all(color: t.colorScheme.outlineVariant)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: t.textTheme.labelLarge),
          const SizedBox(height: 6),
          if (missing)
            Text(value, style: t.textTheme.titleLarge?.copyWith(color: t.colorScheme.onSurfaceVariant))
          else
            Text.rich(TextSpan(children: [TextSpan(text: value, style: numberStyle(context, size: 26)), if (unit.isNotEmpty) TextSpan(text: ' $unit', style: muted)])),
          const SizedBox(height: Gap.xs),
          for (final l in lines) Text(l, style: muted),
          if (chart != null) ...[const SizedBox(height: Gap.s), chart!],
        ]),
      ),
    );
  }
}

/// The five tiles, two beside each other; one under the other at the largest text.
class RepeaterFactTiles extends StatelessWidget {
  final RepeaterFacts facts;
  final List<(DateTime, int)> batterySeries;

  /// What it passed on in each of the last days, oldest first.
  final List<int> days;
  final Units units;
  final DateTime? now;

  /// The person claimed it: they read its battery themselves.
  final bool mine;
  const RepeaterFactTiles({super.key, required this.facts, required this.units, this.mine = false, this.batterySeries = const [], this.days = const [], this.now});

  @override
  Widget build(BuildContext context) {
    final f = facts;
    final battery = f.batteryMv == null
        ? FactTile(
            key: const Key('fact-battery'),
            title: 'Battery',
            value: 'No reading',
            missing: true,
            lines: [mine ? 'Nobody has read it yet. Read it in My repeaters, with Check all.' : 'Nobody has read it yet. Its owner can read it in the app.'])
        : FactTile(
            key: const Key('fact-battery'),
            title: 'Battery',
            value: (f.batteryMv! / 1000).toStringAsFixed(2),
            unit: 'V',
            lines: [
              [if (f.batteryAt != null) relativeTime(f.batteryAt, now: now), if (f.batteryTempC != null) units.temperature(f.batteryTempC!)].join(', '),
            ].where((l) => l.isNotEmpty).toList(),
            chart: batterySeries.length < 2 ? null : BatterySpark(batterySeries),
          );
    final ago = f.lastHeardAt == null ? null : relativeTime(f.lastHeardAt, now: now);
    final parts = ago == null ? null : RegExp(r'^(\d+) (.+)$').firstMatch(ago);
    final heard = FactTile(
      key: const Key('fact-heard'),
      title: 'Last heard',
      value: parts?.group(1) ?? (ago == null ? 'Not heard yet' : '${ago[0].toUpperCase()}${ago.substring(1)}'),
      unit: parts?.group(2) ?? '',
      missing: parts == null,
      lines: f.heardOutside ? const ['on outside maps', 'None of our observers heard it in 7 days.'] : [if (ago != null && f.lastHeardBy != null) 'by ${readableName(f.lastHeardBy!)}', if (ago != null) ?hoursHeardText(f)],
    );
    final traffic = f.heardOutside && f.relayed24h == null
        ? const FactTile(key: Key('fact-traffic'), title: 'Passed on, 24 h', value: 'Not counted', missing: true, lines: ['Counts come from our own observers.'])
        : f.trafficShared
        ? FactTile(key: const Key('fact-traffic'), title: 'Passed on, 24 h', value: 'Not counted', missing: true, lines: [sharedIdText(f)])
        : FactTile(
            key: const Key('fact-traffic'),
            title: 'Passed on, 24 h',
            value: f.relayed24h == null ? 'Not known' : groupInt(f.relayed24h!),
            missing: f.relayed24h == null,
            lines: [if (f.relayed7d != null) '${groupInt(f.relayed7d!)} ${f.relayed7d == 1 ? 'packet' : 'packets'} in 7 days'],
            chart: days.length < 2 || days.every((n) => n == 0) ? null : DayBars(days),
          );
    final (count, countLine) = neighbourWords(f, now: now);
    final neighbours = FactTile(
      key: const Key('fact-neighbours'),
      title: 'Neighbors',
      value: count ?? countLine,
      missing: count == null,
      lines: [
        if (count != null && countLine.isNotEmpty) countLine,
        if (f.strongestName != null && (f.neighbours ?? 0) > 0 && count != 'None now') 'Strongest ${readableName(f.strongestName!)}${f.strongestSnrDb == null ? '' : ', ${snrText(f.strongestSnrDb)}'}',
      ],
    );
    final share = f.regionShare24h == null
        ? null
        : FactTile(
            key: const Key('fact-share'),
            title: 'Share of region traffic',
            value: sharePercent(f.regionShare24h!),
            unit: '%',
            lines: [
              if (f.regionPackets24h != null) 'of ${groupInt(f.regionPackets24h!)} packets in 24 h',
              [
                if (rankText(f).isNotEmpty) '${rankText(f)} repeaters',
                if (f.regionShare7d != null) '${shareShort(f.regionShare7d!)} over 7 days',
              ].join('. '),
            ].where((l) => l.isNotEmpty).toList(),
          );
    final one = largeAccessibilityText(context);
    Widget pair(Widget a, Widget b) => one
        ? Column(children: [a, const SizedBox(height: Gap.s), b])
        : IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: a), const SizedBox(width: Gap.s), Expanded(child: b)]));
    return Padding(
      key: const Key('node-facts'),
      padding: const EdgeInsets.only(top: Gap.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        pair(battery, heard),
        const SizedBox(height: Gap.s),
        pair(traffic, neighbours),
        if (share != null) ...[const SizedBox(height: Gap.s), share],
      ]),
    );
  }
}

// ---------------------------------------------------------------- charts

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

/// Chart words follow the text size up to where the columns still hold them.
class _Ink {
  final TextStyle small, strong;
  final double scale;
  const _Ink(this.small, this.strong, this.scale);
  factory _Ink.of(BuildContext context) {
    final t = Theme.of(context);
    final k = MediaQuery.textScalerOf(context).scale(10) / 10;
    final s = k.clamp(1.0, 1.3);
    final base = t.textTheme.bodySmall ?? const TextStyle();
    return _Ink(base.copyWith(fontSize: 11 * s, color: t.colorScheme.onSurfaceVariant, height: 1.2),
        base.copyWith(fontSize: 11.5 * s, color: t.colorScheme.onSurface, fontWeight: FontWeight.w600, height: 1.2), s);
  }
}

/// Draws [text] at [at]; [anchor] 0 = from the left, 0.5 = centered, 1 = to the right. Returns its width.
double _word(Canvas c, String text, Offset at, TextStyle style, {double anchor = 0, double? within}) {
  final p = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();
  var x = at.dx - p.width * anchor;
  if (within != null) x = x.clamp(0.0, math.max(0.0, within - p.width));
  p.paint(c, Offset(x, at.dy));
  final w = p.width;
  p.dispose();
  return w;
}

/// Small bars, one per day, without words: the tile and the My repeaters card say the numbers.
class DayBars extends StatelessWidget {
  final List<int> days;
  final double height;
  const DayBars(this.days, {super.key, this.height = 26});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _canvas(height, (days, cs.primary), (c, s) {
      final top = math.max(1, days.reduce(math.max)), w = (s.width - 3 * (days.length - 1)) / days.length;
      for (final (i, n) in days.indexed) {
        final h = math.max(1.0, n / top * s.height);
        c.drawRect(Rect.fromLTWH(i * (w + 3), s.height - h, w, h), Paint()..color = cs.primary);
      }
    });
  }
}

class BatterySpark extends StatelessWidget {
  final List<(DateTime, int)> series;
  const BatterySpark(this.series, {super.key});
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return _canvas(26, (series, color), (c, s) {
      final mv = [for (final p in series) p.$2];
      // At least 0.2 V from bottom to top, so that a steady battery is a steady line.
      final mid = (mv.reduce(math.min) + mv.reduce(math.max)) / 2, span = math.max(200, mv.reduce(math.max) - mv.reduce(math.min)) * 1.0;
      final t0 = series.first.$1, all = math.max(1, series.last.$1.difference(t0).inSeconds);
      final pts = [for (final p in series) Offset(s.width * p.$1.difference(t0).inSeconds / all, 2 + (s.height - 4) * (0.5 - (p.$2 - mid) / span))];
      c.drawPath(
          Path()..addPolygon(pts, false),
          Paint()
            ..color = color
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke);
    });
  }
}

/// A heading with its one line, then the chart.
class FactSection extends StatelessWidget {
  final String title;
  final String? lead;
  final List<Widget> children;
  const FactSection({super.key, required this.title, this.lead, required this.children});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: Gap.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(title, style: t.textTheme.titleMedium)),
        if (lead != null) Text(lead!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        const SizedBox(height: Gap.s),
        ...children,
      ]),
    );
  }
}

/// Opacity of an hour with [n] packets; 0 is the empty cell.
double hourTone(int n) => n >= 60 ? 1 : n >= 30 ? .72 : n >= 10 ? .48 : n > 0 ? .28 : 0;

/// When it was heard: seven rows of 24 hours. A tap says the hour's count.
class HeardHours extends StatefulWidget {
  final List<(DateTime, int, int?)> timeline;
  final List<FactDay> facts;

  /// The end of the last day; the clock's when null.
  final DateTime? now;
  const HeardHours(this.timeline, {super.key, this.facts = const [], this.now});
  @override
  State<HeardHours> createState() => _HeardHoursState();
}

class _HeardHoursState extends State<HeardHours> {
  (int, int)? _pick;

  @override
  Widget build(BuildContext context) {
    final days = heardDays(widget.timeline, facts: widget.facts, now: widget.now ?? DateTime.now());
    if (days.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context), cs = t.colorScheme;
    final ink = _Ink.of(context);
    final left = 46.0 * ink.scale, row = math.max(21.0, 17 * ink.scale);
    final muted = t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final empty = cs.surfaceContainerHighest;
    String day(DateTime d) => utcDayLabel(d, label: false);
    final counted = [for (final d in days) for (final h in d.hours) ?h];
    final pick = _pick, n = pick == null || pick.$1 >= days.length ? null : days[pick.$1].hours[pick.$2];
    return FactSection(key: const Key('fact-hours'), title: 'When it was heard', lead: 'Packets heard from it or through it, each hour.', children: [
      Semantics(
        label: 'Heard in ${counted.where((n) => n > 0).length} of ${counted.length} hours, ${day(days.first.day)} to ${day(days.last.day)}',
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final r = d.localPosition.dy ~/ row, h = ((d.localPosition.dx - left) / ((box.maxWidth - left) / 24)).floor();
              final hit = r >= 0 && r < days.length && h >= 0 && h < 24 && days[r].hours[h] != null ? (r, h) : null;
              setState(() => _pick = hit == _pick ? null : hit);
            },
            child: _canvas(days.length * row + 18 * ink.scale, (days.length, days.last.day, counted.length, widget.timeline, widget.facts, pick, cs, ink.scale, activeTimeZone, use24HourClock), (c, s) {
              final w = (s.width - left) / 24;
              for (final (y, d) in days.indexed) {
                _word(c, day(d.day), Offset(0, y * row + (row - 3 - 13 * ink.scale) / 2), ink.small);
                for (final (h, v) in d.hours.indexed) {
                  final r = RRect.fromRectAndRadius(Rect.fromLTWH(left + h * w + .75, y * row, w - 1.5, row - 3), const Radius.circular(2));
                  if (v == null) {
                    c.drawRRect(
                        r.deflate(.5),
                        Paint()
                          ..color = cs.outlineVariant
                          ..style = PaintingStyle.stroke);
                  } else {
                    c.drawRRect(r, Paint()..color = v == 0 ? empty : cs.primary.withValues(alpha: hourTone(v)));
                  }
                  if (pick == (y, h)) {
                    c.drawRRect(
                        r,
                        Paint()
                          ..color = cs.onSurface
                          ..strokeWidth = 2
                          ..style = PaintingStyle.stroke);
                  }
                }
              }
              for (final h in const [0, 6, 12, 18]) {
                _word(c, hourOfDayLabel(h), Offset(left + h * w, days.length * row + 2), ink.small);
              }
            }),
          ),
        ),
      ),
      const SizedBox(height: 6),
      if (n != null)
        Text('${day(days[pick!.$1].day)}, ${hourOfDayLabel(pick.$2)}: ${n == 0 ? 'no packets' : '${groupInt(n)} ${n == 1 ? 'packet' : 'packets'}'}', key: const Key('fact-hours-pick'), style: t.textTheme.bodySmall)
      else
        Wrap(spacing: Gap.m, runSpacing: Gap.xs, children: [
          for (final (label, tone) in const [('None', 0.0), ('1 to 9', .28), ('10 to 29', .48), ('30 to 59', .72), ('60 or more', 1.0)])
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 11, height: 11, decoration: BoxDecoration(color: tone == 0 ? empty : cs.primary.withValues(alpha: tone), borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 5),
              Flexible(child: Text(label, style: muted)),
            ]),
        ]),
    ]);
  }
}

/// The top of a count axis and its step: up to five lines, on round numbers.
(int, int) countAxis(int peak) {
  if (peak <= 4) return (math.max(1, peak), 1);
  final raw = peak / 4, mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toInt();
  final step = [1, 2, 5, 10].map((k) => k * mag).firstWhere((k) => k >= raw);
  return ((peak / step).ceil() * step, step);
}

/// Packets it passed on, one bar per hour.
class TrafficBars extends StatelessWidget {
  final List<(DateTime, int, int?)> timeline;

  /// The end of the axis; the clock's when null.
  final DateTime? now;
  const TrafficBars(this.timeline, {super.key, this.now});
  @override
  Widget build(BuildContext context) {
    final by = {for (final r in timeline) if (r.$3 != null) r.$1.toUtc().millisecondsSinceEpoch ~/ 3600000: r.$3!};
    if (by.length < 2) return const SizedBox.shrink();
    final t = Theme.of(context), cs = t.colorScheme;
    final ink = _Ink.of(context);
    final first = by.keys.reduce(math.min), last = math.max(by.keys.reduce(math.max), (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch ~/ 3600000);
    final count = last - first + 1;
    final peakAt = by.entries.reduce((a, b) => b.value > a.value ? b : a);
    final (top, step) = countAxis(peakAt.value);
    DateTime at(int h) => DateTime.fromMillisecondsSinceEpoch(h * 3600000, isUtc: true);
    return FactSection(key: const Key('fact-traffic-chart'), title: 'Traffic', lead: 'Packets it passed on, per hour, last 7 days.', children: [
      Semantics(
        label: 'Busiest hour: ${groupInt(peakAt.value)} ${peakAt.value == 1 ? 'packet' : 'packets'} at ${shortDateTime(at(peakAt.key))}',
        child: _canvas(140 + 14 * ink.scale, (timeline, count, cs, ink.scale, activeTimeZone), (c, s) {
          final axis = 7.0 * ink.scale * '$top'.length + 6, bottom = 16 * ink.scale, h = s.height - bottom - 8, w = (s.width - axis) / count;
          for (var y = 0; y <= top; y += step) {
            final yy = 8 + h - y / top * h;
            c.drawLine(Offset(axis, yy), Offset(s.width, yy), Paint()..color = cs.outlineVariant);
            _word(c, groupInt(y), Offset(axis - 5, yy - 7 * ink.scale), ink.small, anchor: 1);
          }
          var free = 0.0;
          for (var i = 0; i < count; i++) {
            final n = by[first + i] ?? 0, x = axis + i * w;
            if (n > 0) c.drawRect(Rect.fromLTWH(x, 8 + h - n / top * h, math.max(.8, w - .4), n / top * h), Paint()..color = cs.primary);
            if (wallClock(at(first + i)).hour == 0 && x >= free && x + 38 * ink.scale < s.width) {
              free = x + _word(c, dateOnly(at(first + i), year: false), Offset(x + 1, 8 + h + 3), ink.small) + 8;
            }
          }
        }),
      ),
      const SizedBox(height: Gap.xs),
      Text('Counts are the packets our observers heard. Fewer observers listening means lower counts.', style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
    ]);
  }
}

/// Its part of the region's packets of each type. Reads the region's figures itself, after the page: without them there is no section.
class CarriesSection extends StatefulWidget {
  final NodeActivity activity;

  /// The region's own host.
  final String baseUrl;
  const CarriesSection({super.key, required this.activity, required this.baseUrl});
  @override
  State<CarriesSection> createState() => _CarriesSectionState();
}

class _CarriesSectionState extends State<CarriesSection> {
  InsightsOverview? _region;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CarriesSection old) {
    super.didUpdateWidget(old);
    if (old.baseUrl != widget.baseUrl || !identical(old.activity, widget.activity)) _load();
  }

  Future<void> _load() async {
    final g = ++_gen, api = insightsApiFactory(widget.baseUrl);
    try {
      final r = await api.overview(window: '7d');
      if (mounted && g == _gen) setState(() => _region = r);
    } catch (_) {
      // The section stays away; the page's own figures do not need it.
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _region == null ? const <(String, double)>[] : carriedShares(widget.activity, _region!);
    if (rows.every((r) => r.$2 == 0)) return const SizedBox.shrink();
    final t = Theme.of(context), cs = t.colorScheme;
    // Beside its name while the bar has room, else under it.
    final big = largeAccessibilityText(context) || MediaQuery.sizeOf(context).width / (MediaQuery.textScalerOf(context).scale(10) / 10) < 300;
    Widget bar(double v) => Stack(children: [
          Container(height: 8, color: cs.surfaceContainerHighest),
          FractionallySizedBox(widthFactor: v, child: Container(height: 8, color: cs.primary)),
        ]);
    return FactSection(key: const Key('fact-carries'), title: 'What it carries', lead: 'Its part of the region\u2019s packets, by type, last 7 days.', children: [
      for (final (label, v) in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: MergeSemantics(
            child: big
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text('$label ${shareShort(v)}', style: t.textTheme.bodyMedium), const SizedBox(height: Gap.xs), bar(v)])
                : Row(children: [
                    SizedBox(width: 142 * MediaQuery.textScalerOf(context).scale(10) / 10, child: Text(label, style: t.textTheme.bodyMedium)),
                    Expanded(child: bar(v)),
                    SizedBox(
                        width: 52 * MediaQuery.textScalerOf(context).scale(10) / 10,
                        child: Text(shareShort(v), textAlign: TextAlign.right, style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
                  ]),
          ),
        ),
    ]);
  }
}

/// Its share of the region's traffic on each day, with how often observers heard each packet that day.
class ShareByDay extends StatelessWidget {
  final RepeaterFacts facts;
  final DateTime? now;
  const ShareByDay(this.facts, {super.key, this.now});
  @override
  Widget build(BuildContext context) {
    final days = [for (final d in facts.days) if (d.share != null) d];
    if (days.length < 2) return const SizedBox.shrink();
    final t = Theme.of(context), cs = t.colorScheme;
    final ink = _Ink.of(context);
    final today = wallClock(now ?? DateTime.now());
    String name(DateTime d) => d.year == today.year && d.month == today.month && d.day == today.day ? 'Today' : utcDayLabel(d, label: false);
    final times = days.any((d) => d.timesHeard != null);
    final region = facts.regionName?.split(',').first.trim();
    return FactSection(key: const Key('fact-share-days'), title: 'Share of region traffic by day', children: [
      Semantics(
        label: [for (final d in days) '${name(d.day)} ${shareShort(d.share!)}'].join(', '),
        child: _canvas(126 + (times ? 46 : 30) * ink.scale, (days, cs, ink.scale), (c, s) {
          final top = math.max(1e-6, days.map((d) => d.share!).reduce(math.max)), w = s.width / days.length;
          // Seven dates stay apart on the narrowest phone.
          final small = ink.small.copyWith(fontSize: math.min(ink.small.fontSize!, w / 3.6));
          final head = 18 * ink.scale, h = s.height - head - (times ? 34 : 18) * ink.scale;
          for (final (i, d) in days.indexed) {
            final bar = d.share! / top * h, y = head + h - bar, mid = i * w + w / 2;
            c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(i * w + w * .14, y, w * .72, bar), const Radius.circular(2)), Paint()..color = cs.primary);
            _word(c, shareShort(d.share!), Offset(mid, y - 16 * ink.scale), ink.strong, anchor: .5);
            _word(c, name(d.day), Offset(mid, head + h + 4), small, anchor: .5, within: s.width);
            if (d.timesHeard != null) _word(c, '${d.timesHeard!.toStringAsFixed(1)}×', Offset(mid, head + h + 4 + 15 * ink.scale), small.copyWith(color: cs.onSurface), anchor: .5);
          }
        }),
      ),
      if (times)
        Text('× is how many times observers heard each ${region == null ? '' : '$region '}packet that day.', style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
    ]);
  }
}

/// "3.90 V, read Dec 25, 6:33 PM over the radio".
String batteryReadText(RepeaterFacts f) => [
      if (f.batteryMv != null) voltsText(f.batteryMv!),
      if (f.batteryAt != null) 'read ${shortDateTime(f.batteryAt)}${f.batteryOwn == false ? ' over the radio' : ''}',
    ].join(', ');
