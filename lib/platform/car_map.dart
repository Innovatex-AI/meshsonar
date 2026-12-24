// The CarPlay Map tab (build 103, CarPlay Driving Task): the repeaters near the car as pins on Apple's map.
//
// Apple's point-of-interest template takes at most 12 places and may refresh them at most once a minute (CarPlay
// Developer Guide, October 2026), so the car asks for [nearestCarRepeaters] with its position and gets the 12 that
// matter most: the person's own repeaters when they are close, then the nearest ones. Each pin is coloured like the
// Repeaters tab: green, yellow or red from My repeaters for the person's own; green for one a ping of this drive
// reached; grey for the rest.
import 'dart:math' as math;

import '../core/conditions_api.dart';
import '../core/drive_next.dart';
import '../core/model.dart';

/// How far (km) the person's own repeaters still count as "near" and are listed first.
const double carMineRadiusKm = 40;

/// Apple's limit for the point-of-interest template.
const int carMapMaxPins = 12;

double _km(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a.toDouble())));
}

/// The keys (or whole-byte prefixes) of the repeaters that heard the drive's pings, newest hearing per key in ms.
Map<String, int> heardOnDrive(Iterable<DrivePing> pings) {
  final out = <String, int>{};
  for (final p in pings) {
    final at = p.ts.millisecondsSinceEpoch;
    for (final e in p.echoes) {
      final k = e.repeater.toLowerCase();
      if (k.isEmpty) continue;
      if ((out[k] ?? 0) < at) out[k] = at;
    }
  }
  return out;
}

/// The repeaters that heard [p] (key or whole-byte prefix, lower case) with their best SNR.
Map<String, double?> lastPingEchoes(DrivePing? p) {
  final out = <String, double?>{};
  if (p == null) return out;
  for (final e in p.echoes) {
    final k = e.repeater.toLowerCase();
    if (k.isEmpty) continue;
    final was = out[k];
    if (!out.containsKey(k) || (e.snrDb != null && (was == null || e.snrDb! > was))) out[k] = e.snrDb;
  }
  return out;
}

/// The pins for the car's map, at most [limit], as maps for the platform channel:
/// {key, name, lat, lon, status (ok|weak|quiet|heard|none), word, lastTsMs?, mine, km, away?}; [distance] writes 'away' in the
/// app's own units.
///
/// [mineStatus] is My repeaters: key -> {status, word, lastTsMs} (from the hub; may be empty when it did not load).
/// [heard] is [heardOnDrive] of this drive's pings (a key or a whole-byte prefix of one).
List<Map<String, Object?>> nearestCarRepeaters({
  required List<RepeaterRef> all,
  required double lat,
  required double lon,
  Set<String> mine = const {},
  Map<String, Map<String, Object?>> mineStatus = const {},
  Map<String, int> heard = const {},
  Map<String, double?> lastPing = const {},
  bool driving = true,
  String Function(double metres)? distance,
  int limit = carMapMaxPins,
}) {
  final rows = <({RepeaterRef r, double km, bool mine})>[];
  for (final r in all) {
    if (r.lat == 0 && r.lon == 0) continue;
    final k = r.key.toLowerCase();
    rows.add((r: r, km: _km(lat, lon, r.lat, r.lon), mine: mine.contains(k)));
  }
  rows.sort((a, b) {
    final am = a.mine && a.km <= carMineRadiusKm, bm = b.mine && b.km <= carMineRadiusKm;
    if (am != bm) return am ? -1 : 1;
    return a.km.compareTo(b.km);
  });
  int? heardAt(String key) {
    int? best;
    heard.forEach((p, at) {
      if (key.startsWith(p) && (best == null || at > best!)) best = at;
    });
    return best;
  }

  /// The best SNR of the drive's latest ping at [key] (by key prefix); the key is absent when that ping didn't reach it.
  ({double? snr})? lastPingAt(String key) {
    ({double? snr})? out;
    lastPing.forEach((p, snr) {
      if (!key.startsWith(p)) return;
      if (out == null || (snr != null && (out!.snr == null || snr > out!.snr!))) out = (snr: snr);
    });
    return out;
  }

  return [
    for (final x in rows.take(limit))
      () {
        final k = x.r.key.toLowerCase();
        final own = mineStatus[k];
        final h = heardAt(k);
        final lp = lastPingAt(k);
        final String status;
        final String word;
        int? last;
        if (own != null && own['status'] is String && own['status'] != 'unknown') {
          status = own['status']! as String;
          word = (own['word'] as String?) ?? '';
          last = own['lastTsMs'] as int?;
        } else if (h != null) {
          status = 'heard';
          word = 'Heard your ping';
          last = h;
        } else {
          status = 'none';
          // The pin already says "Yours" for the person's own ('mine'); no drive running = nothing to say about being heard.
          word = x.mine || !driving ? '' : 'Not heard on this drive';
        }
        return <String, Object?>{
          'key': k,
          'name': x.r.name.isEmpty ? k.substring(0, math.min(8, k.length)).toUpperCase() : x.r.name,
          'lat': x.r.lat,
          'lon': x.r.lon,
          'status': status,
          'word': word,
          'lastTsMs': last,
          'mine': x.mine,
          'room': x.r.isRoom,
          'km': double.parse(x.km.toStringAsFixed(2)),
          if (distance != null) 'away': distance(x.km * 1000),
          'lastPing': lp != null,
          if (lp?.snr != null) 'snr': double.parse(lp!.snr!.toStringAsFixed(1)),
        };
      }(),
  ];
}

