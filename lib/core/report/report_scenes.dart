// What each map of the report shows, as places on the ground: the screens draw it on a live map, the cards, the picture
// and the PDF over a still of the same base map. The website has the same in src/components/me/drive-report/scenes.ts
// (meshcore-insights). Pure Dart.
import 'dart:math' as math;

import '../hex_cells.dart' show HexPoint;
import 'report_model.dart';
import 'report_words.dart';
import 'shapes.dart';

class SceneArea {
  final List<HexPoint> ring;
  final Ink ink;
  const SceneArea(this.ring, this.ink);
}

class SceneLine {
  final List<HexPoint> pts;
  final Ink ink;
  final double width, o;

  /// Drawn above the areas.
  final bool dash, over;
  const SceneLine(this.pts, this.ink, {required this.width, this.o = 1, this.dash = false, this.over = false});
}

/// A mark. [ring]: hollow. [n]: a number in it. [id]: can be tapped. Later ones lie on top.
class SceneDot {
  final HexPoint at;
  final double r;
  final Ink ink;
  final bool ring;
  final String? id, n, name;
  const SceneDot(this.at, this.r, this.ink, {this.ring = false, this.id, this.n, this.name});
}

typedef SceneBounds = ({double south, double west, double north, double east});

class Scene {
  final List<SceneArea> areas;
  final List<SceneLine> lines;
  final List<SceneDot> dots;
  final SceneBounds? bounds;
  final double maxZoom;
  const Scene({this.areas = const [], this.lines = const [], this.dots = const [], this.bounds, this.maxZoom = 15});
}

SceneBounds? boundsOfPoints(Iterable<HexPoint> v) {
  if (v.isEmpty) return null;
  var s = double.infinity, w = double.infinity, n = -double.infinity, e = -double.infinity;
  for (final p in v) {
    s = math.min(s, p.lat);
    n = math.max(n, p.lat);
    w = math.min(w, p.lon);
    e = math.max(e, p.lon);
  }
  const pad = 0.0015;
  return (south: s - pad, west: w - pad, north: n + pad, east: e + pad);
}

/// The track in the pieces that may be shown.
List<List<HexPoint>> _track(ReportModel m) {
  final out = <List<HexPoint>>[[]];
  for (final x in m.points) {
    if (x.hidden) {
      out.add([]);
    } else {
      out.last.add(HexPoint(x.p.lat, x.p.lon));
    }
  }
  return [for (final v in out) if (v.length > 1) v];
}

enum MapMode {
  signal('Signal'),
  replies('Replies'),
  noise('Noise'),
  speed('Speed'),
  elevation('Elev.');

  final String label;
  const MapMode(this.label);

  /// Whether the drive has something to color by.
  bool has(ReportModel m) => switch (this) {
        signal || replies => true,
        noise => m.sent.any((s) => s.ping.noiseFloorDbm != null),
        speed => m.sent.any((s) => s.ping.speedMps != null),
        elevation => m.sent.any((s) => m.altOf(s.ping) != null),
      };
}

typedef KeyItem = ({String label, Ink ink, bool ring});

/// Four steps, quiet to strong, for readings that are not signal.
const List<Ink> _steps = [Ink.s0, Ink.b, Ink.s3, Ink.a];

