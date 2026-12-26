// The node symbols of the person's icon set (Map look, Andy Dec 11 2026; the website's src/components/map/symbols.ts `drawSymbol`, ported
// line for line so a repeater looks the same on meshsonar.com and in the app):
//   Beacon  a map pin standing on its tip; the head carries the role glyph, the outline is the status (observers: the platform orange).
//   Chart   flight-chart symbols: hexagon repeaters (ticks when heard today), square observers, rounded-square rooms.
//   Pulse   discs in the status colour with a soft glow when heard today; observers orange.
// People, sensors, phones and unknown nodes are small dots in every set. Sizes, colours and glyphs come from the Map Definition
// (`symbols.set.sets`, `glyphs`, `look`; lib/core/map_look.dart).
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/map_look.dart';
import 'node_symbol.dart' show SvgPath;

/// The freshness rings of the symbol set: `solid` (active), `dashed` (quiet), `none` (not heard lately; the symbol is faded).
typedef IconFreshness = ({String ring, double opacity});

/// Where the point is inside a sprite of [set] for [role] (logical points from the sprite's top left): a pin's tip, else the centre.
Offset iconAnchor(IconSetDef set, String role) =>
    set.anchorBottom && !MapLookSpec.dotRoles.contains(role) ? Offset(set.w / 2, set.h) : Offset(set.w / 2, set.h / 2);

/// How far above its point a marker's head is (0 for the centred sets and for dots), in sprite points.
double iconHeadLift(IconSetDef set, String role) => set.anchorBottom && !MapLookSpec.dotRoles.contains(role) ? set.headFromTip : 0;

final Map<String, List<(Path, bool)>> _glyphCache = {};
void _glyph(Canvas canvas, MapLookSpec spec, String role, Color colour, double x, double y, double size, double width) {
  final ops = _glyphCache.putIfAbsent(role, () => [for (final g in spec.glyph(role)) (SvgPath.parse(g.d), g.fill)]);
  canvas.save();
  canvas.translate(x, y);
  canvas.scale(size / 24);
  for (final (p, fill) in ops) {
    canvas.drawPath(
      p,
      Paint()
        ..style = fill ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = colour,
    );
  }
  canvas.restore();
}

void _shadowed(Canvas canvas, Path path, Color fill, {double blur = 4, double dy = 1, required int shadow}) {
  canvas.drawShadow(path.shift(Offset(0, dy - 1)), Color(shadow), blur / 2, false);
  canvas.drawPath(path, Paint()..color = fill);
}

Path _hexagon(double cx, double cy, double r) {
  final p = Path();
  for (var i = 0; i < 6; i++) {
    final a = math.pi / 6 + i * math.pi / 3;
    final x = cx + r * math.cos(a), y = cy + r * math.sin(a);
    i == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
  }
  return p..close();
}

void _dashed(Canvas canvas, Path path, Paint paint, double on, double off) {
  for (final m in path.computeMetrics()) {
    final n = math.max(1, (m.length / (on + off)).round());
    final step = m.length / n;
    for (var i = 0; i < n; i++) {
      canvas.drawPath(m.extractPath(i * step, i * step + step * on / (on + off)), paint);
    }
  }
}

