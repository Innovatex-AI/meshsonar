// Several paths on one map and in one list (Dec 26 2026): the ONE model every page uses, the same as the website's
// src/lib/analyzer/path-model.ts.
//   path   = one ordered list of repeaters. It keeps its number for good; a filter never renumbers.
//   color  = belongs to the path. Six at once (MapPathStyle.multi), the rest gray until one is picked.
//   link   = two repeaters in a row. Where several colored paths use one, they run side by side.
// Pure Dart: no Flutter imports. The colors by number are pinned by test/fixtures/path-model.fixture.json, the website's own cases.
import 'dart:math' as math;

/// How many paths have a color at once.
const int kPathColours = 6;

/// The slot of a line that stands for many paths.
const int kSharedSlot = -2;

/// One stop of a path. [n] is its place in it (1 = the first repeater, 0 = the sender); a stop with no position is named, never drawn.
class PathStop {
  final int n;
  final String? key;
  final String name;
  final double? lat, lon;

  /// False = the best match, not proven: its links are dashed.
  final bool sure;
  const PathStop({required this.n, this.key, required this.name, this.lat, this.lon, this.sure = true});
  bool get placed => lat != null && lon != null;
}

/// An observer that heard a path. One that keeps its place private has no position: it is named and gets no line.
class PathHearer {
  final String name;
  final double? lat, lon, snr;
  const PathHearer({required this.name, this.lat, this.lon, this.snr});
  bool get placed => lat != null && lon != null;
}

/// One line on the map: [n] = its path's number, [slot] = its color (-1 = gray), [last] = the thin leg on to an observer.
class PathLeg {
  final double aLat, aLon, bLat, bLon;
  final bool sure, last;
  final int n, slot;

  /// How far it is moved to its side, in steps of the gap ([sideBySide]).
  final double off;

  /// Not empty = one line that stands for all these paths over the link ([slot] is [kSharedSlot] then).
  final List<({int n, int slot})> many;
  const PathLeg(this.aLat, this.aLon, this.bLat, this.bLon, {this.sure = true, this.last = false, this.n = 0, this.slot = 0, this.off = 0, this.many = const []});

  String get _a => '$aLon,$aLat';
  String get _b => '$bLon,$bLat';
  bool get _flip => _a.compareTo(_b) > 0;

  /// The same for both directions.
  String get link => _flip ? '$_b|$_a' : '$_a|$_b';
  PathLeg _with(double off) => _flip
      ? PathLeg(bLat, bLon, aLat, aLon, sure: sure, last: last, n: n, slot: slot, off: off)
      : PathLeg(aLat, aLon, bLat, bLon, sure: sure, last: last, n: n, slot: slot, off: off);
  /// Likely is a dashed line. A gray line, for one path or for many, is always solid.
  bool get dashed => !sure && slot >= 0;

  PathLeg _as(({int n, int slot}) p) => PathLeg(aLat, aLon, bLat, bLon, sure: sure, last: last, n: p.n, slot: p.slot);
}

class PathItem {
  /// 1-based, for good.
  final int n;
  final String id;
  final List<PathStop> hops;

  /// The sender, when its place is known.
  final PathStop? from;

  /// A direct packet: [hops] are the route still ahead, so no line runs on to the observer.
  final bool ahead;

  /// Packets (a repeater's paths) or copies (a packet's paths).
  final int count;
  final DateTime? lastAt;
  final List<PathHearer> heardBy;
  const PathItem({required this.n, required this.id, required this.hops, this.from, this.ahead = false, this.count = 1, this.lastAt, this.heardBy = const []});

  List<String> get names => [for (final h in hops) h.name];

  /// The stops with a position, the sender first.
  List<PathStop> get placed => [if (from?.placed ?? false) from!, for (final h in hops) if (h.placed) h];
  List<PathStop> get unplaced => [for (final h in hops) if (!h.placed) h];