/// The main map: every ping sent, colored by the reading picked, and the repeaters heard. The key is empty for signal,
/// whose key is the signal list of the charts.
({Scene scene, List<KeyItem> key}) driveScene(ReportModel m, MapMode mode, ReportFmt f, {String? selected}) {
  final sent = [for (final s in m.sent) if (!s.hidden) s];
  double? value(int i) {
    final p = sent[i].ping;
    return switch (mode) {
      MapMode.signal => null,
      MapMode.replies => sent[i].repeaters.toDouble(),
      MapMode.noise => p.noiseFloorDbm,
      MapMode.speed => p.speedMps == null ? null : f.speed(p.speedMps!),
      MapMode.elevation => m.altOf(p) == null ? null : f.height(m.altOf(p)!),
    };
  }

  final key = <KeyItem>[];
  final cuts = <int>[];
  if (mode == MapMode.replies) {
    for (final (i, l) in const ['No reply', '1 repeater', '2', '3 or more'].indexed) {
      key.add((label: l, ink: _steps[i], ring: false));
    }
  } else if (mode != MapMode.signal) {
    final v = [for (var i = 0; i < sent.length; i++) ?value(i)]..sort();
    final unit = mode == MapMode.noise ? 'dBm' : (mode == MapMode.speed ? f.speedUnit : f.heightUnit);
    if (v.isNotEmpty) {
      for (final q in const [0.25, 0.5, 0.75]) {
        final c = v[(q * (v.length - 1)).floor()].round();
        if (!cuts.contains(c)) cuts.add(c);
      }
      key.add((label: 'Under ${intText(cuts.first)} $unit', ink: _steps.first, ring: false));
      for (final (i, c) in cuts.indexed) {
        key.add((label: i == cuts.length - 1 ? '${intText(c)} and up' : '${intText(c)} to ${intText(cuts[i + 1])}', ink: _steps[i + 1], ring: false));
      }
    }
  }
  Ink? ink(int i) {
    if (mode == MapMode.signal) return bandInk(sent[i].bandFor(m.sf));
    final v = value(i);
    if (v == null) return null;
    return mode == MapMode.replies ? _steps[math.min(3, v.round())] : _steps[cuts.where((c) => v >= c).length];
  }

  final lines = _track(m), dots = <SceneDot>[];
  // pings without a reply lie under the others
  for (final silent in const [true, false]) {
    for (final (i, s) in sent.indexed) {
      if ((s.bandFor(m.sf) == 0) != silent) continue;
      final c = ink(i);
      if (c != null) dots.add(SceneDot(HexPoint(s.ping.lat, s.ping.lon), s.ping.id == selected ? 8 : 5, c, id: s.ping.id));
    }
  }
  final pings = [for (final d in dots) d.at];
  for (final r in m.named.reversed) {
    if (r.position != null && r.hexes.isNotEmpty) dots.add(SceneDot(r.position!, 6, Ink.b, ring: true, id: 'r:${r.id}', name: r.label));
  }
  return (
    scene: Scene(lines: [for (final l in lines) SceneLine(l, Ink.ink, width: 2, o: 0.5)], dots: dots, bounds: boundsOfPoints(lines.isNotEmpty ? [for (final l in lines) ...l] : pings)),
    key: key,
  );
}

/// Which readings a repeater's map shows.
enum Heard {
  all('All'),
  replies('Replies'),
  overheard('Overheard');

  final String label;
  const Heard(this.label);
  List<Reading> of(ReportRepeater r) => this == all ? r.readings : [for (final x in r.readings) if ((x.kind == ReadingKind.overheard) == (this == overheard)) x];
}

Scene repeaterScene(ReportModel m, ReportRepeater r, {bool big = false, List<ReportHex>? hexes}) {
  final cells = hexes ?? r.hexes, at = r.position;
  return Scene(
    areas: [for (final h in cells) SceneArea(h.ring, bandInk(h.band))],
    lines: [
      for (final l in _track(m)) SceneLine(l, Ink.ink, width: 1.5, o: 0.3, dash: true),
      if (at != null) for (final h in cells) SceneLine([at, h.center], bandInk(h.band), width: big ? 2 : 1.6, o: 0.9, over: true),
    ],
    dots: [if (at != null) SceneDot(at, big ? 7 : 5, Ink.b, ring: true, name: big ? r.label : null)],
    bounds: boundsOfPoints([for (final h in cells) ...h.ring, ?at]),
    maxZoom: 13.6,
  );
}

Ink reachInk(FloodClass c) => switch (c) { FloodClass.reached => Ink.a, FloodClass.repeated => Ink.b, FloodClass.none => Ink.s0 };
const List<KeyItem> reachKey = [(label: 'Reached an observer', ink: Ink.a, ring: false), (label: 'Repeated nearby', ink: Ink.b, ring: false), (label: 'No repeat recorded', ink: Ink.s0, ring: false)];

