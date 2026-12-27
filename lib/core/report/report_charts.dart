// Every chart of the drive report as shapes (shapes.dart), at any width. The website has the same in
// src/components/me/drive-report/charts.ts (meshcore-insights). Pure Dart.
import 'dart:math' as math;

import '../drive_analysis.dart';
import '../signal_scale.dart';
import '../time_format.dart' as tf;
import 'report_model.dart';
import 'report_scenes.dart' show KeyItem;
import 'report_words.dart';
import 'shapes.dart';

const List<({int band, String label})> signalGroups = [
  (band: 5, label: 'Excellent'),
  (band: 4, label: 'Good'),
  (band: 3, label: 'Fair'),
  (band: 2, label: 'Weak'),
  (band: 1, label: 'Edge'),
  (band: 6, label: 'Relayed only'),
  (band: 0, label: 'No reply'),
];
Ink snrInk(double? v, [int sf = 7]) => v == null ? Ink.s6 : bandInk(signalBand(v, sf: sf));

/// The colors of the signal groups; [all] adds relayed and no reply.
List<KeyItem> signalKey({bool all = false}) => [for (final b in signalGroups) if (all || (b.band >= 1 && b.band <= 5)) (label: b.label, ink: bandInk(b.band), ring: false)];

/// Orange, blue and the ring, only the ones this repeater has.
List<KeyItem> readingKey(ReportRepeater r) => [
      if (r.readings.any((x) => x.kind != ReadingKind.overheard)) (label: 'Reply', ink: Ink.a, ring: false),
      if (r.readings.any((x) => x.kind == ReadingKind.overheard)) (label: 'Overheard', ink: Ink.slate, ring: true),
      if (r.readings.any((x) => x.itHeardYou != null)) (label: 'It heard you', ink: Ink.b, ring: false),
    ];
const List<KeyItem> bothWaysKey = [(label: 'You heard it', ink: Ink.a, ring: false), (label: 'It heard you', ink: Ink.b, ring: false)];

String _num(num v) => v < 0 ? '−${intText(-v)}' : intText(v);

class BarRow {
  final String label, text;
  final double value;

  /// A quieter second number.
  final String? dim;
  final Ink ink;
  final List<(double, Ink)>? parts;
  const BarRow(this.label, this.value, this.text, {this.dim, this.ink = Ink.a, this.parts});
}

/// Lying bars: a name, the bar, and its number with a quieter second number.
Drawing bars(double w, List<BarRow> rows, {double? max, double? label, double size = 13, double row = 28}) {
  if (rows.isEmpty) return Drawing.none;
  final top = max ?? rows.fold<double>(1, (m, r) => math.max(m, r.value));
  double dimW(BarRow r) => r.dim == null ? 0 : textWidth(r.dim!, size - 1, mono: true) + 6;
  final val = rows.fold<double>(24, (m, r) => math.max(m, textWidth(r.text, size, mono: true) + dimW(r)));
  final lab = math.min(label ?? w * 0.6, rows.fold<double>(60, (m, r) => math.max(m, textWidth(r.label, size))) + 12);
  final bw = math.max(20.0, w - lab - val - 10), out = <Shape>[];
  for (final (i, r) in rows.indexed) {
    final y = i * row + row / 2, base = y + size * 0.35;
    out
      ..add(TextShape(0, base, cutText(r.label, size, lab - 8), size: size, fill: Ink.ink))
      ..add(RectShape(lab, y - 5, bw, 10, r: 2, fill: Ink.muted));
    var x = lab;
    for (final (v, ink) in r.parts ?? [(r.value, r.ink)]) {
      final pw = math.min(bw, v / top * bw);
      if (pw > 0) out.add(RectShape(x, y - 5, math.max(pw - (r.parts != null ? 1 : 0), 1), 10, r: r.parts != null ? 0 : 2, fill: ink));
      x += pw;
    }
    out.add(TextShape(w - dimW(r), base, r.text, size: size, fill: Ink.ink, anchor: Anchor.end, mono: true));
    if (r.dim != null) out.add(TextShape(w, base, r.dim!, size: size - 1, anchor: Anchor.end, mono: true));
  }
  return Drawing(w, rows.length * row, out);
}

