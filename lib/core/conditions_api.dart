// Radio conditions (build 92): the LoRa Lab's tropospheric outlook for one spot, from the site's public endpoint
// GET <server>/api/public/conditions?lat=&lon= (contract v1, lora-lab conditions-sample-v1.json). Hourly NOAA HRRR analysis
// for the last 24 h plus the newest forecast: k (effective earth-radius factor, 1.33 is standard air), extra radio horizon in
// percent, the sharpest refractivity gradient below 1 km, whether a duct can trap each band, and a 0-10 outlook. Also the
// long links heard last night and the lab's verification scorecard. Pure Dart: no Flutter imports.
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'region_dataset_fetch.dart';
import 'units.dart' show Units;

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

  /// The lab's bolder, balloon-calibrated duct signal (contract v1, additive `duct_possible`): fires only without a full 915
  /// duct and lifts the hour's outlook to 6 or more. Shown as "Duct possible".
  final bool ductPossible;
  const ConditionsHour({required this.t, required this.forecast, this.k, this.extraRangePct, this.gminNPerKm, this.duct = const {}, this.outlook = 0, this.ductPossible = false});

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
      ductPossible: j['duct_possible'] == true,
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

  /// Share of the last 30 days' "duct possible" calls that weather balloons did NOT confirm (`duct_possible_rule.far`).
  final double? ductRuleFar;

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
    this.ductRuleFar,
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
      ductRuleFar: jDbl(jMap(j['duct_possible_rule'])['far']),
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

/// One map frame of the index: an hour with (maybe) a picture.
class ConditionsFrame {
  final DateTime t;
  final bool forecast;
  final bool hasPng;
  const ConditionsFrame({required this.t, required this.forecast, required this.hasPng});

  static ConditionsFrame? parse(Map<String, dynamic> j) {
    final t = jTime(j['t']);
    if (t == null) return null;
    return ConditionsFrame(t: t, forecast: j['kind'] == 'forecast', hasPng: j['has_png'] == true);
  }

  /// `YYYYMMDDHH` in UTC, as the frame URL wants it.
  String get stamp {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}${two(t.hour)}';
  }
}

/// The map index (the endpoint with no position): the frames' corners, the hours that have a picture, last night's links.
class ConditionsIndex {
  /// South-west and north-east corners of every frame picture.
  final double south, west, north, east;
  final List<ConditionsFrame> frames;
  final List<ConditionsLink> lastNight;
  const ConditionsIndex({required this.south, required this.west, required this.north, required this.east, this.frames = const [], this.lastNight = const []});

  static ConditionsIndex parse(Map<String, dynamic> j) {
    final b = j['bounds'];
    double? at(int i, int k) => b is List && b.length > i && b[i] is List && (b[i] as List).length > k ? jDbl((b[i] as List)[k]) : null;
    final s = at(0, 0), w = at(0, 1), n = at(1, 0), e = at(1, 1);
    if (s == null || w == null || n == null || e == null || s >= n || w >= e) throw const FormatException('bad bounds');
    final frames = [for (final f in jMaps(j['frames'])) ?ConditionsFrame.parse(f)]..sort((a, b) => a.t.compareTo(b.t));
    final links = [for (final l in jMaps(jMap(j['last_night'])['links'])) ?ConditionsLink.parse(l)]..sort((a, b) => b.km.compareTo(a.km));
    return ConditionsIndex(south: s, west: w, north: n, east: e, frames: frames, lastNight: links);
  }

  /// Frames that have a picture.
  List<ConditionsFrame> get drawable => [for (final f in frames) if (f.hasPng) f];

  /// The drawable frame for [now]: the newest not after it, else the first; null when none has a picture.
  int? indexAt(DateTime now) {
    final d = drawable;
    if (d.isEmpty) return null;
    var best = 0;
    for (var i = 0; i < d.length; i++) {
      if (!d[i].t.isAfter(now)) best = i;
    }
    return best;
  }
}

/// How strong an hour is, for its colour: the site's tones (conditions-page.tsx).
enum OutlookTone { calm, some, good, duct }

/// The outlook in words, as meshsonar.com/propagation says it (0-10; 8+ means a duct deep enough to trap 915 MHz).
({String word, OutlookTone tone}) outlookOf(int o) {
  if (o >= 8) return (word: 'Ducting likely', tone: OutlookTone.duct);
  if (o >= 6) return (word: 'Good extra range', tone: OutlookTone.good);
  if (o >= 3) return (word: 'Some extra range', tone: OutlookTone.some);
  return (word: 'Normal range', tone: OutlookTone.calm);
}