/// Paints one symbol of [set] into a box of the set's sprite size whose top left is the canvas origin (scale the canvas first).
/// [plain] = no accent: on a map of paths a color always means a path.
/// [tint] = the colour-by fill (null = the status); [fresh] = the freshness ring and fade.
void paintIconSymbol(
  Canvas canvas, {
  required MapLookSpec spec,
  required IconSetDef set,
  required String role,
  required IconFreshness fresh,
  required bool dark,
  int? tint,
  double opacity = 1,
  bool plain = false,
}) {
  final t = dark;
  final status = Color(tint ?? spec.plain.of(t));
  final dot = MapLookSpec.dotRoles.contains(role), obs = role == 'observer';
  final a = (fresh.opacity * opacity).clamp(0.0, 1.0);
  final layer = a < 1;
  if (layer) canvas.saveLayer(Rect.fromLTWH(-8, -8, set.w + 16, set.h + 16), Paint()..color = Color.fromRGBO(0, 0, 0, a));
  const shadow = 0x80000000;
  final cx = set.w / 2;
  final paper = Color(spec.paper.of(t)), ink = Color(spec.ink.of(t)), accent = plain ? ink : Color(spec.accent.of(t));
  if (role == 'plan') {
    _paintPlan(canvas, spec, set, fresh, t, tint);
  } else if (dot) {
    final cy = set.h / 2, r = set.dotR;
    final fill = tint != null ? Color(tint) : ink;
    final circle = Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
    if (set.isChart) {
      canvas.drawPath(circle, Paint()..color = paper);
      canvas.drawCircle(Offset(cx, cy), r * 0.66, Paint()..color = fill);
    } else {
      _shadowed(canvas, circle, fill, blur: 3, shadow: shadow);
      canvas.drawPath(
        circle,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = paper,
      );
      if (set.isBeacon && r >= 7) _glyph(canvas, spec, role, paper, cx - r * 0.78, cy - r * 0.8, r * 1.56, 2.4);
    }
  } else if (set.isBeacon) {
    final r = set.headR, cy = set.h - set.headFromTip, tip = set.h - 1.2;
    final pin = Path()
      ..addArc(Rect.fromCircle(center: Offset(cx, cy), radius: r), math.pi * 0.79, math.pi * 1.42)
      ..lineTo(cx, tip)
      ..close();
    _shadowed(canvas, pin, obs ? accent : paper, blur: 5, dy: 2, shadow: shadow);
    canvas.drawPath(
      pin,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeJoin = StrokeJoin.round
        ..color = obs ? Color(spec.rim.of(t)) : status,
    );
    if (fresh.ring == 'dashed' && !obs) {
      _dashed(
        canvas,
        pin,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..color = paper,
        3.2,
        2.6,
      );
    }
    final g = r * 1.36;
    _glyph(canvas, spec, role, obs ? (plain ? paper : Color(spec.onAccent.of(t))) : (role == 'repeater' ? accent : ink), cx - g / 2, cy - g / 2 - 0.6, g, 2.2);
  } else if (set.isChart) {
    final cy = set.h / 2, r = set.headR;
    if (obs || role == 'room') {
      final s = r * 1.5;
      final box = Path()..addRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, cy), width: s, height: s), Radius.circular(role == 'room' ? 6 : 3.2)));
      canvas.drawPath(box, Paint()..color = paper.withValues(alpha: 0.94));
      canvas.drawPath(
        box,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.3
          ..color = obs ? accent : status,
      );
      _glyph(canvas, spec, role, obs ? accent : ink, cx - s * 0.43, cy - s * 0.46, s * 0.86, 2.4);
    } else {
      final hex = _hexagon(cx, cy, r);
      canvas.drawPath(hex, Paint()..color = paper.withValues(alpha: 0.94));
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = status;
      canvas.drawPath(hex, line);
      if (fresh.ring == 'solid') {
        line.strokeWidth = 1.7;
        for (var i = 0; i < 6; i++) {
          final an = math.pi / 6 + i * math.pi / 3;
          canvas.drawLine(Offset(cx + (r + 1.5) * math.cos(an), cy + (r + 1.5) * math.sin(an)), Offset(cx + (r + 3.4) * math.cos(an), cy + (r + 3.4) * math.sin(an)), line);
        }
      }
      if (fresh.ring == 'dashed') _dashed(canvas, _hexagon(cx, cy, r + 2.6), line..strokeWidth = 1.2, 3, 2.4);
      canvas.drawCircle(Offset(cx, cy), r * 0.22, Paint()..color = ink);
      canvas.drawCircle(
        Offset(cx, cy),
        r * 0.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = ink,
      );
    }
  } else {
    final cy = set.h / 2, r = set.headR, fill = obs ? accent : status;
    if (fresh.ring == 'solid') {
      canvas.drawCircle(Offset(cx, cy), r + 6.2, Paint()..color = fill.withValues(alpha: 0.22));
      canvas.drawCircle(Offset(cx, cy), r + 3.2, Paint()..color = fill.withValues(alpha: 0.18));
    }
    final body = role == 'room'
        ? (Path()..addRRect(RRect.fromRectAndRadius(Rect.fromCircle(center: Offset(cx, cy), radius: r), const Radius.circular(7))))
        : (Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r)));
    _shadowed(canvas, body, fill, shadow: shadow);
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = Color(spec.rim.of(t));
    fresh.ring == 'dashed' ? _dashed(canvas, body, rim, 3.4, 2.6) : canvas.drawPath(body, rim);
    final g = r * 1.5;
    _glyph(canvas, spec, role, obs ? (plain ? paper : Color(spec.onAccent.of(t))) : Color(spec.paper.dark), cx - g / 2, cy - g / 2, g, 2.4);
  }
  if (layer) canvas.restore();
}