BarRow _share(String label, int n, int of, [Ink ink = Ink.a]) => BarRow(label, n.toDouble(), intText(n), dim: '${pct(n, of)}%', ink: ink);
BarRow _answered(String label, Answered a) => BarRow(label, (a.percent ?? 0).toDouble(), '${a.percent}%', dim: '${intText(a.answered)} of ${intText(a.sent)}');

List<BarRow> pingsBySignal(ReportModel m) => [for (final b in signalGroups) _share(b.label, m.analysis.byBand[b.band], m.analysis.all.sent, bandInk(b.band))];
List<BarRow> repliesBySpeed(ReportModel m, ReportFmt f) {
  final e = [for (final x in m.speedEdges) f.speed(x).round()], last = e.length - 1;
  return [
    for (final (i, a) in m.analysis.bySpeed.indexed)
      if (a.sent > 0) _answered(i == 0 ? 'Stopped' : (i == last ? '${e[i]} and up' : '${e[i]} to ${e[i + 1]}${i == 1 ? ' ${f.speedUnit}' : ''}'), a),
  ];
}

List<BarRow> timeToReply(ReportModel m) {
  final n = m.analysis.byReplyTime, of = n.fold(0, (a, b) => a + b);
  return [for (final (i, l) in const ['Under 0.5 s', '0.5 to 1 s', '1 to 2 s', '2 s and up'].indexed) _share(l, n[i], of)];
}

List<BarRow> repliesByType(ReportModel m) => [if (m.anyFlood) _answered('Floods', m.analysis.floods), if (m.anyCheck) _answered('Nearby checks', m.analysis.checks)];
List<BarRow> hexesBySignal(ReportRepeater r) => [
      for (final b in signalGroups.take(5))
        () {
          final n = r.hexes.where((h) => h.band == b.band).length;
          return BarRow(b.label, n.toDouble(), intText(n), ink: bandInk(b.band));
        }(),
    ];
List<BarRow> tallyRows(Tally t, int n) => [for (final x in t.take(n)) BarRow(x.label, x.n.toDouble(), intText(x.n))];
/// A count beside repeater names: the names get most of the width, so they stay whole.
Drawing tallyBars(double w, Tally t, int n) => bars(w, tallyRows(t, n), label: w * 0.7, size: w < 320 ? 12 : 13);
List<BarRow> reachRows(RouteFigures r) => [
      _share('Reached an observer', r.reached, r.floods.length),
      _share('Repeated nearby', r.repeated, r.floods.length, Ink.b),
      _share('No repeat recorded', r.none, r.floods.length, Ink.s0),
    ];
List<BarRow> lengthRows(RouteFigures r) => [for (final x in r.lengths) BarRow(plural(x.hops, 'repeater'), x.n.toDouble(), intText(x.n))];
List<BarRow> hexagonRows(ReportModel m) => [
      BarRow('Any signal', m.hexagonsHeard.toDouble(), intText(m.hexagonsHeard)),
      for (final t in m.types) if (t.used) BarRow(t.label, t.hexagons.toDouble(), intText(t.hexagons)),
    ];
List<(double, Ink)> _bandParts(TypeFigures t) {
  final n = t.bands.fold(0, (a, b) => a + b);
  return [for (final b in const [5, 4, 3, 2, 1]) (n == 0 ? 0 : 100 * t.bands[b] / n, bandInk(b))];
}

/// The share of each type's readings in every signal group.
List<BarRow> signalOfTypes(Iterable<TypeFigures> types) =>
    [for (final t in types) if (t.readings > 0) BarRow(t.label, 100, plural(t.bands.fold(0, (a, b) => a + b), 'reading'), parts: _bandParts(t))];

/// The same for a phone: each bar on its own line under its name.
Drawing signalOfTypesTall(double w, Iterable<TypeFigures> types) {
  final out = <Shape>[];
  var y = 0.0;
  for (final t in types.where((t) => t.readings > 0)) {
    out
      ..add(TextShape(0, y + 14, t.label, size: 13, fill: Ink.ink))
      ..add(TextShape(w, y + 14, plural(t.bands.fold(0, (a, b) => a + b), 'reading'), size: 13, anchor: Anchor.end));
    var x = 0.0;
    for (final (v, ink) in _bandParts(t)) {
      final pw = v / 100 * w;
      if (pw > 0) out.add(RectShape(x, y + 24, math.max(1, pw - 2), 13, r: math.min(2, pw / 3), fill: ink));
      x += pw;
    }
    y += 49;
  }
  return Drawing(w, y, out);
}

