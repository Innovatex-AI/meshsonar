// Plan simulation: a Dart port of the site's src/lib/plan/sim.ts (meshcore-insights, Dec 2026), so the app's Planner gives the
// same numbers as meshsonar.com/plan. Pure; checked against the site's own output in test/core/plan/sim_test.dart.
//   - delivery chance of one link from its margin over the receiver's sensitivity (log-normal fading, sigma 8 dB)
//   - the most dependable route between two stations (Dijkstra on -ln p) and its end-to-end chance and time on air
//   - a flood from one station, hop by hop, with the time each station hears it and how many copies arrive together
//   - what breaks if one station fails
//   - line-of-sight geometry: bearings, elevation angles, compass words, and the site's words for Fresnel clearance
import 'dart:math' as math;

/// Standard deviation of slow fading around the modelled signal (suburban/rural LoRa drive studies put it at 6 to 10 dB).
const double fadeSigmaDb = 8;

/// Mean time a MeshCore repeater waits before passing a flood on, as a multiple of one packet's time on air.
const double relayDelayAirtimes = 1;

/// Normal CDF (Abramowitz-Stegun 7.1.26 erf, error under 1.5e-7), as the site computes it.
double normCdf(double z) {
  final x = z.abs() / math.sqrt2, t = 1 / (1 + 0.3275911 * x);
  final erf = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * math.exp(-x * x);
  return z >= 0 ? (1 + erf) / 2 : (1 - erf) / 2;
}

/// Chance one packet gets across a link whose median signal is [marginDb] above the receiver's sensitivity. A heard link is at least 0.9.
double deliveryOf(double marginDb, {bool heard = false, double sigmaDb = fadeSigmaDb}) {
  final p = normCdf(marginDb / sigmaDb);
  return heard ? math.max(p, 0.9) : p;
}

/// One analysed link for the simulation. [verdict] is 'likely', 'marginal' or 'unlikely'.
class SimEdge {
  final String a, b;
  final double marginDb;
  final bool heard;
  final String verdict;
  const SimEdge(this.a, this.b, this.marginDb, {this.heard = false, this.verdict = 'likely'});
}

/// The most dependable route: stations in order, the end-to-end chance, each hop's chance, total time on air and the
/// time until it arrives (seconds).
class SimRoute {
  final List<String> path;
  final int hops;
  final double chance;
  final List<double> perHop;
  final double airMs, seconds;
  const SimRoute(this.path, this.hops, this.chance, this.perHop, this.airMs, this.seconds);
}

/// The most dependable route from one station to another over links with at least a 5% chance, and the chance a packet
/// makes it end to end (each hop's link chance times the chance the receiving station's channel is free, [hopOk]).
/// Null when no route exists.
SimRoute? bestRoute(String from, String to, List<SimEdge> edges, double airMs, {Map<String, double> hopOk = const {}}) {
  if (from == to) return null;
  final adj = <String, List<(String, double)>>{};
  void add(String x, String y, double p) => (adj[x] ??= []).add((y, p));
  for (final e in edges) {
    final p = deliveryOf(e.marginDb, heard: e.heard);
    if (p < 0.05) continue;
    add(e.a, e.b, p * (hopOk[e.b] ?? 1));
    add(e.b, e.a, p * (hopOk[e.a] ?? 1));
  }
  // Same visiting order as the site (insertion-ordered map, first lowest cost wins), so ties resolve the same way.
  final cost = <String, double>{from: 0};
  final prev = <String, (String, double)>{};
  final done = <String>{};
  for (;;) {
    String? u;
    var best = double.infinity;
    for (final en in cost.entries) {
      if (!done.contains(en.key) && en.value < best) {
        best = en.value;
        u = en.key;
      }
    }
    if (u == null || u == to) break;
    done.add(u);
    for (final (v, p) in adj[u] ?? const <(String, double)>[]) {
      final c = best - math.log(p);
      if (c < (cost[v] ?? double.infinity)) {
        cost[v] = c;
        prev[v] = (u, p);
      }
    }
  }
  if (!prev.containsKey(to)) return null;
  final path = [to];
  final perHop = <double>[];
  for (var x = to; x != from;) {
    final q = prev[x]!;
    perHop.insert(0, q.$2);
    path.insert(0, q.$1);
    x = q.$1;
  }
  final hops = path.length - 1;
  final hopMs = airMs * (1 + relayDelayAirtimes);
  return SimRoute(path, hops, perHop.fold(1.0, (t, p) => t * p), perHop, airMs * hops, (airMs + (hops - 1) * hopMs) / 1000);
}

/// One station a flood reaches: at which hop, when (ms after the first transmission), from whom, and how many neighbours
/// pass it on to it in the same back-off window.
class FloodStep {
  final String id;
  final int hop;
  final double atMs;
  final String? from;
  int copies;
  FloodStep(this.id, this.hop, this.atMs, this.from, this.copies);
}

bool _likely(SimEdge e) => e.verdict == 'likely';

