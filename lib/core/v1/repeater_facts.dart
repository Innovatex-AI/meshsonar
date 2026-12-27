// The five facts an owner looks for first (Andy 12-26): battery, last heard, traffic, neighbors, share of the region's traffic.
// Read from `data.facts` of `GET /v1/nodes/{key}/checkup`; the verdict, headline and findings of that answer are for older apps and
// are not read. A field the server leaves out is null, and is worked out from the page's other answers where they hold it
// ([RepeaterFacts.withPage]), never made up.
// "What it carries" ([carriedShares]) sets the repeater's packets of each type against the region's.
// Pure Dart: no Flutter imports.
import '../time_format.dart' show wallClock;
import 'insights_api.dart' show InsightsOverview;
import 'nodes_api.dart';

String? _s(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _i(Object? v) => v is num && v.isFinite ? v.toInt() : null;
double? _d(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
Map _m(Object? v) => v is Map ? v : const {};
List _l(Object? v) => v is List ? v : const [];

/// One day of the region's own calendar: what the repeater passed on, all packets heard in the region, and how often those were heard.
class FactDay {
  final DateTime day;
  final int relayed;
  final int? regionPackets, regionHearings;
  const FactDay(this.day, this.relayed, {this.regionPackets, this.regionHearings});

  /// 0..1, or null when the region heard nothing that day.
  double? get share => regionPackets == null || regionPackets == 0 ? null : (relayed / regionPackets!).clamp(0.0, 1.0);

  /// How many times each packet was heard, on average.
  double? get timesHeard => regionPackets == null || regionPackets == 0 || regionHearings == null ? null : regionHearings! / regionPackets!;

  static FactDay? tryParse(Object? r) {
    if (r is! List || r.length < 2) return null;
    final day = DateTime.tryParse('${r[0]}T00:00:00Z'), n = _i(r[1]);
    return day == null || n == null ? null : FactDay(day, n, regionPackets: r.length > 2 ? _i(r[2]) : null, regionHearings: r.length > 3 ? _i(r[3]) : null);
  }
}

class RepeaterFacts {
  final DateTime? lastHeardAt;
  final String? lastHeardBy;
  final int? hoursHeard7d, hoursKnown7d;
  final int? relayed24h, relayed7d;
  final int? neighbours, neighboursNotSeen2d;
  final String? strongestName;
  final double? strongestSnrDb;
  final int? regionPackets24h, regionPackets7d;

  /// 0..1.
  final double? regionShare24h, regionShare7d;
  final int? regionRank, regionRankOf;

  /// Seven days, oldest first; empty when the server does not send them.
  final List<FactDay> days;
  final int? batteryMv;
  final DateTime? batteryAt;

  /// True when the repeater reported the reading itself, false when it was read over the radio.
  final bool? batteryOwn;
  final double? batteryTempC;

  /// The region scopes it answered with; only "*" means none is set.
  final List<String>? regions;

  /// The size of its Short ID and how many other repeaters here use the same.
  final int? sharedBytes, sharedOthers;
  final double? clockSkewS;
  final String? regionSlug, regionName;

  /// Only maps outside MeshSonar's own observers hear it: hours, packets and shares were not counted, and are never shown as 0.
  final bool heardOutside;

  /// Only its first byte was heard, which other repeaters share.
  final bool notToldApart;
  const RepeaterFacts({
    this.lastHeardAt,
    this.lastHeardBy,
    this.hoursHeard7d,
    this.hoursKnown7d,
    this.relayed24h,
    this.relayed7d,
    this.neighbours,
    this.neighboursNotSeen2d,
    this.strongestName,
    this.strongestSnrDb,
    this.regionPackets24h,
    this.regionPackets7d,
    this.regionShare24h,
    this.regionShare7d,
    this.regionRank,
    this.regionRankOf,
    this.days = const [],
    this.batteryMv,
    this.batteryAt,
    this.batteryOwn,
    this.batteryTempC,
    this.regions,
    this.sharedBytes,
    this.sharedOthers,
    this.clockSkewS,
    this.regionSlug,
    this.regionName,
    this.heardOutside = false,
    this.notToldApart = false,
  });

  /// Its packets cannot be told from those of another repeater with the same 1-byte Short ID.
  bool get trafficShared => notToldApart || !heardOutside && (relayed24h ?? 0) == 0 && (relayed7d ?? 0) == 0 && sharedBytes == 1 && (sharedOthers ?? 0) > 0;

  factory RepeaterFacts.fromJson(Object? d) {
    final m = _m(d), f = _m(m['facts']), region = _m(m['region']), strongest = _m(f['strongestNeighbour']), shared = _m(f['sharedPrefix']);
    return RepeaterFacts(
      lastHeardAt: v1Time(f['lastHeardAt']),
      lastHeardBy: _s(f['lastHeardBy']),
      hoursHeard7d: _i(f['hoursHeard7d']),
      hoursKnown7d: _i(f['hoursKnown7d']),
      relayed24h: _i(f['relayed24h']),
      relayed7d: _i(f['relayed7d']),
      neighbours: _i(f['neighbours']),
      neighboursNotSeen2d: _i(f['neighboursNotSeen2d']),
      strongestName: _s(strongest['name']),
      strongestSnrDb: _d(strongest['snrDb']),
      regionPackets24h: _i(f['regionPackets24h']),
      regionPackets7d: _i(f['regionPackets7d']),
      regionShare24h: _d(f['regionShare24h']),
      regionShare7d: _d(f['regionShare7d']),
      regionRank: _i(f['regionRank']),
      regionRankOf: _i(f['regionRankOf']),
      days: [for (final r in _l(f['days'])) ?FactDay.tryParse(r)],
      batteryMv: _i(f['batteryMv']),
      batteryAt: v1Time(f['batteryAt']),
      batteryOwn: f['batteryOwn'] is bool ? f['batteryOwn'] as bool : null,
      batteryTempC: _d(f['batteryTempC']),
      regions: f['regions'] is List ? [for (final r in f['regions'] as List) if (r is String) r] : null,
      sharedBytes: _i(shared['bytes']),
      sharedOthers: _i(shared['others']),
      clockSkewS: _d(f['clockSkewS']),
      regionSlug: _s(region['slug']),
      regionName: _s(region['name']),
      heardOutside: f['heardOutside'] == true,
      notToldApart: f['notToldApart'] == true,
    );
  }

  /// These facts with the gaps filled from the other answers of the same page.
  RepeaterFacts withPage(NodePage p, {DateTime? now}) {
    final d = p.detail;
    HeardByRow? latest;
    for (final h in p.heardBy ?? const <HeardByRow>[]) {
      if (h.lastAt != null && (latest == null || h.lastAt!.isAfter(latest.lastAt!))) latest = h;
    }
    var heard = lastHeardAt, by = lastHeardBy;
    for (final at in [d.lastHeardAt, d.health?.lastHeardAt]) {
      if (at != null && (heard == null || at.isAfter(heard))) (heard, by) = (at, null);
    }
    // The observer's name goes with its own packet only.
    if (latest != null && (heard == null || !latest.lastAt!.isBefore(heard))) (heard, by) = (latest.lastAt, latest.observer.name);
    final rows = [for (final n in p.neighbours ?? const <NeighbourRow>[]) if (n.node != null) n];
    NeighbourRow? best;
    // The same pick as the server's: the best average signal among the repeaters seen in the last 2 days.
    for (final n in rows) {
      if (n.avgSnr != null && n.node!.name != null && seenLately(n, now: now) && (best == null || n.avgSnr! > best.avgSnr!)) best = n;
    }
    final line = p.activity?.timeline ?? const <(DateTime, int, int?)>[];
    return RepeaterFacts(
      lastHeardAt: heard,
      lastHeardBy: by,
      hoursHeard7d: hoursHeard7d,
      hoursKnown7d: hoursKnown7d,
      relayed24h: relayed24h ?? (heardOutside ? null : d.health?.relayed24h),
      relayed7d: relayed7d ?? (!heardOutside && line.any((r) => r.$3 != null) ? line.fold<int>(0, (n, r) => n + (r.$3 ?? 0)) : null),
      neighbours: neighbours ?? (p.neighbours == null ? null : rows.length),
      neighboursNotSeen2d: neighboursNotSeen2d ?? _notSeen(rows, now),
      strongestName: neighboursNotSeen2d == null ? strongestName ?? best?.node?.name : strongestName,
      strongestSnrDb: neighboursNotSeen2d == null && strongestName == null ? best?.avgSnr : strongestSnrDb,
      regionPackets24h: regionPackets24h,
      regionPackets7d: regionPackets7d,
      regionShare24h: regionShare24h,
      regionShare7d: regionShare7d,
      regionRank: regionRank,
      regionRankOf: regionRankOf,
      days: days,
      batteryMv: batteryMv ?? p.battery?.latestMv ?? d.batteryMv,
      batteryAt: batteryMv != null ? batteryAt : p.battery?.latestAt ?? d.batteryAt,
      batteryOwn: batteryOwn ?? switch (p.battery?.source) { 'telemetry' => false, null => null, _ => true },
      batteryTempC: batteryTempC ?? p.battery?.latestTempC,
      regions: regions,
      sharedBytes: sharedBytes ?? d.hashSize,
      sharedOthers: sharedOthers ?? d.collisions['${d.hashSize ?? 1}'],
      clockSkewS: clockSkewS ?? p.clock?.skewRecentS ?? p.clock?.skewS ?? d.clockSkewS,
      regionSlug: regionSlug,
      regionName: regionName,
      heardOutside: heardOutside,
      notToldApart: notToldApart,
    );
  }
}

/// Neighbors not seen for 2 days. One without a time counts as here, as on the server; but then nobody can say that all were
/// seen, so with none known to be missing the answer is null.
int? _notSeen(List<NeighbourRow> rows, DateTime? now) {
  final n = rows.where((r) => !seenLately(r, now: now)).length;
  return n == 0 && (rows.isEmpty || rows.any((r) => r.lastAt == null)) ? null : n;
}

/// Whether a neighbor was last seen within 2 days; one without a time counts as seen.
bool seenLately(NeighbourRow n, {DateTime? now}) => n.lastAt == null || (now ?? DateTime.now()).difference(n.lastAt!) <= const Duration(hours: 48);

/// What the page shows of the types, in this order.
const List<(String, String)> carriedTypes = [('REQ', 'Requests'), ('PATH', 'Paths'), ('GRP_TXT', 'Channel messages'), ('ADVERT', 'Adverts'), ('TXT_MSG', 'Direct messages')];

/// Its part of the region's packets of each type over 7 days, 0..1. Its own adverts are not something it carried: they come off first
/// (the timeline counts them under packets and not under relayed). A type the region did not hear is left out.
List<(String, double)> carriedShares(NodeActivity a, InsightsOverview region) {
  if (a.types.isEmpty || a.timeline.every((r) => r.$3 == null)) return const [];
  final own = a.timeline.fold<int>(0, (n, r) => n + r.$2 - (r.$3 ?? r.$2));
  // A repeater whose short ID others share can come with the types of a few packets only: that is not what it carried.
  final passedOn = a.timeline.fold<int>(0, (n, r) => n + (r.$3 ?? 0)), typed = a.types.values.fold<int>(0, (n, v) => n + v);
  if (typed - own < passedOn / 2) return const [];
  final all = {for (final t in region.typeMix) t.$1: t.$2};
  return [
    for (final (type, label) in carriedTypes)
      if ((all[type] ?? 0) > 0) (label, (((a.types[type] ?? 0) - (type == 'ADVERT' ? own : 0)) / all[type]!).clamp(0.0, 1.0)),
  ];
}

/// The hours of one calendar day in the zone the app shows: packets, or null for an hour the answer does not cover.
class HeardDay {
  final DateTime day;
  final List<int?> hours;
  const HeardDay(this.day, this.hours);
}

/// The last seven calendar days of [timeline] (hourly), oldest first. An hour from before the first row or after the last is null; one
/// between them with no row is 0. With [now] the days end today: the server names only hours with packets, so the full hours since the
/// last row are 0, and the running hour stays null until it has a row. When the clocks go back, the hour that comes twice holds both.
/// `facts` = the days with the region's own packets: a day on which nobody in the region heard anything is not counted, never "None".
List<HeardDay> heardDays(List<(DateTime, int, int?)> timeline, {List<FactDay> facts = const [], DateTime? now}) {
  if (timeline.isEmpty) return const [];
  final by = {for (final r in timeline) r.$1.toUtc().millisecondsSinceEpoch ~/ 3600000: r.$2};
  final first = by.keys.reduce((a, b) => a < b ? a : b), newest = by.keys.reduce((a, b) => a > b ? a : b);
  final running = now == null ? newest : now.toUtc().millisecondsSinceEpoch ~/ 3600000;
  final last = running > newest ? running : newest;
  final dark = {for (final d in facts) if (d.regionPackets == 0) d.day};
  final days = <DateTime, List<int?>>{};
  for (var h = first; h <= last; h++) {
    final w = wallClock(DateTime.fromMillisecondsSinceEpoch(h * 3600000, isUtc: true));
    final day = DateTime.utc(w.year, w.month, w.day), n = by[h] ?? 0;
    final row = days.putIfAbsent(day, () => List.filled(24, null));
    if (n > 0 || !dark.contains(day) && (by.containsKey(h) || now == null || h < running)) row[w.hour] = (row[w.hour] ?? 0) + n;
  }
  final keys = days.keys.toList()..sort();
  return [for (final k in keys.length > 7 ? keys.sublist(keys.length - 7) : keys) HeardDay(k, days[k]!)];
}