Scene reachScene(ReportModel m, RouteFigures r) {
  final lines = _track(m);
  final dots = [
    for (final c in const [FloodClass.none, FloodClass.repeated, FloodClass.reached])
      for (final x in r.floods)
        if (!x.hidden && x.cls == c) SceneDot(x.at, 5.5, reachInk(c), id: x.id),
  ];
  return Scene(lines: [for (final l in lines) SceneLine(l, Ink.ink, width: 1.5, o: 0.35)], dots: dots, bounds: boundsOfPoints(lines.isNotEmpty ? [for (final l in lines) ...l] : [for (final d in dots) d.at]));
}

/// One flood: the picked route in orange with its stops numbered, every other route thin and gray. A line stops at a
/// repeater with no known place.
Scene floodScene(FloodView x, int pick) {
  final start = x.hidden ? null : x.at, sel = pick < x.routes.length ? x.routes[pick] : null;
  List<List<HexPoint>> legsOf(List<RouteHop> hops) {
    final out = <List<HexPoint>>[];
    var run = [?start];
    for (final h in hops) {
      final p = h.place;
      if (p != null) {
        run.add(p);
      } else {
        if (run.length > 1) out.add(run);
        run = [];
      }
    }
    if (run.length > 1) out.add(run);
    return out;
  }

  final legs = <String, List<HexPoint>>{}, others = <String, HexPoint>{}, picked = {...?sel?.ids};
  for (final (i, r) in x.routes.indexed) {
    if (i == pick) continue;
    for (final l in legsOf(r.hops)) {
      for (var j = 1; j < l.length; j++) {
        legs['${l[j - 1].lat},${l[j - 1].lon},${l[j].lat},${l[j].lon}'] = [l[j - 1], l[j]];
      }
    }
    for (final (j, h) in r.hops.indexed) {
      if (h.place != null && !picked.contains(r.ids[j])) others[r.ids[j]] = h.place!;
    }
  }
  final main = sel == null ? const <List<HexPoint>>[] : legsOf(sel.hops);
  final stops = [for (final (i, h) in (sel?.hops ?? const <RouteHop>[]).indexed) if (h.place != null) SceneDot(h.place!, 10, Ink.a, ring: true, n: '${i + 1}', name: h.label)];
  return Scene(
    lines: [for (final l in legs.values) SceneLine(l, Ink.slate, width: 1.4, o: 0.55), for (final l in main) SceneLine(l, Ink.a, width: 3.5, over: true)],
    dots: [for (final p in others.values) SceneDot(p, 4, Ink.slate, ring: true), ...stops, if (start != null) SceneDot(start, 6.5, Ink.a, name: 'Your ping')],
    bounds: boundsOfPoints([?start, for (final l in legs.values) ...l, for (final l in main) ...l, for (final s in stops) s.at]),
    maxZoom: 14,
  );
}

/// The route of [x] with the most repeaters that can be drawn: a flood opens on it.
int bestRoute(FloodView x) {
  int drawn(FloodRoute r) {
    final on = r.hops.where((h) => h.place != null).length;
    return on - 2 * (r.hops.length - on);
  }

  var best = 0;
  for (var i = 0; i < x.routes.length; i++) {
    if (drawn(x.routes[i]) >= drawn(x.routes[best])) best = i;
  }
  return best;
}

// ------------------------------------------------------------------ a scene as shapes

typedef Project = Pt Function(HexPoint p);

/// The part of the world a still map shows: its middle in degrees (upright: Mercator degrees) and pixels per degree.
typedef StillView = ({double k, double cx, double cy, double w, double h});

double mercatorDeg(double lat) => math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) * 180 / math.pi;