/// The outlook word alone.
String outlookWord(int outlook) => outlookOf(outlook).word;

/// An hour in words: the outlook, or "Duct possible" when the balloon-calibrated signal fires without a full 915 duct
/// (the site's `hourOutlook`).
({String word, OutlookTone tone}) hourOutlook(ConditionsHour h) {
  final w = outlookOf(h.outlook);
  return h.ductPossible && !h.ductOn('915') && w.tone != OutlookTone.duct ? (word: 'Duct possible', tone: OutlookTone.good) : w;
}

class ConditionsApi {
  final String baseUrl;
  final http.Client? client;
  ConditionsApi(this.baseUrl, {this.client});

  Uri uriFor(double lat, double lon) {
    final b = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$b/api/public/conditions').replace(queryParameters: {'lat': lat.toStringAsFixed(2), 'lon': lon.toStringAsFixed(2)});
  }

  Future<RegionFetch<Conditions>> fetch(double lat, double lon) => fetchRegionDataset(uriFor(lat, lon), Conditions.parse, client: client);

  String get _base => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Uri get indexUri => Uri.parse('$_base/api/public/conditions');
  Future<RegionFetch<ConditionsIndex>> fetchIndex() => fetchRegionDataset(indexUri, ConditionsIndex.parse, client: client);

  /// The 915 MHz picture for [f] (Mercator-spaced rows over the index's corners).
  Uri frameUri(ConditionsFrame f) => Uri.parse('$_base/api/public/conditions-frame/${f.stamp}.png');
}

/// Past this the horizon figure stops meaning anything (k runs to infinity as the bend nears the Earth's curve).
const int extraRangeCap = 150;

/// "3% further" / "3% shorter" / "more than 150% further": the site's horizonWords (conditions-page.tsx).
String horizonWords(int v) => v > extraRangeCap ? 'more than $extraRangeCap% further' : v == 0 ? 'the same as' : v > 0 ? '$v% further' : '${-v}% shorter';

/// The hour in one or two sentences, word for word the site's nowSentence (meshsonar.com/propagation, PR 549). Extra range
/// is the average bend of the lowest 300 m; "duct possible" is the sharpest single layer below 1 km, so an hour can read
/// "3% shorter" and still have a duct possible: the sentence says why. [far] is [Conditions.ductRuleFar].
String nowSentence(ConditionsHour h, {double? far}) {
  final reach = 'radio horizon about ${horizonWords(h.extraRangePct ?? 0)}${(h.extraRangePct ?? 0) == 0 ? '' : ' than'} normal';
  final cap = 'R${reach.substring(1)}';
  if (h.ductOn('915')) return '$cap, with a duct that can trap 915 MHz.';
  if (!h.ductPossible) return '$cap.';
  final avg = (h.extraRangePct ?? 0) >= 10 ? 'bends signals more than usual ($reach)' : 'bends signals about normally ($reach)';
  final right = far == null ? null : ((1 - far) * 10).round();
  return 'On average the air near the ground $avg, but one thin layer is bending them sharply enough that a duct may form. '
      'If it does, repeaters far past the horizon can hear each other.'
      '${right != null ? ' Weather balloons confirmed about $right in 10 of these calls over the last 30 days; the line is re-tuned daily.' : ' The line is re-tuned every day against weather balloons.'}';
}

/// Radio horizon in metres between antennas [h1M] and [h2M] metres up for effective earth-radius factor [k] (4/3 is
/// normal air): the site's horizonMi (conditions-air.tsx, 1.22 sqrt(k) (sqrt h1 + sqrt h2) miles with feet) in metres,
/// a 30 ft (9.144 m) repeater to a handheld at 6 ft (1.8288 m). About 18 km (11 miles) in normal air.
double horizonM(double k, {double h1M = 9.144, double h2M = 1.8288}) {
  final kk = k.clamp(0.1, 50.0);
  return 3556.33 * math.sqrt(kk) * (math.sqrt(h1M) + math.sqrt(h2M));
}