  /// Its lines: two stops in a row that both have a position, then from the last repeater to each observer that heard it. Nothing is
  /// ever drawn over a stop that has none.
  List<PathLeg> legs([int slot = 0]) {
    final out = <PathLeg>[];
    var end = (from?.placed ?? false) ? from : null;
    for (final h in hops) {
      if (!h.placed) {
        end = null;
        continue;
      }
      if (end != null && (end.lat != h.lat || end.lon != h.lon)) {
        out.add(PathLeg(end.lat!, end.lon!, h.lat!, h.lon!, sure: end.sure && h.sure, n: n, slot: slot));
      }
      end = h;
    }
    if (ahead || end == null) return out;
    final seen = <(double, double)>{};
    for (final o in heardBy) {
      if (!o.placed || !seen.add((o.lat!, o.lon!)) || (o.lat == end.lat && o.lon == end.lon)) continue;
      out.add(PathLeg(end.lat!, end.lon!, o.lat!, o.lon!, sure: end.sure, last: true, n: n, slot: slot));
    }
    return out;
  }
}

/// Which color (0 to 5) each path gets, in list order (give it the ones that can be drawn); a path without one is gray. The color that
/// goes with the number comes first, else the first one free.
Map<int, int> pathSlots(Iterable<int> ns) {
  final out = <int, int>{}, free = {for (var i = 0; i < kPathColours; i++) i}, first = ns.take(kPathColours).toList();
  for (final n in first) {
    final want = (n - 1) % kPathColours;
    if (free.remove(want)) out[n] = want;
  }
  for (final n in first) {
    if (out.containsKey(n)) continue;
    final s = free.reduce(math.min);
    free.remove(s);
    out[n] = s;
  }
  return out;
}

enum PathLength {
  direct('Direct'),
  short('1 to 3'),
  medium('4 to 6'),
  long('7 or more');

  final String label;
  const PathLength(this.label);
  bool fits(int hops) => switch (this) { direct => hops == 0, short => hops >= 1 && hops <= 3, medium => hops >= 4 && hops <= 6, long => hops >= 7 };
}

enum PathOrder { listed, latest, longest }

/// What the list and the map show. Null = any.
class PathFilter {
  final String? heardBy, through;
  final PathLength? length;
  final PathOrder order;
  const PathFilter({this.heardBy, this.through, this.length, this.order = PathOrder.listed});
  bool get narrows => heardBy != null || through != null || length != null;
}

List<PathItem> filterPaths(List<PathItem> items, PathFilter f) {
  final out = [
    for (final p in items)
      if ((f.length?.fits(p.hops.length) ?? true) &&
          (f.heardBy == null || p.heardBy.any((o) => o.name == f.heardBy)) &&
          (f.through == null || p.hops.any((h) => h.key == f.through)))
        p,
  ];
  int t(PathItem p) => p.lastAt?.millisecondsSinceEpoch ?? 0;
  int by(int c, PathItem a, PathItem b) => c != 0 ? c : a.n.compareTo(b.n);
  switch (f.order) {
    case PathOrder.listed:
      break;
    case PathOrder.latest:
      out.sort((a, b) => by(t(b).compareTo(t(a)), a, b));
    case PathOrder.longest:
      out.sort((a, b) => by(b.hops.length.compareTo(a.hops.length), a, b));
  }
  return out;
}

/// A path with no repeater in it. A direct packet drops each repeater as it passes, so an empty one does not say it came straight from its sender.
String noHopsText({required bool ahead}) => ahead ? 'Direct packet: no repeater left ahead' : 'Straight from the sender: no repeater carried it';

/// "Direct", "1 hop", "3 hops".
String hopsText(int n) => n == 0 ? 'Direct' : '$n ${n == 1 ? 'hop' : 'hops'}';

/// The repeaters on these paths, the busiest first, each once per path. [self] is left out.
List<({String key, String name, int paths})> pathRepeaters(List<PathItem> items, {String? self}) {
  final names = <String, String>{}, count = <String, int>{};
  for (final p in items) {
    for (final h in {for (final h in p.hops) if (h.key != null && h.key != self) h.key!: h}.values) {
      names.putIfAbsent(h.key!, () => h.name.startsWith('Likely ') ? h.name.substring(7) : h.name);
      count.update(h.key!, (c) => c + 1, ifAbsent: () => 1);
    }
  }
  return [for (final e in count.entries) (key: e.key, name: names[e.key]!, paths: e.value)]
    ..sort((a, b) => b.paths != a.paths ? b.paths.compareTo(a.paths) : a.name.compareTo(b.name));
}

/// What stands out over [items].
class PathFacts {
  /// The repeater on the most paths, when it is on more than one.
  final ({String key, String name, int paths})? top;
  final PathItem? longest;

  /// The weakest reading where a copy was heard: only the last leg has one.
  final ({int n, String name, double snr})? weakest;
  const PathFacts({this.top, this.longest, this.weakest});

