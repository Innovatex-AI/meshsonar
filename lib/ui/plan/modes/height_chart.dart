// "How high does your antenna need to be?" (Planner round 6, Dec 2026): the link margin against antenna height for one end
// raised through 5-100 ft (PlanSweep, meshcore-insights src/lib/plan/height-sweep.ts; the website's HeightChart in
// src/components/planner/reach-panel.tsx). A green band above 0 dB (clear, the fade margin kept), an amber band from 0 to
// -10 dB (works on a good day), the line through the tried heights with each dot in its verdict colour, and a mark at the
// height in use. A tap near a height picks it (My spot sets the antenna there). Used by My spot (reach_mode.dart) and
// under Link mode's terrain profile when plan-link answers `heights`. VoiceOver: one element whose label is the sentence
// and whose increase / decrease step through the heights when a height can be picked.
//
// Keys: 'height-chart' (default), 'height-chart-paint', 'height-chart-words'.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/plan_contract.dart' show PlanSweep, PlanSweepRow, PlanVerdict;
import '../../../core/units.dart' show Units, feetToMetres;
import '../plan_modes.dart' show verdictColour, dbWords;

/// A height on a chip or in a line of its own: whole feet, or meters rounded to what a person would set (4.88 is 5).
String reachHeightText(Units u, int ft) {
  final m = feetToMetres(ft);
  return u.height(u.heightImperial ? m : (m < 3 ? (m * 2).round() / 2 : m.roundToDouble()));
}

/// The server's sentence in the reader's units, its heights written as on the chips: "From 5 m" under a chip that says 5 m.
String reachWords(Units u, String text) => u.usPlanWords(
      u.heightImperial ? text : text.replaceAllMapped(RegExp(r'(\d+) ft\b'), (m) => reachHeightText(u, int.parse(m[1]!))),
    );


/// The verdict words My spot uses (the website's Clear / Good day / Blocked).
String reachVerdictWords(PlanVerdict v) => switch (v) {
      PlanVerdict.likely => 'Clear',
      PlanVerdict.marginal => 'Good day',
      PlanVerdict.unlikely => 'Blocked',
    };

/// The one sentence under the chart's title.
String sweepWords(PlanSweep s, Units units) {
  String h(int ft) => reachHeightText(units, ft);
  if (s.clearAtFt != null) return 'Clear from ${h(s.clearAtFt!)}.';
  if (s.workableAtFt != null) return 'Works on a good day from ${h(s.workableAtFt!)}; not clear even at ${h(s.rows.last.ft)}.';
  return 'Not reachable even at ${h(s.rows.last.ft)}.';
}

class HeightChart extends StatelessWidget {
  final PlanSweep sweep;

  /// The height in use, feet (marked on the chart), or null.
  final int? nowFt;

  /// A tap picks a height (feet); null makes the chart read-only.
  final ValueChanged<int>? onPick;

  /// The other end's name, for VoiceOver ("Signal margin to Hilltop by antenna height").
  final String name;
  final String title;
  final Units units;
  final double height;
  const HeightChart({
    super.key = const Key('height-chart'),
    required this.sweep,
    required this.units,
    required this.name,
    this.nowFt,
    this.onPick,
    this.title = 'How high does your antenna need to be?',
    this.height = 150,
  });

