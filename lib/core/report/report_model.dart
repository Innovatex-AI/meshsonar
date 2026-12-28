// Everything the drive report shows, worked out from one drive: the figures of drive_analysis.dart plus what each
// repeater's page, the ping types and the routes of the floods need. The screens, the picture, the PDF and the
// spreadsheet all read this one model, so they can't disagree. The website has the same in
// src/components/me/drive-report/model.ts (meshcore-insights). Pure Dart.
//
// `hidden` (per ping, in time order) is set for anything shared: those places give no position, hexagon, distance,
// elevation or single reading. Totals still count them, because a total says nothing about where.
import 'dart:math' as math;

import 'package:h3_flutter/h3_flutter.dart' show GeoCoord, H3;

import '../api.dart' show WeatherSnapshot;
import '../drive_analysis.dart';
import '../drive_context.dart' show DriveSample;
import '../heard.dart';
import '../hex_cells.dart' show HexPoint;
import '../model.dart';
import '../signal_scale.dart';
import '../units.dart';

enum ReadingKind { flood, check, overheard }

/// The size of the report's hexagons, about 0.2 miles across.
const int reportHexRes = 9;

/// At least this long without moving at the end of a drive is shown as parked.
const Duration parkedAfter = Duration(minutes: 5);

/// The heights of [altM] without the ones no road could reach. A phone in a parking garage reports a height of 0 now and then
/// (seen Dec 27 2026: 730 ft, 0 ft, 730 ft within a minute of standing still), which drew a cliff and moved the whole scale.
/// Left out: up to three readings in a row that sit more than 100 m above or below both the reading before and the one
/// after them, with a slope steeper than any road (35%) on both sides. [pings] in time order.
Map<String, double> drivableHeights(List<DrivePing> pings, Map<String, double> altM) {
  final at = [for (final p in pings) if (altM[p.id] case final h?) (p: p, h: h)];
  // the signed jump from a to b when it is too high and too steep for a road, else null
  double? cliff(({DrivePing p, double h}) a, ({DrivePing p, double h}) b) {
    final up = b.h - a.h;
    return up.abs() > 100 && up.abs() > 0.35 * haversineM(a.p.lat, a.p.lon, b.p.lat, b.p.lon) ? up : null;
  }

  final drop = <String>{};
  for (var i = 1; i < at.length - 1; i++) {
    final into = cliff(at[i - 1], at[i]);
    if (into == null) continue;
    for (var n = 1; n <= 3 && i + n < at.length; n++) {
      final back = cliff(at[i + n - 1], at[i + n]);
      if (back == null || back.sign == into.sign || cliff(at[i - 1], at[i + n]) != null) continue;
      drop.addAll([for (var j = i; j < i + n; j++) at[j].p.id]);
      i += n; // at[i + n] is good: go on behind it
      break;
    }
  }
  return drop.isEmpty ? altM : {for (final MapEntry(:key, :value) in altM.entries) if (!drop.contains(key)) key: value};
}

/// An earlier drive, for the comparison.
typedef EarlierDrive = ({int answered, int pings, int unansweredChecks});

/// One drive, from the phone or from the server.
class ReportData {
  final DateTime startedAt;

  /// Every ping, with the nearby checks nobody answered. In time order.
  final List<DrivePing> pings;

  /// Elevation by ping id, meters.
  final Map<String, double> altM;
  final RepeaterLookup lookup;
  final Radio radio;
  final Antenna antenna;
  final String? app, companionName, companionModel, companionFirmware;
  final List<EarlierDrive> earlier;

  /// Hexagons this drive was the first to fill; null when the server has not said.
  final int? newCells;
  final List<DriveSample> samples;
  final List<WeatherSnapshot> weather;
  final DriveRoutes? routes;
  ReportData({
    required this.startedAt,
    required List<DrivePing> pings,
    Map<String, double> altM = const {},
    RepeaterLookup? lookup,
    this.radio = const Radio(),
    this.antenna = const Antenna(),
    this.app,
    this.companionName,
    this.companionModel,
    this.companionFirmware,
    this.earlier = const [],
    this.newCells,
    this.samples = const [],
    this.weather = const [],
    this.routes,
  })  : lookup = lookup ?? RepeaterLookup.empty,
        pings = List.of(pings)..sort((a, b) => a.ts.compareTo(b.ts)),
        altM = drivableHeights(List.of(pings)..sort((a, b) => a.ts.compareTo(b.ts)), altM);