  factory PathFacts.of(List<PathItem> items, {String? self}) {
    final reps = pathRepeaters(items, self: self);
    PathItem? longest;
    ({int n, String name, double snr})? weakest;
    for (final p in items) {
      if (longest == null || p.hops.length > longest.hops.length) longest = p;
      for (final o in p.heardBy) {
        if (o.snr != null && (weakest == null || o.snr! < weakest.snr)) weakest = (n: p.n, name: o.name, snr: o.snr!);
      }
    }
    return PathFacts(top: items.length > 1 && reps.isNotEmpty && reps.first.paths > 1 ? reps.first : null, longest: longest, weakest: weakest);
  }
}

/// How each link is drawn. Up to three colored paths over it run side by side, always in color order, whichever way each one runs; from
/// [sharedFrom] on they are one line that stands for all of them, and each path has its own color again where it leaves. Gray links are
/// drawn once, in the middle, and not where a colored one runs.
List<PathLeg> sideBySide(List<PathLeg> legs, {int sharedFrom = 4}) {
  final by = <String, List<PathLeg>>{};
  for (final l in legs) {
    (by[l.link] ??= []).add(l);
  }
  final seen = <String>{}, out = <PathLeg>[];
  for (final l in legs) {
    final k = l.link, on = by[k]!, v = {for (final x in on) if (x.slot >= 0) x.slot}.toList()..sort();
    final many = v.length >= sharedFrom, slot = many ? kSharedSlot : l.slot;
    if (!seen.add('$k|$slot') || (slot == -1 && v.isNotEmpty)) continue;
    if (many) {
      final paths = {for (final x in on) x.n: (n: x.n, slot: x.slot)}.values.toList()..sort((a, b) => a.n.compareTo(b.n));
      out.add(PathLeg(l.aLat, l.aLon, l.bLat, l.bLon, sure: on.any((x) => x.sure), last: on.every((x) => x.last), slot: slot, many: paths));
    } else {
      out.add(l._with(slot < 0 ? 0 : v.indexOf(slot) - (v.length - 1) / 2));
    }
  }
  return out;
}

typedef Spot = ({double x, double y});
const _marks = [0.5, 0.35, 0.65, 0.2, 0.8, 0.1, 0.9];

/// How far beside its line a number may stand, the first choice first; the others are only for one that would cover another number.
const _on = [0, 20, -20], _beside = [17, -17, 34, -34, 51, -51], _clearPx = 21;
double _dist(double ax, double ay, double bx, double by) => math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by));

/// The number of each path on its own line: on the longest link that only it uses, else on the one it shares with the fewest; kept off
/// [keepOff] (the stops) and off each other. A path that never has a line to itself carries its number on one that stands for many. A line too short to carry its number has it beside it; where it
/// would cover another number ([taken] are the ones already placed), on the other side or farther out. [gap] = pixels between two lines.
List<({int n, int slot, double x, double y})> chipSpots(List<PathLeg> legs, Spot Function(double lat, double lon) at, {List<Spot> keepOff = const [], List<Spot> taken = const [], double gap = 5}) {
  final users = <String, int>{};
  for (final l in legs) {
    users.update(l.link, (c) => c + 1, ifAbsent: () => 1);
  }
  final out = <({int n, int slot, double x, double y})>[];
  final own = {for (final l in legs) if (l.slot >= 0) l.slot};
  final all = [
    for (final l in legs) if (l.slot >= 0) l,
    for (final l in legs)
      for (final p in l.many) if (p.slot >= 0 && !own.contains(p.slot)) l._as(p),
  ];
  for (final slot in {for (final l in all) l.slot}.toList()..sort()) {
    var best = double.negativeInfinity, clear = false, doneAt = 0;
    ({int n, int slot, double x, double y})? spot;
    for (final (step, l) in [for (var i = 0; i < _beside.length; i++) for (final l in all) (i, l)]) {
      if (clear && step > doneAt) break;
      if (l.slot != slot) continue;
      final a = at(l.aLat, l.aLon), b = at(l.bLat, l.bLon), len = _dist(a.x, a.y, b.x, b.y);
      if (len == 0) continue;
      final ux = -(b.y - a.y) / len, uy = (b.x - a.x) / len, away = len < 48 ? _beside : _on;
      if (step >= away.length) continue;
      final side = l.off * gap + away[step];
      for (final t in _marks) {
        final x = a.x + (b.x - a.x) * t + ux * side, y = a.y + (b.y - a.y) * t + uy * side;
        var near = 60.0;
        for (final o in out) {
          near = math.min(near, _dist(o.x, o.y, x, y));
        }
        for (final o in taken) {
          near = math.min(near, _dist(o.x, o.y, x, y));
        }
        final free = near >= _clearPx;
        for (final o in keepOff) {
          near = math.min(near, _dist(o.x, o.y, x, y));
        }
        final score = (free ? 0 : -2000) + math.min(len, 160) / users[l.link]! + (near < 24 ? -600 + near * 10 : near) - (l.last ? 40 : 0) - (t - 0.5).abs() * 10;
        if (score > best) {
          best = score;
          if (free) (clear, doneAt) = (true, step);
          spot = (n: l.n, slot: slot, x: x, y: y);
        }
      }
    }
    if (spot != null) out.add(spot);
  }
  return out;
}