  int? get _nowIndex {
    final n = nowFt;
    if (n == null) return null;
    final i = sweep.rows.indexWhere((r) => r.ft >= n);
    return i < 0 ? sweep.rows.length - 1 : i;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final words = sweepWords(sweep, units);
    final nowI = _nowIndex;
    final colours = _HeightColours(
      clear: verdictColour(context, PlanVerdict.likely),
      marginal: verdictColour(context, PlanVerdict.marginal),
      blocked: verdictColour(context, PlanVerdict.unlikely),
      line: t.colorScheme.onSurface,
      grid: t.colorScheme.outlineVariant,
      zero: t.colorScheme.onSurfaceVariant,
      now: t.colorScheme.primary,
      label: t.colorScheme.onSurfaceVariant,
    );
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final pick = onPick;
    String rowWords(PlanSweepRow r) => '${reachHeightText(units, r.ft)}: ${dbWords(r.marginDb, signed: true)} (${reachVerdictWords(r.verdict)})';
    void step(int by) {
      if (pick == null) return;
      final i = ((nowI ?? 0) + by).clamp(0, sweep.rows.length - 1);
      pick(sweep.rows[i].ft);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: t.textTheme.titleSmall),
      Text(words, key: const Key('height-chart-words'), style: t.textTheme.bodyMedium),
      const SizedBox(height: 6),
      Semantics(
        container: true,
        label: 'Signal margin to $name by antenna height. $words',
        value: nowI == null ? null : rowWords(sweep.rows[nowI]),
        // An adjustable element names the value either way (the profile chart does the same).
        increasedValue: pick == null ? null : rowWords(sweep.rows[((nowI ?? -1) + 1).clamp(0, sweep.rows.length - 1)]),
        decreasedValue: pick == null ? null : rowWords(sweep.rows[((nowI ?? 1) - 1).clamp(0, sweep.rows.length - 1)]),
        onIncrease: pick == null ? null : () => step(1),
        onDecrease: pick == null ? null : () => step(-1),
        child: ExcludeSemantics(
          child: LayoutBuilder(builder: (context, box) {
            final size = Size(box.maxWidth, height);
            final painter = _HeightPainter(sweep: sweep, nowIndex: nowI, colours: colours, textScaler: scaler, textStyle: t.textTheme.labelSmall ?? const TextStyle(fontSize: 11), units: units);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: pick == null
                  ? null
                  : (d) {
                      final i = painter.indexAt(d.localPosition.dx, size.width);
                      if (i != null) pick(sweep.rows[i].ft);
                    },
              child: CustomPaint(key: const Key('height-chart-paint'), size: size, painter: painter),
            );
          }),
        ),
      ),
      const SizedBox(height: 4),
      Wrap(spacing: 12, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _Key(colour: colours.clear, text: 'Clear (fade margin kept)'),
        _Key(colour: colours.marginal, text: 'Good day only'),
        if (pick != null) Text('Tap a height to try it.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      ]),
    ]);
  }
}

class _Key extends StatelessWidget {
  final Color colour;
  final String text;
  const _Key({required this.colour, required this.text});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 12, height: 12, decoration: BoxDecoration(color: colour.withValues(alpha: 0.35), border: Border.all(color: colour), borderRadius: BorderRadius.circular(3))),
      const SizedBox(width: 4),
      Text(text, style: t.textTheme.bodySmall),
    ]);
  }
}

@immutable
class _HeightColours {
  final Color clear, marginal, blocked, line, grid, zero, now, label;
  const _HeightColours({required this.clear, required this.marginal, required this.blocked, required this.line, required this.grid, required this.zero, required this.now, required this.label});

  @override
  bool operator ==(Object o) =>
      o is _HeightColours && o.clear == clear && o.marginal == marginal && o.blocked == blocked && o.line == line && o.grid == grid && o.zero == zero && o.now == now && o.label == label;
  @override
  int get hashCode => Object.hash(clear, marginal, blocked, line, grid, zero, now, label);
}

class _HeightPainter extends CustomPainter {
  final PlanSweep sweep;
  final int? nowIndex;
  final _HeightColours colours;
  final TextScaler textScaler;
  final TextStyle textStyle;
  final Units units;
  _HeightPainter({required this.sweep, required this.nowIndex, required this.colours, required this.textScaler, required this.textStyle, required this.units});

  static const double _l = 34, _r = 8, _t = 10, _b = 32;

  double _x(int i, double w) => _l + i * (w - _l - _r) / math.max(1, sweep.rows.length - 1);