  int get sf => radio.sf ?? 7;
}

// ------------------------------------------------------------------ routes, as the server answers them

/// One repeater on a route. It has a name only when its short id fits one known repeater.
class RouteHop {
  final String? name;
  final double? lat, lon;

  /// How many known repeaters share this id, and their names when exactly two do.
  final int? shared;
  final List<String>? either;
  const RouteHop({this.name, this.lat, this.lon, this.shared, this.either});

  bool get named => name != null && name!.trim().isNotEmpty;
  HexPoint? get place => lat == null || lon == null ? null : HexPoint(lat!, lon!);
  String get label => named
      ? name!.trim()
      : either != null
          ? either!.join(' or ')
          : shared != null
              ? 'One of $shared repeaters'
              : 'Unknown repeater';
}

/// Who received the drive's floods, and through which repeaters.
class DriveRoutes {
  /// False: the server has nothing about these floods, so nothing can be said about where they went.
  final bool ready;

  /// Everyone who heard a copy; [own] is the driver's phone or a radio in the car, which are no observers.
  final List<({String name, String? own})> listeners;
  final Map<String, RouteHop> hops;
  final List<({String ping, List<int> observers, List<({List<String> hops, List<int> by})> routes})> floods;
  const DriveRoutes({required this.ready, this.listeners = const [], this.hops = const {}, this.floods = const []});