/// "5 paths" on a line that stands for all of them: once for the same paths in a row, on their longest link, where it has room.
List<({String text, double x, double y})> countSpots(List<PathLeg> legs, Spot Function(double lat, double lon) at, {List<Spot> keepOff = const []}) {
  final groups = <String, List<PathLeg>>{}, out = <({String text, double x, double y})>[];
  for (final l in legs) {
    if (l.many.isNotEmpty) (groups[l.many.map((p) => p.n).join(',')] ??= []).add(l);
  }
  for (final links in groups.values) {
    var best = 0.0;
    Spot? spot;
    for (final l in links) {
      final a = at(l.aLat, l.aLon), b = at(l.bLat, l.bLon), len = _dist(a.x, a.y, b.x, b.y);
      if (len == 0) continue;
      for (final t in _marks) {
        // On the line, else beside it.
        for (final side in const [0, 1, -1]) {
          final x = a.x + (b.x - a.x) * t - (b.y - a.y) / len * 32 * side, y = a.y + (b.y - a.y) * t + (b.x - a.x) / len * 18 * side;
          var near = 60.0;
          for (final o in [for (final o in out) (x: o.x, y: o.y), ...keepOff]) {
            near = math.min(near, _dist(o.x / 1.6, o.y, x / 1.6, y));
          }
          final score = math.min(len, 160) + (near < 16 ? -600 + near * 10 : near) - (t - 0.5).abs() * 10 - side.abs() * 40;
          if (score > best) {
            best = score;
            spot = (x: x, y: y);
          }
        }
      }
    }
    if (spot != null) out.add((text: '${links.first.many.length} paths', x: spot.x, y: spot.y));
  }
  return out;
}

/// The numbers one spot stands for: "4", "2–4", "1, 5–6"; "" when none has a number.
String hopNumbers(Iterable<int> ns) {
  final runs = <List<int>>[];
  for (final n in ({...ns}..remove(0)).toList()..sort()) {
    runs.isNotEmpty && n == runs.last[1] + 1 ? runs.last[1] = n : runs.add([n, n]);
  }
  return [for (final r in runs) r[0] == r[1] ? '${r[0]}' : r[1] == r[0] + 1 ? '${r[0]}, ${r[1]}' : '${r[0]}–${r[1]}'].join(', ');
}

/// What a map of [items] has to show: every line, unless the gray ones would shrink the colored ones by more than a third.
List<({double lat, double lon})> framedPoints(List<PathItem> items, Map<int, int> slots) {
  List<({double lat, double lon})> ends(Iterable<PathLeg> legs) => [for (final l in legs) ...[(lat: l.aLat, lon: l.aLon), (lat: l.bLat, lon: l.bLon)]];
  final all = ends([for (final p in items) ...p.legs()]);
  // One path alone, or no line at all: every stop, also one whose lines are broken on both sides.
  if (items.length == 1 || all.isEmpty) return [...all, for (final p in items) for (final s in p.placed) (lat: s.lat!, lon: s.lon!)];
  final lit = ends([for (final p in items) if (slots.containsKey(p.n)) ...p.legs()]);
  if (lit.isEmpty) return all;
  double size(List<({double lat, double lon})> p) {
    double d(double Function(({double lat, double lon})) f) => p.map(f).reduce(math.max) - p.map(f).reduce(math.min);
    return math.max(d((x) => x.lon) * 0.75, d((x) => x.lat));
  }

  return size(all) > 1.5 * size(lit) ? lit : all;
}