/// A flood from one station over the usable links: who hears it at which hop and when.
List<FloodStep> floodOf(String from, List<SimEdge> edges, double airMs, {bool Function(SimEdge) usable = _likely}) {
  final adj = <String, List<String>>{};
  for (final e in edges) {
    if (!usable(e)) continue;
    (adj[e.a] ??= []).add(e.b);
    (adj[e.b] ??= []).add(e.a);
  }
  final hopMs = airMs * (1 + relayDelayAirtimes);
  final hop = <String, int>{from: 0};
  final out = [FloodStep(from, 0, 0, null, 0)];
  var layer = [from];
  for (var h = 1; layer.isNotEmpty; h++) {
    final next = <String>[];
    for (final x in layer) {
      for (final y in adj[x] ?? const <String>[]) {
        if (hop.containsKey(y)) continue;
        hop[y] = h;
        next.add(y);
        out.add(FloodStep(y, h, airMs + (h - 1) * hopMs, x, 0));
      }
    }
    layer = next;
  }
  for (final st in out) {
    if (st.hop == 0) continue;
    st.copies = (adj[st.id] ?? const <String>[]).where((n) {
      final hn = hop[n];
      return hn != null && hn <= st.hop && hn >= st.hop - 1 && n != st.id;
    }).length;
  }
  return out;
}

/// Hops from one station to every station it reaches over the usable links.
Map<String, int> hopsFrom(String from, List<SimEdge> edges, {bool Function(SimEdge) usable = _likely}) =>
    {for (final s in floodOf(from, edges, 1, usable: usable)) s.id: s.hop};

/// What breaks when one station goes down: the stations cut off from the largest remaining group, and how many groups
/// the rest falls into.
({List<String> stranded, int groups}) whatIfDown(String down, List<String> ids, List<SimEdge> edges, {bool Function(SimEdge) usable = _likely}) {
  final rest = ids.where((x) => x != down).toList();
  final live = edges.where((e) => e.a != down && e.b != down && usable(e)).toList();
  final seen = <String>{};
  final groups = <List<String>>[];
  for (final id in rest) {
    if (seen.contains(id)) continue;
    final g = <String>[], q = [id];
    seen.add(id);
    while (q.isNotEmpty) {
      final x = q.removeLast();
      g.add(x);
      for (final e in live) {
        final y = e.a == x ? e.b : e.b == x ? e.a : null;
        if (y != null && !seen.contains(y)) {
          seen.add(y);
          q.add(y);
        }
      }
    }
    groups.add(g);
  }
  mergeSortStable(groups, (x, y) => y.length - x.length);
  return (stranded: [for (final g in groups.skip(1)) ...g], groups: groups.length);
}

/// A stable sort (JS Array.prototype.sort is stable; Dart's List.sort is not guaranteed to be).
void mergeSortStable<T>(List<T> list, int Function(T, T) compare) {
  final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
  indexed.sort((x, y) {
    final c = compare(x.$2, y.$2);
    return c != 0 ? c : x.$1 - y.$1;
  });
  for (var i = 0; i < list.length; i++) {
    list[i] = indexed[i].$2;
  }
}

// ---------------------------------------------------------------- line-of-sight geometry
const double _rEarthM = 6371000;
double _rad(double d) => d * math.pi / 180;
double _deg(double r) => r * 180 / math.pi;

/// Initial great-circle bearing from a to b, degrees from north.
double bearingOf(double aLat, double aLon, double bLat, double bLon) {
  final y = math.sin(_rad(bLon - aLon)) * math.cos(_rad(bLat));
  final x = math.cos(_rad(aLat)) * math.sin(_rad(bLat)) - math.sin(_rad(aLat)) * math.cos(_rad(bLat)) * math.cos(_rad(bLon - aLon));
  return (_deg(math.atan2(y, x)) + 360) % 360;
}

/// Antenna tilt to aim at the far antenna: up is positive. Absolute antenna heights and path length in metres; k bends the ray.
double elevationAngleDeg(double fromAbsM, double toAbsM, double distanceM, {double k = 4 / 3}) =>
    _deg(math.atan((toAbsM - fromAbsM) / distanceM - distanceM / (2 * k * _rEarthM)));

const _compass16 = ['N', 'NNE', 'NE', 'ENE', 'E', 'ESE', 'SE', 'SSE', 'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW'];

/// The 16-point compass word for a bearing.
String compass16(double deg) => _compass16[_jsRound((((deg % 360) + 360) % 360) / 22.5) % 16];

int _jsRound(double x) => (x + 0.5).floor();

/// The site's plain words for the first Fresnel zone at its tightest point: "Clear" (60%+ open), "N% open", or
/// "Blocked N%" (ground or trees cut into the straight line; never a negative percent). "–" when unknown.
String clearWords(double? pct) {
  if (pct == null || pct.isNaN) return '–';
  if (pct >= 60) return 'Clear';
  if (pct >= 0) return '${_jsRound(pct)}% open';
  return 'Blocked ${math.min(99, _jsRound(-pct))}%';
}

/// A chance as the site prints it (sight-profile.tsx `pct`): "over 99%", "under 1%", otherwise the rounded percent.
String chanceText(double p) {
  if (p >= 0.995) return 'over 99%';
  if (p < 0.01) return 'under 1%';
  return '${_jsRound(p * 100)}%';
}