/// A fixed height phrase in the person's height unit: [imperial] when heights show in feet, else [metric]. Lives here,
/// in core, so the screens never carry a raw unit (test/core/no_raw_units_test.dart).
String heightPhrase(Units u, {required String imperial, required String metric}) => u.heightImperial ? imperial : metric;

/// The balloon's fixed layers, in the site's words.
String lowest300(Units u) => heightPhrase(u, imperial: '1,000 ft', metric: '300 m');
String belowSharpLayer(Units u) => heightPhrase(u, imperial: '3,300 ft', metric: '1 km');
String belowDuctCeiling(Units u) => heightPhrase(u, imperial: '10,000 ft', metric: '3 km');

/// One duct a weather balloon measured: base and top in metres, and whether it is deep and strong enough to trap 915 MHz.
class SondeDuct {
  final double base, top;
  final bool traps915;
  const SondeDuct({required this.base, required this.top, required this.traps915});
}

/// One balloon profile: when it was valid, the sharpest refractivity gradient below 1 km (N/km) and its height, the average
/// of the lowest 300 m, k, extra range and the ducts.
class Sounding {
  final DateTime valid;
  final double? gmin, gminZ, g300, k;
  final int? extraRangePct;
  final List<SondeDuct> ducts;
  const Sounding({required this.valid, this.gmin, this.gminZ, this.g300, this.k, this.extraRangePct, this.ducts = const []});

  static Sounding? parse(Map<String, dynamic> j) {
    final v = jTime(j['valid']);
    if (v == null) return null;
    return Sounding(
      valid: v,
      gmin: jDbl(j['gmin']),
      gminZ: jDbl(j['gmin_z']),
      g300: jDbl(j['g300']),
      k: jDbl(j['k']),
      extraRangePct: jInt(j['extra_range_pct']),
      ducts: [
        for (final d in jMaps(j['ducts']))
          if (jDbl(d['base']) != null && jDbl(d['top']) != null) SondeDuct(base: jDbl(d['base'])!, top: jDbl(d['top'])!, traps915: d['traps915'] == true),
      ],
    );
  }
}

/// The newest weather balloon launched near a spot (GET /api/public/sonde?lat=&lon=, the Propagation Lab's balloon panel):
/// NOAA radiosondes, twice a day. 404 = no launch site within 500 km.
class Sonde {
  final String stationName;
  final double stationKm;
  final Sounding latest;
  final String? source;
  const Sonde({required this.stationName, required this.stationKm, required this.latest, this.source});

  static Sonde parse(Map<String, dynamic> j) {
    final st = jMap(j['station']);
    final name = jStr(st['name']);
    final km = jDbl(st['km']);
    final latest = Sounding.parse(jMap(j['latest']));
    if (name == null || km == null || latest == null) throw const FormatException('not a balloon profile');
    return Sonde(stationName: name, stationKm: km, latest: latest, source: jStr(j['source']));
  }

  /// What the balloon found, in the site's words (BalloonPanel), heights through [u] (rounded to 10 ft or 10 m).
  String verdict(Units u) {
    String ft(double m) => u.heightRounded(m);
    final s = latest;
    SondeDuct? trap;
    for (final d in s.ducts) {
      if (d.traps915) {
        trap = d;
        break;
      }
    }
    final any = s.ducts.isEmpty ? null : s.ducts.first;
    if (trap != null) return 'a duct from ${u.heightRangeRounded(trap.base, trap.top)} deep enough to trap 915 MHz';
    if (any != null) return 'a duct from ${u.heightRangeRounded(any.base, any.top)}, too thin or weak to trap 915 MHz (it can trap shorter waves)';
    if (s.gmin != null && s.gmin! < -120) return 'no duct, but a sharp layer near ${ft(s.gminZ ?? 0)} bending signals hard (${s.gmin!.round()} N/km)';
    return 'no duct: the air bent radio about normally';
  }
}


extension ConditionsSonde on ConditionsApi {
  Uri sondeUri(double lat, double lon) => Uri.parse('$_sondeBase/api/public/sonde').replace(queryParameters: {'lat': lat.toStringAsFixed(2), 'lon': lon.toStringAsFixed(2)});
  String get _sondeBase => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  /// The newest balloon profile near the spot; notFound when none is launched within 500 km.
  Future<RegionFetch<Sonde>> fetchSonde(double lat, double lon) => fetchRegionDataset(sondeUri(lat, lon), Sonde.parse, client: client);
}
