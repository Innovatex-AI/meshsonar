// Radio conditions (build 92): the LoRa Lab's tropospheric outlook for one spot, from the site's public endpoint
// GET <server>/api/public/conditions?lat=&lon= (contract v1, lora-lab conditions-sample-v1.json). Hourly NOAA HRRR analysis
// for the last 24 h plus the newest forecast: k (effective earth-radius factor, 1.33 is standard air), extra radio horizon in
// percent, the sharpest refractivity gradient below 1 km, whether a duct can trap each band, and a 0-10 outlook. Also the
// long links heard last night and the lab's verification scorecard. Pure Dart: no Flutter imports.
import 'package:http/http.dart' as http;

import 'region_dataset_fetch.dart';

/// One hour of conditions.
class ConditionsHour {
  final DateTime t;

  /// True for a forecast hour, false for an analysis (what the weather was).
  final bool forecast;
  final double? k;
  final int? extraRangePct;
  final int? gminNPerKm;

  /// Band ("915", "868", "433") -> a duct strong and thick enough to trap it.
  final Map<String, bool> duct;

  /// 0-10.
  final int outlook;
  const ConditionsHour({required this.t, required this.forecast, this.k, this.extraRangePct, this.gminNPerKm, this.duct = const {}, this.outlook = 0});

  bool ductOn(String band) => duct[band] == true;

  static ConditionsHour? parse(Map<String, dynamic> j) {
    final t = jTime(j['t']);
    if (t == null) return null;
    final d = jMap(j['duct']);
    return ConditionsHour(
      t: t,
      forecast: j['kind'] == 'forecast',
      k: jDbl(j['k']),
      extraRangePct: jInt(j['extra_range_pct']),
      gminNPerKm: jInt(j['gmin_n_per_km']),
      duct: {for (final e in d.entries) if (e.value is bool) e.key: e.value as bool},
      outlook: (jInt(j['outlook']) ?? 0).clamp(0, 10),
    );
  }
}

/// A long link heard last night.
class ConditionsLink {
  final int km;
  final double aLat, aLon, bLat, bLon;
  final DateTime? hour;
  final String? region;
  const ConditionsLink({required this.km, required this.aLat, required this.aLon, required this.bLat, required this.bLon, this.hour, this.region});

  static ConditionsLink? parse(Map<String, dynamic> j) {
    final km = jInt(j['km']);
    final a = j['a'], b = j['b'];
    if (km == null || a is! List || b is! List || a.length < 2 || b.length < 2) return null;
    final p = [jDbl(a[0]), jDbl(a[1]), jDbl(b[0]), jDbl(b[1])];
    if (p.any((v) => v == null)) return null;
    return ConditionsLink(km: km, aLat: p[0]!, aLon: p[1]!, bLat: p[2]!, bLon: p[3]!, hour: jTime(j['hour']), region: jStr(j['region']));
  }
}

class Conditions {
  final int version;
  final String? model;
  final DateTime? generated;
  final String band;
  final double? lat, lon;
  final List<ConditionsHour> hours;
  final String? lastNightNote;
  final List<ConditionsLink> lastNight;

  /// How much more often long links were heard in high-outlook hours than in the same pair's other hours.
  final double? lift, liftNight;
  final int? scoredHours, scoredPairs;
  final String? attribution;

  const Conditions({
    required this.version,
    this.model,
    this.generated,
    this.band = '915',
    this.lat,
    this.lon,
    this.hours = const [],
    this.lastNightNote,
    this.lastNight = const [],
    this.lift,
    this.liftNight,
    this.scoredHours,
    this.scoredPairs,
    this.attribution,
  });

  static Conditions parse(Map<String, dynamic> j) {
    final v = jInt(j['version']) ?? 0;
    if (v != 1) throw const FormatException('unknown conditions version');
    final loc = jMap(j['location']);
    final ln = jMap(j['last_night']);
    final sc = jMap(j['scorecard']);
    final hours = [for (final h in jMaps(j['hours'])) ?ConditionsHour.parse(h)]..sort((a, b) => a.t.compareTo(b.t));
    final links = [for (final l in jMaps(ln['links'])) ?ConditionsLink.parse(l)]..sort((a, b) => b.km.compareTo(a.km));
    return Conditions(
      version: v,
      model: jStr(j['model']),
      generated: jTime(j['generated']),
      band: jStr(j['band_default']) ?? '915',
      lat: jDbl(loc['lat']),
      lon: jDbl(loc['lon']),
      hours: hours,
      lastNightNote: jStr(ln['note']),
      lastNight: links,
      lift: jDbl(sc['within_pair_lift']),
      liftNight: jDbl(sc['within_pair_lift_night']),
      scoredHours: jInt(sc['hours']),
      scoredPairs: jInt(sc['pairs']),
      attribution: jStr(j['attribution']),
    );
  }

  /// The hour that holds [now] (the newest hour not after it), else the first hour; null when there are none.
  ConditionsHour? hourAt(DateTime now) {
    ConditionsHour? best;
    for (final h in hours) {
      if (!h.t.isAfter(now)) best = h;
    }
    return best ?? (hours.isEmpty ? null : hours.first);
  }

  /// Hours after [now], in order.
  List<ConditionsHour> ahead(DateTime now) => [for (final h in hours) if (h.t.isAfter(now)) h];

  /// The best upcoming hour (highest outlook, earliest on a tie), or null.
  ConditionsHour? bestAhead(DateTime now) {
    ConditionsHour? best;
    for (final h in ahead(now)) {
      if (best == null || h.outlook > best.outlook) best = h;
    }
    return best;
  }
}

/// The outlook in words.
String outlookWord(int outlook) => switch (outlook) {
      <= 1 => 'Normal',
      <= 4 => 'A little better than usual',
      <= 7 => 'Better than usual',
      _ => 'Ducting: long links likely',
    };

class ConditionsApi {
  final String baseUrl;
  final http.Client? client;
  ConditionsApi(this.baseUrl, {this.client});

  Uri uriFor(double lat, double lon) {
    final b = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$b/api/public/conditions').replace(queryParameters: {'lat': lat.toStringAsFixed(2), 'lon': lon.toStringAsFixed(2)});
  }

  Future<RegionFetch<Conditions>> fetch(double lat, double lon) => fetchRegionDataset(uriFor(lat, lon), Conditions.parse, client: client);
}