/// The `plan` role (a planned repeater site in the Planner): the set's repeater body (Beacon pin, Chart hexagon, Pulse disc) filled
/// with the plan colour (`symbols.plan.colours.disc`, or [tint] for a target), the tower glyph in the plan icon colour, and a ring
/// around the head in the plan ring colour: dashed while planned (`fresh.ring` dashed), solid once installed, none for `none`.
void _paintPlan(Canvas canvas, MapLookSpec spec, IconSetDef set, IconFreshness fresh, bool t, int? tint) {
  const shadow = 0x80000000;
  final disc = Color(tint ?? spec.planDiscOr.of(t)), ring = Color(tint ?? spec.planRingOr.of(t)), icon = Color(spec.planIconOr.of(t));
  final rim = Color(spec.rim.of(t));
  final cx = set.w / 2, r = set.headR;
  final double cy;
  final Path body;
  if (set.isBeacon) {
    cy = set.h - set.headFromTip;
    body = Path()
      ..addArc(Rect.fromCircle(center: Offset(cx, cy), radius: r), math.pi * 0.79, math.pi * 1.42)
      ..lineTo(cx, set.h - 1.2)
      ..close();
  } else if (set.isChart) {
    cy = set.h / 2;
    body = _hexagon(cx, cy, r);
  } else {
    cy = set.h / 2;
    body = Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
  }
  _shadowed(canvas, body, disc, blur: set.isBeacon ? 5 : 4, dy: set.isBeacon ? 2 : 1, shadow: shadow);
  canvas.drawPath(
    body,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeJoin = StrokeJoin.round
      ..color = rim,
  );
  final g = r * (set.isBeacon ? 1.36 : 1.5);
  _glyph(canvas, spec, 'repeater', icon, cx - g / 2, cy - g / 2 - (set.isBeacon ? 0.6 : 0), g, 2.2);
  if (fresh.ring == 'none') return;
  final around = Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r + 3.6));
  final line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..color = ring;
  fresh.ring == 'dashed' ? _dashed(canvas, around, line, 3.4, 2.6) : canvas.drawPath(around, line);
}

/// One symbol with its POINT at [point] (a map marker): a pin's tip or a disc's centre, scaled by [scale].
void paintIconAt(
  Canvas canvas,
  Offset point, {
  required MapLookSpec spec,
  required IconSetDef set,
  required String role,
  required IconFreshness fresh,
  required bool dark,
  int? tint,
  double scale = 1,
  double opacity = 1,
  bool plain = false,
}) {
  final a = iconAnchor(set, role);
  canvas.save();
  canvas.translate(point.dx, point.dy);
  canvas.scale(scale);
  canvas.translate(-a.dx, -a.dy);
  paintIconSymbol(canvas, spec: spec, set: set, role: role, fresh: fresh, dark: dark, tint: tint, opacity: opacity, plain: plain);
  canvas.restore();
}