  /// Null when [j] is not such an answer.
  static DriveRoutes? tryParse(Object? j) {
    if (j is! Map) return null;
    if (j['status'] == 'none') return const DriveRoutes(ready: false);
    if (j['status'] != 'ready') return null;
    String? str(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
    double? num_(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
    List<Object?> list(Object? v) => v is List ? v : const [];
    final listeners = [for (final l in list(j['listeners'])) (name: (l is Map ? str(l['name']) : null) ?? 'Unnamed observer', own: l is Map ? str(l['own']) : null)];
    int? listener(Object? v) => v is int && v >= 0 && v < listeners.length ? v : null;
    return DriveRoutes(
      ready: true,
      listeners: listeners,
      hops: {
        if (j['hops'] is Map)
          for (final MapEntry(:key, :value) in (j['hops'] as Map).entries)
            if (value is Map)
              '$key': RouteHop(
                name: str(value['name']),
                lat: num_(value['lat']),
                lon: num_(value['lon']),
                shared: value['shared'] is int ? value['shared'] as int : null,
                either: value['either'] is List && (value['either'] as List).length == 2 ? [for (final x in value['either'] as List) '$x'] : null,
              ),
      },
      floods: [
        for (final f in list(j['floods']))
          if (f is Map && str(f['ping']) != null)
            (
              ping: str(f['ping'])!,
              observers: [for (final o in list(f['observers'])) if (o is List && o.isNotEmpty) ?listener(o.first)],
              routes: [
                for (final r in list(f['routes']))
                  if (r is Map && list(r['hops']).isNotEmpty) (hops: [for (final h in list(r['hops'])) '$h'], by: [for (final b in list(r['by'])) ?listener(b)]),
              ],
            ),
      ],
    );
  }
}

// ------------------------------------------------------------------ the model

/// One time a repeater was heard direct.
class Reading {
  final DateTime t;
  final ReadingKind kind;
  final double? snr, rssi, itHeardYou;
  final int? delayMs;

  /// From the ping to the repeater; null when its position is not known.
  final double? distM;
  final HexPoint at;
  const Reading({required this.t, required this.kind, required this.at, this.snr, this.rssi, this.itHeardYou, this.delayMs, this.distM});
}

class ReportHex {
  final HexPoint center;
  final List<HexPoint> ring;
  final double? snr;

  /// 1 Edge to 5 Excellent, 6 = no signal value.
  final int band;
  final int readings;
  const ReportHex({required this.center, required this.ring, required this.snr, required this.band, required this.readings});
}

class ReportRepeater {
  final RepeaterStats stats;
  final String label;

  /// Named, or one of two known repeaters.
  final bool known;
  final HexPoint? position;

  /// Direct, in time order, without the hidden ones.
  final List<Reading> readings;
  final List<ReportHex> hexes;

  /// Direct readings at hidden places, and replies that came through another repeater.
  final int hiddenReadings, relayedReplies;

  const ReportRepeater({
    required this.stats,
    required this.label,
    required this.known,
    required this.position,
    required this.readings,
    required this.hexes,
    required this.hiddenReadings,
    required this.relayedReplies,
  });
  String get id => stats.id;
  bool get named => stats.named;
  int get replies => stats.replies;
  int get overheard => stats.overheard;
}

class TypeFigures {
  final ReadingKind kind;
  final int sent, readings, repeaters, hexagons, repeatersOnlyHere, hexagonsOnlyHere;

  /// Null for overheard packets, and for the checks of a drive that did not keep them all.
  final Answered? answered;
  final double? medianSnr, weakestSnr, itHeardYou, farthestM;

  /// Readings per band 1 to 5 (index 0 is unused).
  final List<int> bands;
  const TypeFigures({
    required this.kind,
    required this.sent,
    required this.readings,
    required this.repeaters,
    required this.hexagons,
    required this.repeatersOnlyHere,
    required this.hexagonsOnlyHere,
    required this.answered,
    required this.medianSnr,
    required this.weakestSnr,
    required this.itHeardYou,
    required this.farthestM,
    required this.bands,
  });
  String get label => switch (kind) { ReadingKind.flood => 'Floods', ReadingKind.check => 'Nearby checks', ReadingKind.overheard => 'Overheard' };
  bool get used => sent > 0 || readings > 0;
}

/// How far a flood got: received by an observer, only repeated nearby, or no repeat recorded.
enum FloodClass { reached, repeated, none }

class FloodRoute {
  final List<String> ids;
  final List<RouteHop> hops;
  final List<String> by;
  const FloodRoute(this.ids, this.hops, this.by);
}

typedef Farthest = ({double m, String name});

class FloodView {
  final String id;
  final DateTime t;
  final HexPoint at;
  final bool hidden, answered;
  final FloodClass cls;
  final List<String> observers;
  final List<FloodRoute> routes;
  final int maxHops;
  final Farthest? farthest;
  const FloodView({
    required this.id,
    required this.t,
    required this.at,
    required this.hidden,
    required this.answered,
    required this.cls,
    required this.observers,
    required this.routes,
    required this.maxHops,
    required this.farthest,
  });
}

typedef Tally = List<({String label, int n})>;

class RouteFigures {
  final List<FloodView> floods;
  final int reached, repeated, none, different, mostInARow, repeaters, namedRepeaters, reachedSilently;
  final List<String> observers;
  final bool rodeAlong;
  final double? perReached;
  final Farthest? farthest;
  final Tally first, carried, received;
  final List<({int hops, int n})> lengths;
  final List<({String from, String to, int n})> links;
  const RouteFigures({
    required this.floods,
    required this.reached,
    required this.repeated,
    required this.none,
    required this.different,
    required this.mostInARow,
    required this.repeaters,
    required this.namedRepeaters,
    required this.reachedSilently,
    required this.observers,
    required this.rodeAlong,
    required this.perReached,
    required this.farthest,
    required this.first,
    required this.carried,
    required this.received,
    required this.lengths,
    required this.links,
  });
}

/// One point of the shown part of the drive.
class ReportPoint {
  final DrivePing p;
  final double alongM;
  final double? altM;
  final ReadingKind kind;
  final bool hidden;
  const ReportPoint({required this.p, required this.alongM, required this.altM, required this.kind, required this.hidden});
  DateTime get t => p.ts;
}

class ReportModel {
  final DateTime start, end;
  final int sf;
  final DriveAnalysis analysis;
  final List<ReportPoint> points;
  final List<ReportRepeater> repeaters;

  /// Known repeaters heard only at hidden places, so they have no map.
  final int mapless;

  /// Heard under an id that fits several repeaters or none we know. A short id that starts a longer one of these counts once.
  final int unnamed;
  final List<TypeFigures> types;
  final int hexagonsDriven, hexagonsHeard;
  final ({double median, double low, double high, int n})? noise;
  final List<double> speedEdges, distanceEdges;

  /// When the car last moved before a long stop at the end, else null.
  final DateTime? parkedFrom;
  final RouteFigures? routes;

  /// An old drive that kept only its answered checks: every share counts floods only.
  final bool checksIncomplete;

  /// Elevation by ping id, meters.
  final Map<String, double> altM;
  ReportModel._({
    required this.start,
    required this.end,
    required this.sf,
    required this.analysis,
    required this.points,
    required this.repeaters,
    required this.mapless,
    required this.unnamed,
    required this.types,
    required this.hexagonsDriven,
    required this.hexagonsHeard,
    required this.noise,
    required this.speedEdges,
    required this.distanceEdges,
    required this.parkedFrom,
    required this.routes,
    required this.checksIncomplete,
    required this.altM,
  });

  List<SentPing> get sent => analysis.sent;
  late final List<ReportRepeater> named = [for (final r in repeaters) if (r.named) r];
  late final List<ReportRepeater> mapped = [for (final r in repeaters) if (r.known && r.hexes.isNotEmpty) r];
  late final int alsoHeardYou = named.where((r) => r.stats.bothWays.isNotEmpty).length;
  late final Map<String, SentPing> sentById = {for (final s in sent) s.ping.id: s};
  bool get anyFlood => analysis.floods.sent > 0;
  bool get anyCheck => analysis.checks.sent > 0;
  bool get hidesAny => points.any((x) => x.hidden);
  double? altOf(DrivePing p) => altM[p.id];

  static ReportModel build(ReportData d, {required H3? h3, required Units units, List<bool>? hidden, DateTime? from, DateTime? to}) {
    final all = d.pings, sf = d.sf;
    assert(hidden == null || hidden.length == all.length);
    final tagged = all.any(isTagged);
    ReadingKind kindOf(DrivePing p) => p.kind == PingKind.rx ? ReadingKind.overheard : (isCheckPing(p, driveHasTags: tagged) ? ReadingKind.check : ReadingKind.flood);

    double? farthest;
    for (final (i, p) in all.indexed) {
      if (p.kind == PingKind.rx || (hidden?[i] ?? false)) continue;
      for (final e in heardAt(p)) {
        if ((e.hops ?? 1) > 1) continue;
        final m = d.lookup.resolve(e.repeater).distanceFrom(p.lat, p.lon);
        if (m != null) farthest = math.max(farthest ?? 0, m);
      }
    }
    final edges = groupEdges(units, farthest ?? 0);
    final checksIncomplete = missedChecksNotKept(all);
    final analysis = DriveAnalysis.compute(
      pings: all,
      lookup: d.lookup,
      sf: sf,
      hidden: hidden,
      from: from,
      to: to,
      distanceEdgesM: edges.distance,
      speedEdgesMps: edges.speed,
      checksIncomplete: checksIncomplete,
    );
    final canon = canonicalHeardIds(heardIdsOf(all), d.lookup);
    String idOf(String raw) => canon[raw.toLowerCase()] ?? raw.toLowerCase();

    var along = 0.0;
    final points = <ReportPoint>[];
    for (final (i, p) in all.indexed) {
      if ((from != null && p.ts.isBefore(from)) || (to != null && p.ts.isAfter(to))) continue;
      final last = points.lastOrNull?.p;
      if (last != null) along += haversineM(last.lat, last.lon, p.lat, p.lon);
      points.add(ReportPoint(p: p, alongM: along, altM: d.altM[p.id], kind: kindOf(p), hidden: hidden?[i] ?? false));
    }

    // every direct reading, one per repeater and point, the best when an id is listed twice
    final readings = <({String repeater, bool hidden, Reading r})>[];
    for (final x in points) {
      final p = x.p, best = <String, Echo>{};
      for (final e in heardAt(p)) {
        if ((e.hops ?? 1) > 1) continue;
        final id = idOf(e.repeater), old = best[id];
        if (old == null || (e.snrDb ?? -999) > (old.snrDb ?? -999)) best[id] = e;
      }
      final n = p.neighbor;
      for (final MapEntry(key: id, value: e) in best.entries) {
        readings.add((
          repeater: id,
          hidden: x.hidden,
          r: Reading(
            t: p.ts,
            kind: x.kind,
            at: HexPoint(p.lat, p.lon),
            snr: _finite(e.snrDb),
            rssi: _finite(e.rssiDbm),
            itHeardYou: n != null && idOf(n.repeater) == id ? n.remoteSnrDb : null,
            delayMs: e.delayMs,
            distM: d.lookup.resolve(id).distanceFrom(p.lat, p.lon),
          ),
        ));
      }
    }
    final byRepeater = <String, List<({String repeater, bool hidden, Reading r})>>{};
    for (final r in readings) {
      (byRepeater[r.repeater] ??= []).add(r);
    }

    BigInt? cell(HexPoint at) => h3?.geoToCell(GeoCoord(lat: at.lat, lon: at.lon), reportHexRes);
    final repeaters = [
      for (final s in analysis.repeaters)
        () {
          final mine = byRepeater[s.id] ?? const [], shown = [for (final x in mine) if (!x.hidden) x.r];
          final two = {for (final c in s.match.candidates) if (c.name.trim().isNotEmpty) c.name.trim()};
          final either = s.match.ref == null && s.match.candidates.length == 2 && two.length == 2;
          return ReportRepeater(
            stats: s,
            label: s.named ? s.match.ref!.name.trim() : (either ? two.join(' or ') : 'Unknown repeater'),
            known: s.named || either,
            position: s.match.placed ? HexPoint(s.match.ref!.lat, s.match.ref!.lon) : null,
            readings: shown,
            hexes: hexesOf(shown, h3, sf),
            hiddenReadings: mine.length - shown.length,
            relayedReplies: s.replies - mine.where((x) => x.r.kind != ReadingKind.overheard).length,
          );
        }(),
    ];
    final nameless = [for (final r in repeaters) if (!r.named) r.id];
    final known = {for (final r in repeaters) if (r.known) r.id};

    final sets = [
      for (final k in ReadingKind.values)
        () {
          final mine = [for (final r in readings) if (r.r.kind == k) r];
          return (
            mine: mine,
            reps: {for (final r in mine) if (known.contains(r.repeater)) r.repeater},
            hexes: {for (final r in mine) if (!r.hidden) ?cell(r.r.at)},
          );
        }(),
    ];
    int onlyIn<T>(int i, Set<T> Function(int) of) => of(i).where((x) => ![for (var j = 0; j < sets.length; j++) if (j != i) of(j)].any((s) => s.contains(x))).length;
    final types = [
      for (final (i, k) in ReadingKind.values.indexed)
        () {
          final mine = sets[i].mine, snr = [for (final r in mine) ?r.r.snr], bands = List.filled(6, 0);
          for (final s in snr) {
            bands[signalBand(s, sf: sf)]++;
          }
          final skip = k == ReadingKind.check && checksIncomplete;
          final far = [for (final r in mine) if (!r.hidden) ?r.r.distM];
          return TypeFigures(
            kind: k,
            sent: k == ReadingKind.flood ? analysis.floods.sent : (k == ReadingKind.check && !skip ? analysis.checks.sent : 0),
            answered: k == ReadingKind.overheard || skip ? null : (k == ReadingKind.flood ? analysis.floods : analysis.checks),
            readings: mine.length,
            repeaters: sets[i].reps.length,
            medianSnr: medianOf(snr),
            weakestSnr: snr.isEmpty ? null : snr.reduce(math.min),
            itHeardYou: medianOf([for (final r in mine) ?r.r.itHeardYou]),
            farthestM: far.isEmpty ? null : far.reduce(math.max),
            hexagons: sets[i].hexes.length,
            repeatersOnlyHere: onlyIn(i, (j) => sets[j].reps),
            hexagonsOnlyHere: onlyIn(i, (j) => sets[j].hexes),
            bands: bands,
          );
        }(),
    ];

    final noise = [for (final x in points) ?_finite(x.p.noiseFloorDbm)];
    final lastMove = points.where((x) => (x.p.speedMps ?? 0) >= 1).lastOrNull?.t;
    final start = points.firstOrNull?.t ?? d.startedAt, end = points.lastOrNull?.t ?? d.startedAt;
    return ReportModel._(
      start: start,
      end: end,
      sf: sf,
      analysis: analysis,
      points: points,
      repeaters: repeaters,
      mapless: repeaters.where((r) => r.known && r.hexes.isEmpty && r.hiddenReadings > 0).length,
      unnamed: nameless.where((a) => !nameless.any((b) => b != a && b.startsWith(a))).length,
      types: types,
      hexagonsDriven: {for (final x in points) if (!x.hidden) ?cell(HexPoint(x.p.lat, x.p.lon))}.length,
      hexagonsHeard: {for (final s in sets) ...s.hexes}.length,
      noise: noise.isEmpty ? null : (median: medianOf(noise)!, low: noise.reduce(math.min), high: noise.reduce(math.max), n: noise.length),
      speedEdges: edges.speed,
      distanceEdges: edges.distance,
      parkedFrom: lastMove != null && end.difference(lastMove) >= parkedAfter ? lastMove : null,
      routes: d.routes == null || !d.routes!.ready ? null : _routeFigures(d.routes!, analysis.sent),
      checksIncomplete: checksIncomplete,
      altM: d.altM,
    );
  }
}

double? _finite(double? v) => v != null && v.isFinite ? v : null;

/// What a ping heard: its echoes, and a nearby check's own measurement.
Iterable<Echo> heardAt(DrivePing p) => [
      ...p.echoes,
      if (p.neighbor case final n?) Echo(repeater: n.repeater, snrDb: n.localSnrDb, rssiDbm: n.localRssiDbm, hops: 1),
    ];

/// Group edges in round numbers of the person's units; the distance groups grow with the farthest reply.
({List<double> distance, List<double> speed}) groupEdges(Units u, double farthestM) {
  final unit = u.metresPerLongUnit, step = const [1, 2, 5, 10, 20, 50, 100].firstWhere((s) => farthestM <= 5 * s * unit, orElse: () => 100);
  return (
    distance: [for (final x in const [0, 1, 2, 3, 5]) x * step * unit],
    speed: [0, 1, for (final v in u.speedImperial ? const [15, 30, 45] : const [25, 50, 75]) u.speedToMps(v)],
  );
}

/// The hexagons [readings] fall in, each with its median SNR. Empty without the hexagon engine.
List<ReportHex> hexesOf(List<Reading> readings, H3? h3, int sf) {
  if (h3 == null) return const [];
  final cells = <BigInt, List<Reading>>{};
  for (final r in readings) {
    (cells[h3.geoToCell(GeoCoord(lat: r.at.lat, lon: r.at.lon), reportHexRes)] ??= []).add(r);
  }
  return [
    for (final MapEntry(key: id, value: rs) in cells.entries)
      () {
        final c = h3.cellToGeo(id), snr = medianOf([for (final r in rs) ?r.snr]);
        return ReportHex(
          center: HexPoint(c.lat, c.lon),
          ring: [for (final g in h3.cellToBoundary(id)) HexPoint(g.lat, g.lon)],
          snr: snr,
          band: snr == null ? 6 : signalBand(snr, sf: sf),
          readings: rs.length,
        );
      }(),
  ];
}

RouteFigures? _routeFigures(DriveRoutes r, List<SentPing> sent) {
  final pings = {for (final s in sent) if (!s.isCheck) s.ping.id: s};
  final floods = <FloodView>[];
  for (final f in r.floods) {
    final s = pings[f.ping];
    if (s == null) continue;
    final at = HexPoint(s.ping.lat, s.ping.lon);
    final routes = [for (final x in f.routes) FloodRoute(x.hops, [for (final id in x.hops) r.hops[id] ?? const RouteHop()], [for (final i in x.by) r.listeners[i].name])];
    final order = [for (final (i, x) in routes.indexed) (i, x)]
      ..sort((a, b) {
        final c = a.$2.ids.length.compareTo(b.$2.ids.length);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    Farthest? far;
    if (!s.hidden) {
      for (final h in [for (final x in routes) ...x.hops]) {
        final q = h.place;
        if (q == null) continue;
        final m = haversineM(at.lat, at.lon, q.lat, q.lon);
        if (far == null || m > far.m) far = (m: m, name: h.label);
      }
    }
    floods.add(FloodView(
      id: f.ping,
      t: s.ping.ts,
      at: at,
      hidden: s.hidden,
      answered: s.answered,
      cls: f.observers.isNotEmpty ? FloodClass.reached : (routes.isNotEmpty ? FloodClass.repeated : FloodClass.none),
      observers: [for (final i in f.observers) r.listeners[i].name],
      routes: [for (final (_, x) in order) x],
      maxHops: routes.fold(0, (n, x) => math.max(n, x.ids.length)),
      farthest: far,
    ));
  }
  if (floods.isEmpty) return null;
  final labels = <String, RouteHop>{};
  for (final f in floods) {
    for (final x in f.routes) {
      for (final (i, id) in x.ids.indexed) {
        labels[id] = x.hops[i];
      }
    }
  }
  List<(String, int)> count(Iterable<String> Function(FloodView) keys) {
    final n = <String, int>{};
    for (final f in floods) {
      for (final k in {...keys(f)}) {
        n[k] = (n[k] ?? 0) + 1;
      }
    }
    final out = [for (final (i, e) in n.entries.indexed) (i, e.key, e.value)]
      ..sort((a, b) {
        final c = b.$3.compareTo(a.$3);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    return [for (final (_, k, c) in out) (k, c)];
  }

  Tally tally(Iterable<String> Function(FloodView) keys) => [for (final (k, n) in count(keys)) (label: labels[k]!.label, n: n)];
  final lengths = <int, int>{};
  for (final f in floods) {
    for (final x in f.routes) {
      lengths[x.ids.length] = (lengths[x.ids.length] ?? 0) + 1;
    }
  }
  final reached = [for (final f in floods) if (f.cls == FloodClass.reached) f];
  Farthest? far;
  for (final f in floods) {
    if (f.farthest != null && (far == null || f.farthest!.m > far.m)) far = f.farthest;
  }
  return RouteFigures(
    floods: floods,
    reached: reached.length,
    repeated: floods.where((f) => f.cls == FloodClass.repeated).length,
    none: floods.where((f) => f.cls == FloodClass.none).length,
    observers: {for (final f in floods) ...f.observers}.toList(),
    rodeAlong: r.listeners.any((l) => l.own == 'radio'),
    different: {for (final f in floods) for (final x in f.routes) x.ids.join('>')}.length,
    perReached: medianOf([for (final f in reached) f.routes.length.toDouble()]),
    mostInARow: floods.fold(0, (n, f) => math.max(n, f.maxHops)),
    farthest: far,
    repeaters: labels.length,
    namedRepeaters: labels.values.where((h) => h.named).length,
    reachedSilently: reached.where((f) => !f.answered).length,
    first: tally((f) => [for (final x in f.routes) x.ids.first]),
    carried: tally((f) => [for (final x in f.routes) ...x.ids]),
    received: [for (final (k, n) in count((f) => f.observers)) (label: k, n: n)],
    lengths: [for (final k in lengths.keys.toList()..sort()) (hops: k, n: lengths[k]!)],
    links: [
      for (final (k, n) in count((f) => [
            for (final x in f.routes)
              for (var i = 1; i < x.ids.length; i++)
                if (x.hops[i - 1].named && x.hops[i].named) '${x.ids[i - 1]}>${x.ids[i]}',
          ]))
        (from: labels[k.split('>').first]!.label, to: labels[k.split('>').last]!.label, n: n),
    ],
  );
}
