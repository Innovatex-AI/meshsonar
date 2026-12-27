// Shared, pure-Dart building blocks for "who did we hear": repeater lookup by hex prefix and the live heard
// tracker behind the Drive screen's heard panel and map. No Flutter imports.
//
// RepeaterLookup: resolves an echo's hex key/prefix to a known repeater (name, full key, position) and gives
// distance/bearing from the phone. Built from CMAT's repeater list (drive-repeaters) and, when available,
// public node directories (see RepeaterDirectory in repeater_directory.dart).
//
// HeardTracker: per-drive rolling state, one entry per repeater heard. A repeater is "live" while it was heard
// within the last [holdPings] pings, then "stale" (greyed out) — it never disappears during a drive.
import 'dart:math' as math;

import 'model.dart';
import '../radio/path_tools.dart' show meshId;
import 'hop_words.dart';

/// Great-circle distance in metres.
double haversineM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371008.8;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

/// Initial bearing in degrees (0 = north, clockwise).
double bearingDeg(double lat1, double lon1, double lat2, double lon2) {
  double rad(double d) => d * math.pi / 180;
  final y = math.sin(rad(lon2 - lon1)) * math.cos(rad(lat2));
  final x = math.cos(rad(lat1)) * math.sin(rad(lat2)) - math.sin(rad(lat1)) * math.cos(rad(lat2)) * math.cos(rad(lon2 - lon1));
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// "N", "NE", … for a bearing.
String compass(double deg) => const ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'][((deg + 22.5) % 360 ~/ 45)];

/// Where a repeater's identity came from.
enum RepeaterSource { cmat, publicMap, none }

/// Result of looking up an echo's repeater id.
class RepeaterMatch {
  /// The hex key or prefix as heard (lower case).
  final String id;

  /// The single known repeater with that prefix, or null when unknown or ambiguous.
  final RepeaterRef? ref;

  /// Every known repeater whose key starts with [id] (more than one = ambiguous short prefix).
  final List<RepeaterRef> candidates;
  final RepeaterSource source;
  const RepeaterMatch({required this.id, this.ref, this.candidates = const [], this.source = RepeaterSource.none});

  bool get known => ref != null;
  bool get ambiguous => ref == null && candidates.length > 1;

  /// Display name (core/hop_words.dart): the name, "Scooter or Ridge" when several fit, else "Unknown repeater".
  String get label => ref != null && ref!.name.isEmpty
      ? 'Unnamed repeater'
      : hopWords(name: ref?.name, candidates: [for (final c in candidates) c.name.isEmpty ? 'an unnamed repeater' : c.name]);

  /// Its position is known. A repeater known only by name has a position that is no number.
  bool get placed => ref != null && ref!.lat.isFinite && ref!.lon.isFinite;

  /// Distance in metres from a point, if the repeater's position is known.
  double? distanceFrom(double lat, double lon) => !placed ? null : haversineM(lat, lon, ref!.lat, ref!.lon);
  double? bearingFrom(double lat, double lon) => !placed ? null : bearingDeg(lat, lon, ref!.lat, ref!.lon);
}

/// Prefix lookup over one or more repeater lists. Earlier lists win (the app's order: region roster, MeshSonar's
/// drive-repeaters, the network list near the phone, then the map.meshcore.io directory; see AppState._rebuildLookup).
///
/// [ambiguousPrefixes]: hash prefixes a server already knows are shared by more than one node (the region roster's
/// `ambiguous` flag). A heard id that is one of them, or shorter than one of them, never resolves to a single name,
/// whatever any list says: the candidates from every list are returned instead.
class RepeaterLookup {
  final List<(RepeaterSource, List<RepeaterRef>)> _lists;
  final Set<String> _shared;
  final Map<String, RepeaterMatch> _memo = {};
  RepeaterLookup(this._lists, {Set<String> ambiguousPrefixes = const {}})
      : _shared = {for (final p in ambiguousPrefixes) p.toLowerCase()};
  static final RepeaterLookup empty = RepeaterLookup(const []);

  int get size => _lists.fold(0, (n, l) => n + l.$2.length);

  /// This lookup, then [more] for ids no list here knows (a repeater the map itself placed and named).
  RepeaterLookup withMore(List<RepeaterRef> more) => more.isEmpty
      ? this
      : RepeaterLookup([..._lists, (RepeaterSource.none, more)], ambiguousPrefixes: _shared);

  RepeaterMatch resolve(String id) {
    final p = id.toLowerCase();
    return _memo.putIfAbsent(p, () {
      if (p.isNotEmpty && _shared.any((s) => s.startsWith(p))) {
        final byKey = <String, RepeaterRef>{};
        RepeaterSource? src;
        for (final (s, list) in _lists) {
          for (final r in list) {
            if (r.key.startsWith(p) && byKey.putIfAbsent(r.key, () => r) == r) src ??= s;
          }
        }
        return RepeaterMatch(id: p, candidates: byKey.values.toList(), source: byKey.length > 1 ? (src ?? RepeaterSource.none) : RepeaterSource.none);
      }
      for (final (src, list) in _lists) {
        final hits = [for (final r in list) if (r.key.startsWith(p)) r];
        if (hits.length == 1) return RepeaterMatch(id: p, ref: hits.single, candidates: hits, source: src);
        if (hits.length > 1) {
          // Same physical repeater listed twice (same full key) is still one repeater.
          final keys = {for (final h in hits) h.key};
          if (keys.length == 1) return RepeaterMatch(id: p, ref: hits.first, candidates: [hits.first], source: src);
          return RepeaterMatch(id: p, candidates: hits, source: src);
        }
      }
      return RepeaterMatch(id: p);
    });
  }
}

/// Every repeater id heard in [pings], as heard.
Iterable<String> heardIdsOf(Iterable<DrivePing> pings) => [
      for (final p in pings) ...[
        for (final e in p.echoes) e.repeater,
        if (p.neighbor != null) p.neighbor!.repeater,
      ],
    ];

/// One repeater is often heard under ids of different lengths: a 1-3 byte path hash on a channel echo ("a1b2") and its
/// full key from a discovery reply. Both are whole-byte hex prefixes of the same key, so lists that count repeaters must
/// count them once (Discord bug report, Dec 11 2026: a drive report listed one repeater twice). Lists SHOW a repeater by
/// its MeshCore ID ([meshId], 1-3 bytes): the old report cut the full key to 8 hex characters, which read as a "4-byte
/// id" that MeshCore does not have.
///
/// Returns, for every id in [ids] (lower case), the id it is counted under: the longest heard id of its group.
/// - Ids that resolve to the same known repeater (same full key) are one group.
/// - An id that matches no known repeater at all joins the one group of longer heard ids it is a prefix of, when
///   exactly one such group exists.
/// - An ambiguous prefix (two or more known repeaters share it, or a server flagged it shared) stays on its own:
///   which repeater answered is genuinely unknown.
Map<String, String> canonicalHeardIds(Iterable<String> ids, RepeaterLookup lookup) {
  final all = {for (final i in ids) i.toLowerCase()}.toList()
    ..sort((a, b) {
      final c = b.length.compareTo(a.length);
      return c != 0 ? c : a.compareTo(b);
    });
  final out = <String, String>{};
  final byKey = <String, String>{};
  for (final id in all) {
    final m = lookup.resolve(id);
    if (m.ref != null) {
      out[id] = byKey.putIfAbsent(m.ref!.key.toLowerCase(), () => id);
      continue;
    }
    if (m.candidates.isEmpty) {
      final groups = {for (final e in out.entries) if (e.key.length > id.length && e.key.startsWith(id)) e.value};
      if (groups.length == 1) {
        out[id] = groups.single;
        continue;
      }
    }
    out[id] = id;
  }
  return out;
}

enum HeardState { live, stale }

/// One repeater in the heard panel.
class HeardRepeater {
  final String id; // hex prefix as heard
  final RepeaterMatch match;
  int timesHeard;
  int lastPingIndex; // index (0-based) of the drive's ping in which it was last heard
  DateTime lastHeardAt;
  double? lastSnrDb;
  double? bestSnrDb;
  double? lastRssiDbm;
  int? lastHops;

  /// Distance from the phone when last heard (null when the repeater's position is unknown).
  double? lastDistanceM;
  HeardState state = HeardState.live;
  HeardRepeater({required this.id, required this.match, required this.lastPingIndex, required this.lastHeardAt})
      : timesHeard = 0;
}

/// Rolling "who's in range" state for the current drive.
class HeardTracker {
  int _holdPings;
  RepeaterLookup lookup;
  HeardTracker({int holdPings = 3, RepeaterLookup? lookup})
      : _holdPings = holdPings < 1 ? 1 : holdPings,
        lookup = lookup ?? RepeaterLookup.empty;

  /// Pings a repeater stays "live" after it was last heard. Changing it mid-drive re-applies the rule at once.
  int get holdPings => _holdPings;
  set holdPings(int v) {
    _holdPings = v < 1 ? 1 : v;
    _restate();
  }

  /// Entries by their display id (the longest id heard for that repeater).
  final Map<String, HeardRepeater> _byId = {};

  /// Every raw id heard -> the display id of its entry (one repeater heard under a short and a long id is one entry).
  final Map<String, String> _alias = {};

  /// Ping indexes each entry was heard on, so a repeater heard twice in one ping (as a short and a long id) counts once.
  final Map<String, Set<int>> _pingsOf = {};
  int _pingIndex = -1;
  int get pingsSeen => _pingIndex + 1;

  void reset() {
    _byId.clear();
    _alias.clear();
    _pingsOf.clear();
    _pingIndex = -1;
  }

  /// Feed every finished ping, in order (tx or rx — a discovery/listen-only drive emits only rx pings, so the live
  /// Heard panel/map needs these too; a normal tx drive never emits rx pings, before or after this, so tx-drive
  /// behaviour is unchanged).
  void addPing(DrivePing ping) {
    _pingIndex++;
    for (final e in ping.echoes) {
      final h = _entryFor(e.repeater, ping.ts);
      final hits = _pingsOf.putIfAbsent(h.id, () => <int>{})..add(_pingIndex);
      h.timesHeard = hits.length;
      h.lastPingIndex = _pingIndex;
      h.lastHeardAt = ping.ts;
      h.lastSnrDb = e.snrDb;
      h.lastRssiDbm = e.rssiDbm;
      h.lastHops = e.hops;
      if (e.snrDb != null && (h.bestSnrDb == null || e.snrDb! > h.bestSnrDb!)) h.bestSnrDb = e.snrDb;
      h.lastDistanceM = h.match.distanceFrom(ping.lat, ping.lon);
    }
    _restate();
  }

  /// The entry [raw] is counted under, creating or re-keying entries so each repeater has one (see canonicalHeardIds).
  HeardRepeater _entryFor(String raw, DateTime ts) {
    final known = _alias[raw];
    if (known != null) return _byId[known]!;
    _alias[raw] = raw;
    _regroup(ts);
    return _byId[_alias[raw]!]!;
  }

  /// Rebuilds the entries from the aliases: ids of one repeater share one entry, shown under their longest id.
  void _regroup([DateTime? ts]) {
    final raws = _alias.keys.toList();
    final canon = canonicalHeardIds(raws, lookup);
    final old = Map.of(_byId);
    final oldPings = Map.of(_pingsOf);
    final oldAlias = Map.of(_alias);
    _byId.clear();
    _pingsOf.clear();
    final merged = <String, Set<HeardRepeater>>{};
    for (final raw in raws) {
      final c = canon[raw.toLowerCase()]!;
      // Keep the id's own spelling when it is the group's display id, so existing keys (and tests) stay the same.
      final display = raws.firstWhere((r) => r.toLowerCase() == c, orElse: () => c);
      _alias[raw] = display;
      final prev = old[oldAlias[raw]];
      final cur = _byId[display];
      if (cur == null) {
        final h = HeardRepeater(
          id: display,
          match: lookup.resolve(display),
          lastPingIndex: prev?.lastPingIndex ?? _pingIndex,
          lastHeardAt: prev?.lastHeardAt ?? ts ?? DateTime.now(),
        );
        if (prev != null) {
          h
            ..lastSnrDb = prev.lastSnrDb
            ..bestSnrDb = prev.bestSnrDb
            ..lastRssiDbm = prev.lastRssiDbm
            ..lastHops = prev.lastHops
            ..lastDistanceM = prev.lastDistanceM
            ..state = prev.state;
        }
        _byId[display] = h;
        if (prev != null) merged[display] = {prev};
      } else if (prev != null && (merged[display] ??= <HeardRepeater>{}).add(prev)) {
        // A second old entry joins this one: keep the newest "last" figures and the best SNR of both.
        if (prev.lastPingIndex > cur.lastPingIndex) {
          cur
            ..lastPingIndex = prev.lastPingIndex
            ..lastHeardAt = prev.lastHeardAt
            ..lastSnrDb = prev.lastSnrDb
            ..lastRssiDbm = prev.lastRssiDbm
            ..lastHops = prev.lastHops
            ..lastDistanceM = prev.lastDistanceM;
        }
        if (prev.bestSnrDb != null && (cur.bestSnrDb == null || prev.bestSnrDb! > cur.bestSnrDb!)) cur.bestSnrDb = prev.bestSnrDb;
      }
      final pings = oldPings[oldAlias[raw]];
      if (pings != null) _pingsOf.putIfAbsent(display, () => <int>{}).addAll(pings);
    }
    for (final e in _byId.entries) {
      e.value.timesHeard = _pingsOf[e.key]?.length ?? 0;
    }
  }

  void _restate() {
    for (final h in _byId.values) {
      h.state = (_pingIndex - h.lastPingIndex) < _holdPings ? HeardState.live : HeardState.stale;
    }
  }

  /// Re-resolve names after the repeater list changes (and merge ids the new list shows are one repeater).
  void relookup(RepeaterLookup l) {
    lookup = l;
    _regroup();
  }

  /// Live first (most recently heard first), then stale.
  List<HeardRepeater> get repeaters {
    final l = _byId.values.toList()
      ..sort((a, b) {
        if (a.state != b.state) return a.state == HeardState.live ? -1 : 1;
        final c = b.lastPingIndex.compareTo(a.lastPingIndex);
        return c != 0 ? c : (b.lastSnrDb ?? -99).compareTo(a.lastSnrDb ?? -99);
      });
    return l;
  }

  List<HeardRepeater> get live => repeaters.where((h) => h.state == HeardState.live).toList();
}