List<BarRow> bothWaysBars(ReportRepeater r) {
  final you = r.stats.youHeardIt, it = r.stats.itHeardYou, low = [-14.0, you ?? 0, it ?? 0].reduce(math.min);
  return [BarRow('You heard it', (you ?? low) - low, '${snrText(you)} dB'), BarRow('It heard you', (it ?? low) - low, '${snrText(it)} dB', ink: Ink.b)];
}

/// SNR on the upright axis: whole tens, wide enough for every value.
({double lo, double hi, List<double> ticks}) _snrAxis(Iterable<double> values) {
  final lo = values.fold(-14.0, (m, v) => math.min(m, v - 1)), hi = values.fold(16.0, (m, v) => math.max(m, v + 1));
  return (lo: lo, hi: hi, ticks: [for (var t = (lo / 10).ceil() * 10.0; t <= hi; t += 10) t]);
}

Drawing repliesBySnr(double w, double h, ReportModel m) {
  final bins = m.analysis.snrBins;
  if (bins.isEmpty) return Drawing.none;
  final lo = bins.keys.fold(-12.5, math.min), hi = bins.keys.fold(12.5, math.max);
  final n = ((hi - lo) / snrBinDb).round() + 1, bw = (w - 8) / n, top = bins.values.reduce(math.max);
  final out = <Shape>[lineShape(4, h - 22, w - 4, h - 22)];
  for (var i = 0; i < n; i++) {
    final edge = lo + i * snrBinDb, c = bins[edge] ?? 0, bh = (h - 42) * c / top, x = 4 + i * bw;
    if (c > 0) {
      out
        ..add(RectShape(x + 1, h - 22 - bh, bw - 2, bh, r: 2, fill: snrInk(edge, m.sf)))
        ..add(TextShape(x + bw / 2, h - 27 - bh, intText(c), anchor: Anchor.middle, fill: Ink.ink));
    }
    if ((edge % (bw > 26 ? 5 : 10)).abs() < 0.01) out.add(TextShape(x, h - 6, _num(edge), anchor: Anchor.middle));
  }
  return Drawing(w, h, out);
}

const double _padL = 34;
({double Function(double v) y, List<Shape> shapes}) _snrGrid(double w, double h, Iterable<double> values, double bottom) {
  final ax = _snrAxis(values);
  double y(double v) => 8 + (h - bottom - 8) * (1 - (v - ax.lo) / (ax.hi - ax.lo));
  return (y: y, shapes: [for (final t in ax.ticks) ...[lineShape(_padL, y(t), w, y(t)), TextShape(_padL - 6, y(t) + 4, _num(t), anchor: Anchor.end)]]);
}

({double Function(double m) x, List<Shape> shapes, double max}) _distanceAxis(double w, double h, double bottom, double max, String title, ReportFmt f) {
  final u = math.max(f.toUnit(max), 0.5), step = const [0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0].firstWhere((s) => u / s <= 5.5, orElse: () => 100);
  final end = (u / step - 0.001).ceil() * step;
  double x(double m) => _padL + 4 + f.toUnit(m) / end * (w - _padL - 16);
  return (
    x: x,
    max: f.fromUnit(end),
    shapes: [
      for (var d = 0.0; d <= end + 0.001; d += step) TextShape(x(f.fromUnit(d)), h - bottom + 16, trimmed(d, 2), anchor: Anchor.middle),
      TextShape(_padL + (w - _padL) / 2, h - 3, title, anchor: Anchor.middle),
    ],
  );
}