  /// The height index nearest to [dx], or null outside the plot.
  int? indexAt(double dx, double w) {
    if (sweep.rows.isEmpty) return null;
    var best = 0;
    var bestD = double.infinity;
    for (var i = 0; i < sweep.rows.length; i++) {
      final d = (dx - _x(i, w)).abs();
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    final gap = (w - _l - _r) / math.max(1, sweep.rows.length - 1);
    return bestD <= math.max(gap / 2, 14) ? best : null;
  }

  void _text(Canvas c, String s, Offset at, {TextAlign align = TextAlign.left, Color? colour}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: textStyle.copyWith(color: colour ?? colours.label)),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
    final dx = switch (align) { TextAlign.right => at.dx - tp.width, TextAlign.center => at.dx - tp.width / 2, _ => at.dx };
    tp.paint(c, Offset(dx, at.dy - tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rows = sweep.rows;
    if (rows.length < 2) return;
    final w = size.width, h = size.height;
    final lo = math.min(-20.0, rows.map((r) => r.marginDb).reduce(math.min));
    final hi = math.max(10.0, rows.map((r) => r.marginDb).reduce(math.max));
    double y(double v) => _t + (hi - v) * (h - _t - _b) / (hi - lo);
    final left = _l, right = w - _r;
    // the bands: clear above 0, good day from 0 to -10
    canvas.drawRect(Rect.fromLTRB(left, y(hi), right, y(0)), Paint()..color = colours.clear.withValues(alpha: 0.14));
    canvas.drawRect(Rect.fromLTRB(left, y(0), right, y(-10)), Paint()..color = colours.marginal.withValues(alpha: 0.14));
    // grid and dB ticks
    final ticks = <double>{hi, 0, -10, lo}.where((v) => v <= hi && v >= lo).toList();
    for (final v in ticks) {
      canvas.drawLine(Offset(left, y(v)), Offset(right, y(v)), Paint()
        ..color = v == 0 ? colours.zero : colours.grid
        ..strokeWidth = v == 0 ? 1.2 : 0.8);
      _text(canvas, v == 0 ? '0 dB' : '${v > 0 ? '+' : ''}${v.toStringAsFixed(0)}', Offset(left - 4, y(v)), align: TextAlign.right);
    }
    // the height in use
    final ni = nowIndex;
    if (ni != null) {
      canvas.drawLine(Offset(_x(ni, w), _t), Offset(_x(ni, w), h - _b), Paint()
        ..color = colours.now
        ..strokeWidth = 1.5);
    }
    // the line
    final path = Path();
    for (var i = 0; i < rows.length; i++) {
      final p = Offset(_x(i, w), y(rows[i].marginDb));
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(path, Paint()
      ..color = colours.line.withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeJoin = StrokeJoin.round);
    // the dots and height labels
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      final c = switch (r.verdict) { PlanVerdict.likely => colours.clear, PlanVerdict.marginal => colours.marginal, PlanVerdict.unlikely => colours.blocked };
      final p = Offset(_x(i, w), y(r.marginDb));
      canvas.drawCircle(p, i == ni ? 5 : 3.2, Paint()..color = c);
      if (i == ni) {
        canvas.drawCircle(p, 5, Paint()
          ..color = colours.now
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
      }
      if (i % 2 == 0 || i == rows.length - 1) {
        final label = units.heightImperial ? '${r.ft}' : feetToMetres(r.ft).toStringAsFixed(feetToMetres(r.ft) < 10 ? 1 : 0);
        _text(canvas, label, Offset(p.dx, h - _b + 10), align: TextAlign.center);
      }
    }
    _text(canvas, '${units.heightUnit} above ground', Offset(right, h - 6), align: TextAlign.right);
  }

  @override
  bool shouldRepaint(covariant _HeightPainter o) =>
      o.sweep != sweep || o.nowIndex != nowIndex || o.colours != colours || o.textScaler != textScaler || o.textStyle != textStyle || o.units != units;
}