// ---------- Build 104: Drive here (coverage gaps) and Conditions for the car ----------

/// 8 compass points for a car screen ("NE"); 16 would be too fine to read at a glance.
String carCompass(double deg) {
  const pts = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  final d = ((deg % 360) + 360) % 360;
  return pts[((d + 22.5) ~/ 45) % 8];
}

/// The "Drive here" rows: coverage gaps near the car, nearest first (lib/core/drive_next.dart, the site's rules).
/// [distance] formats metres in the phone's units ("2.3 mi"). Each row:
/// {kind: silent|unmapped, lat, lon, metres, title, detail, label}.
List<Map<String, Object?>> carGapRows(
  List<DriveTarget> targets, {
  required double lat,
  required double lon,
  required String Function(double metres) distance,
}) {
  final rows = [...targets]..sort((a, b) => a.distanceM.compareTo(b.distanceM));
  return [
    for (final t in rows)
      () {
        final dir = carCompass(bearingDegrees(lat, lon, t.lat, t.lon));
        final silent = t.kind == DriveTargetKind.silent;
        final kind = silent ? 'Silent spot' : 'Not driven yet';
        return <String, Object?>{
          'kind': silent ? 'silent' : 'unmapped',
          'lat': t.lat,
          'lon': t.lon,
          'metres': t.distanceM.round(),
          'title': '$kind · ${distance(t.distanceM)} $dir',
          'detail': silent
              ? '${t.pings == 1 ? '1 ping' : '${t.pings} pings'} here, no repeater answered'
              : 'Nobody has driven here yet',
          'label': silent ? 'MeshSonar: silent spot' : 'MeshSonar: not driven yet',
        };
      }(),
  ];
}

/// The car's Conditions tab: the radio outlook where the phone is, now and the best hour ahead (meshsonar.com/propagation'
/// words). Null when [c] has no hours.
Map<String, Object?>? carConditions(Conditions c, DateTime now) {
  final h = c.hourAt(now);
  if (h == null) return null;
  final w = hourOutlook(h);
  final best = c.bestAhead(now);
  final ahead = c.ahead(now);
  final until = ahead.isEmpty ? null : ahead.first.t;
  return {
    'word': w.word,
    'tone': w.tone.name,
    'score': h.outlook,
    if (h.extraRangePct != null) 'extraRangePct': h.extraRangePct,
    if (h.k != null) 'k': double.parse(h.k!.toStringAsFixed(2)),
    'ducting915': h.ductOn('915'),
    'ductPossible': h.ductPossible && !h.ductOn('915'),
    'sentence': nowSentence(h, far: c.ductRuleFar),
    if (until != null) 'untilMs': until.millisecondsSinceEpoch,
    if (best != null && best.outlook > h.outlook) ...{
      'bestWord': hourOutlook(best).word,
      'bestAtMs': best.t.millisecondsSinceEpoch,
      'bestScore': best.outlook,
    },
    if (c.generated != null) 'generatedMs': c.generated!.millisecondsSinceEpoch,
  };
}