Drawing signalByDistance(double w, double h, ReportModel m, ReportFmt f) {
  final pts = m.analysis.snrByDistance;
  if (pts.isEmpty) return Drawing.none;
  final g = _snrGrid(w, h, pts.map((p) => p.$2), 34), ax = _distanceAxis(w, h, 34, pts.map((p) => p.$1).reduce(math.max), '${f.unitLong} to the repeater', f);
  final out = [...g.shapes, ...ax.shapes, for (final (d, v) in pts) DotShape(ax.x(d), g.y(v), 4, fill: Ink.a, o: 0.5)];
  for (final (i, v) in m.analysis.medianByDistance.indexed) {
    if (v == null) continue;
    final a = m.distanceEdges[i], b = math.min(i + 1 < m.distanceEdges.length ? m.distanceEdges[i + 1] : ax.max, ax.max);
    out.add(PathShape([(ax.x(a) + 2, g.y(v)), (ax.x(b) - 2, g.y(v))], stroke: Ink.ink, lw: 2.5));
  }
  return Drawing(w, h, out);
}

Drawing bothWays(double w, ReportModel m, int n, {double size = 12, double row = 25}) {
  final byId = {for (final r in m.named) r.id: r}, rows = [for (final s in m.analysis.measuredBothWays.take(n)) ?byId[s.id]];
  if (rows.isEmpty) return Drawing.none;
  final ax = _snrAxis([for (final r in rows) ...[r.stats.youHeardIt!, r.stats.itHeardYou!]]), lab = math.min(w * 0.6, rows.fold<double>(0, (m, r) => math.max(m, textWidth(r.label, size))) + 2), height = rows.length * row;
  double x(double v) => lab + 8 + (v - ax.lo) / (ax.hi - ax.lo) * (w - lab - 24);
  final roomy = x(10) - x(0) > 40;
  final out = <Shape>[for (final t in ax.ticks) ...[lineShape(x(t), 0, x(t), height), TextShape(x(t), height + 15, roomy || t == ax.ticks.last ? '${_num(t)} dB' : _num(t), anchor: Anchor.middle)]];
  for (final (i, r) in rows.indexed) {
    final y = i * row + row / 2, a = x(r.stats.youHeardIt!), b = x(r.stats.itHeardYou!), off = (a - b).abs() < 11 ? 4.5 : 0.0;
    out
      ..add(TextShape(0, y + 4, cutText(r.label, size, lab), size: size, fill: Ink.ink))
      ..add(PathShape([(a, y), (b, y)], stroke: Ink.slate, lw: 2))
      ..add(DotShape(a, y - off, 4.6, fill: Ink.a, stroke: Ink.surface))
      ..add(DotShape(b, y + off, 4.6, fill: Ink.b, stroke: Ink.surface));
  }
  return Drawing(w, height + 20, out);
}

/// Round clock times along a time axis.
List<DateTime> _timeTicks(DateTime a, DateTime b, double w) {
  final span = b.difference(a).inMilliseconds;
  final step = const [1, 2, 5, 10, 15, 30, 60, 120, 180, 360, 720, 1440].map((x) => x * 60000).firstWhere((s) => span / s * 74 <= w, orElse: () => 86400000);
  // whole steps on the wall clock, not in UTC
  final wall = tf.wallClock(a), into = ((wall.hour * 60 + wall.minute) * 60 + wall.second) * 1000 + wall.millisecond;
  final first = a.add(Duration(milliseconds: (step - into % step) % step));
  return [for (var t = first; !t.isAfter(b); t = t.add(Duration(milliseconds: step))) t];
}

List<double> _niceTicks(double lo, double hi, [int n = 2]) {
  final step = const [1, 2, 5, 10, 20, 25, 50, 100, 200, 500, 1000, 2000, 5000].firstWhere((s) => (hi - lo) / s <= n + 0.99, orElse: () => 10000);
  return [for (var t = (lo / step).ceil() * step.toDouble(); t <= hi; t += step) t];
}

enum AlongAxis {
  time('Time'),
  distance('Distance');

  final String label;
  const AlongAxis(this.label);
}

/// [at]: each sent ping's place on the shared axis, for the readout.
typedef Along = ({Drawing d, double top, double bottom, List<({double x, ReportPoint p, double? y})> at});