/// [b] as large as it fits [w] by [h].
StillView stillView(SceneBounds b, double w, double h, {double pad = 24, double maxZoom = 15}) {
  final north = mercatorDeg(b.north), south = mercatorDeg(b.south);
  return (
    k: math.min(math.min((w - 2 * pad) / (b.east - b.west), (h - 2 * pad) / (north - south)), 256 * math.pow(2, maxZoom) / 360),
    cx: (b.west + b.east) / 2,
    cy: (north + south) / 2,
    w: w,
    h: h,
  );
}

/// Where places fall on such a map.
Project projectionOf(StillView v) => (p) => (v.w / 2 + (p.lon - v.cx) * v.k, v.h / 2 - (mercatorDeg(p.lat) - v.cy) * v.k);

bool _hits(List<double> a, List<double> b) => a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3];

/// The scene's marks as shapes. A name is left out when no side of its mark has room for it. [light]: on light paper.
List<Shape> sceneShapes(Scene scene, Project at, double w, double h, {bool light = false, double nameSize = 11.5, double marks = 1}) {
  final out = <Shape>[], k = marks;
  final Box clip = (x: 0, y: 0, w: w, h: h);
  Shape lineOf(SceneLine l) => PathShape([for (final p in l.pts) at(p)], stroke: l.ink, lw: l.width * k, o: l.o, dash: l.dash ? const [3, 3] : null, clip: clip);
  out.addAll([for (final l in scene.lines) if (!l.over) lineOf(l)]);
  for (final a in scene.areas) {
    final pts = [for (final p in a.ring) at(p)];
    out
      ..add(PathShape(pts, close: true, fill: a.ink, o: 0.62, clip: clip))
      ..add(PathShape(pts, close: true, stroke: a.ink, lw: 1.4 * k, clip: clip));
  }
  out.addAll([for (final l in scene.lines) if (l.over) lineOf(l)]);
  final taken = <List<double>>[], names = <({double x, double y, double r, String s})>[];
  for (final d in scene.dots) {
    final (x, y) = at(d.at);
    final r = d.r * k;
    if (x < -20 || y < -20 || x > w + 20 || y > h + 20) continue;
    out.add(d.ring ? DotShape(x, y, r, fill: Ink.paper, stroke: d.ink, lw: 2.4 * k, clip: clip) : DotShape(x, y, r, fill: d.ink, stroke: light ? Ink.paper : Ink.ink, lw: 0.7, clip: clip));
    if (d.n != null) out.add(TextShape(x, y + 4 * k, d.n!, size: 11 * k, bold: true, anchor: Anchor.middle, fill: Ink.ink, clip: clip));
    if (d.ring || d.name != null) taken.add([x - r - 1, y - r - 1, x + r + 1, y + r + 1]);
    if (d.name != null) names.add((x: x, y: y, r: r, s: d.name!));
  }
  // the last mark is the most important one, so it gets its name first
  for (final n in names.reversed) {
    final tw = textWidth(n.s, nameSize), g = n.r + 5;
    final spots = <(List<double>, double, double, Anchor)>[
      ([n.x + g, n.y - nameSize * 0.7, n.x + g + tw, n.y + nameSize * 0.6], n.x + g, n.y + nameSize * 0.35, Anchor.start),
      ([n.x - g - tw, n.y - nameSize * 0.7, n.x - g, n.y + nameSize * 0.6], n.x - g, n.y + nameSize * 0.35, Anchor.end),
      ([n.x - tw / 2, n.y - g - nameSize * 1.1, n.x + tw / 2, n.y - g], n.x, n.y - g - 1, Anchor.middle),
      ([n.x - tw / 2, n.y + g, n.x + tw / 2, n.y + g + nameSize * 1.2], n.x, n.y + g + nameSize * 0.8, Anchor.middle),
    ];
    for (final (q, x, y, anchor) in spots) {
      if (q[0] < 2 || q[1] < 2 || q[2] > w - 2 || q[3] > h - 2 || taken.any((t) => _hits(q, t))) continue;
      taken.add(q);
      out.add(TextShape(x, y, n.s, size: nameSize, anchor: anchor, fill: Ink.ink, halo: Ink.paper, clip: clip));
      break;
    }
  }
  return out;
}