/// Signal, noise floor, speed and elevation over one shared axis.
Along alongTheDrive(double w, ReportModel m, ReportFmt f, {AlongAxis axis = AlongAxis.time, double k = 1}) {
  const pl = 42.0, gap = 30.0;
  final width = w - pl - 8, pts = m.points, time = axis == AlongAxis.time;
  if (pts.isEmpty) return (d: Drawing.none, top: 0, bottom: 0, at: const []);
  final span = time ? math.max(1, m.end.difference(m.start).inMilliseconds) : math.max(1.0, pts.last.alongM - pts.first.alongM);
  double tx(DateTime t) => pl + t.difference(m.start).inMilliseconds / span * width;
  double px(ReportPoint p) => time ? tx(p.t) : pl + (p.alongM - pts.first.alongM) / span * width;
  final out = <Shape>[];
  List<Pt> series(double? Function(ReportPoint x) get) => [for (final x in pts) if (!x.hidden && (get(x)?.isFinite ?? false)) (px(x), get(x)!)];
  final noise = series((x) => x.p.noiseFloorDbm), speed = series((x) => x.p.speedMps == null ? null : f.speed(x.p.speedMps!)), height = series((x) => x.altM == null ? null : f.height(x.altM!));
  var y = 0.0;
  void panel(String title, String unit, double h, double lo, double hi, List<double> ticks, void Function(double Function(double v) y) body) {
    y += gap;
    final top = y;
    double at(double v) => top + h - (v - lo) / (hi - lo) * h;
    out
      ..add(TextShape(0, y - 11, title, size: 12.5, bold: true, fill: Ink.ink))
      ..add(TextShape(w - 8, y - 11, unit, anchor: Anchor.end));
    for (final t in ticks) {
      out
        ..add(lineShape(pl, at(t), w - 8, at(t)))
        ..add(TextShape(pl - 6, at(t) + 4, _num(t), anchor: Anchor.end));
    }
    body(at);
    y += h;
  }

  void trace(List<Pt> s, double Function(double v) at, [double? floor]) {
    final p = [for (final (x, v) in s) (x, at(v))];
    if (floor != null) out.add(PathShape([(p.first.$1, at(floor)), ...p, (p.last.$1, at(floor))], close: true, fill: Ink.a, o: 0.16));
    out.add(PathShape(p, stroke: Ink.a, lw: 1.8));
  }

  if (m.parkedFrom != null && time) {
    final x = tx(m.parkedFrom!), h = 120 * k + [noise, speed, height].where((s) => s.length > 1).length * (62 * k + gap);
    out.add(RectShape(x, gap - 6, pl + width - x, h + 6, fill: Ink.muted, o: 0.7));
    if (pl + width - x > 44) out.add(TextShape(x + 6, gap + 8, 'Parked'));
  }
  final at = <({double x, ReportPoint p, double? y})>[], ax = _snrAxis([for (final s in m.sent) ?s.snr]);
  panel('Signal', 'SNR of the best reply, dB', 120 * k, ax.lo, ax.hi, ax.ticks, (sy) {
    for (final x in pts) {
      final s = m.sentById[x.p.id];
      if (s == null || x.hidden) continue;
      final dx = px(x), dy = s.snr == null ? null : sy(s.snr!);
      at.add((x: dx, p: x, y: dy));
      if (dy != null) {
        out.add(DotShape(dx, dy, 3.6, fill: snrInk(s.snr, m.sf), stroke: Ink.surface));
      } else if (!s.answered) {
        out.add(lineShape(dx, sy(ax.lo), dx, sy(ax.lo) - 7, Ink.slate, 1.5));
      }
    }
  });
  double low(List<Pt> s) => s.map((q) => q.$2).reduce(math.min);
  double high(List<Pt> s) => s.map((q) => q.$2).reduce(math.max);
  if (noise.length > 1) {
    final lo = low(noise) - 2, hi = math.max(high(noise) + 1, lo + 12);
    panel('Noise floor', 'dBm, lower is quieter', 62 * k, lo, hi, _niceTicks(lo, hi), (at) => trace(noise, at));
  }
  if (speed.length > 1) {
    final hi = math.max(high(speed) * 1.05, 10.0);
    panel('Speed', f.speedUnit, 62 * k, 0, hi, _niceTicks(0, hi), (at) => trace(speed, at, 0));
  }
  if (height.length > 1) {
    final a = low(height), b = high(height), pad = math.max((b - a) * 0.15, 10.0), lo = a - pad, hi = b + pad;
    panel('Elevation', f.heightLong, 62 * k, lo, hi, _niceTicks(lo, hi), (at) => trace(height, at, lo));
  }
  final bottom = y;
  if (time) {
    for (final t in _timeTicks(m.start, m.end, width)) {
      out.add(TextShape(tx(t), bottom + 16, f.time(t), anchor: Anchor.middle));
    }
  } else {
    final total = f.toUnit(span.toDouble()), step = const [0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0].firstWhere((s) => total / s * 48 <= width, orElse: () => 500);
    for (var d = 0.0; d <= total; d += step) {
      out.add(TextShape(pl + d / total * width, bottom + 16, '${trimmed(d)} ${f.unit}', anchor: d > 0 ? Anchor.middle : Anchor.start));
    }
  }
  return (d: Drawing(w, bottom + 22, out), top: gap - 6, bottom: bottom, at: at);
}

Shape _reading(double x, double y, Reading r) =>
    r.kind == ReadingKind.overheard ? DotShape(x, y, 3.4, stroke: Ink.slate, lw: 1.4) : DotShape(x, y, 4.2, fill: Ink.a, stroke: Ink.surface);

/// What kind of reading, in words; [short] fits a phone's table.
String whatOf(Reading r, {bool short = false}) => switch (r.kind) { ReadingKind.flood => short ? 'Flood' : 'Flood reply', ReadingKind.check => short ? 'Check' : 'Nearby check', ReadingKind.overheard => 'Overheard' };

/// The part of the drive where the repeater was heard, at least ten minutes of it: a repeater heard for five minutes would
/// otherwise be a speck on the axis of a long drive.
(DateTime, DateTime) heardSpan(ReportRepeater r, ReportModel m) {
  final a = r.readings.first.t, b = r.readings.last.t, long = b.difference(a).inMilliseconds;
  final pad = Duration(milliseconds: math.max(long * 0.05, (600000 - long) / 2).round()), from = a.subtract(pad), to = b.add(pad);
  return (from.isBefore(m.start) ? m.start : from, to.isAfter(m.end) ? m.end : to);
}

Drawing repeaterOverTime(double w, double h, ReportRepeater r, ReportModel m, ReportFmt f) {
  if (r.readings.isEmpty) return Drawing.none;
  final g = _snrGrid(w, h, [for (final x in r.readings) ...[x.snr ?? 0, x.itHeardYou ?? 0]], 24);
  final (from, to) = heardSpan(r, m);
  final span = math.max(1, to.difference(from).inMilliseconds);
  double x(DateTime t) => _padL + 6 + t.difference(from).inMilliseconds / span * (w - _padL - 18);
  return Drawing(w, h, [
    ...g.shapes,
    for (final t in _timeTicks(from, to, w - _padL)) TextShape(x(t), h - 6, f.time(t), anchor: Anchor.middle),
    for (final over in const [true, false])
      for (final q in r.readings)
        if (q.snr != null && (q.kind == ReadingKind.overheard) == over) _reading(x(q.t), g.y(q.snr!), q),
    for (final q in r.readings) if (q.itHeardYou != null) DotShape(x(q.t), g.y(q.itHeardYou!), 4.2, fill: Ink.b, stroke: Ink.surface),
  ]);
}

Drawing repeaterByDistance(double w, double h, ReportRepeater r, ReportFmt f) {
  final v = [for (final x in r.readings) if (x.snr != null && x.distM != null) x];
  if (v.isEmpty) return Drawing.none;
  final g = _snrGrid(w, h, v.map((x) => x.snr!), 34), ax = _distanceAxis(w, h, 34, v.map((x) => x.distM!).reduce(math.max), '${f.unitLong} from the repeater', f);
  return Drawing(w, h, [
    ...g.shapes,
    ...ax.shapes,
    for (final over in const [true, false])
      for (final q in v)
        if ((q.kind == ReadingKind.overheard) == over) _reading(ax.x(q.distM!), g.y(q.snr!), q),
  ]);
}

/// Whether a ping was a flood or a nearby check, in words.
String pingWord(SentPing s) => s.isCheck ? 'Nearby check' : 'Flood';
String answerWord(SentPing s) => s.answered ? plural(s.repeaters, 'repeater') : 'No reply';
