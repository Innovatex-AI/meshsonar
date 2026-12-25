// The wire contract of the Master Planner endpoints (release 0.38), typed. Request and response shapes follow
// meshsonar-infra docs/planning/plan-tab-master-planner-2026-11-15.md section 4.4 as corrected by
// build-0.38-final-plan-2026-11-15.md section 5.4:
//   POST <base>/api/cmh/plan-link     PlanLinkRequest    -> PlanLinkResult     (score-link stays unchanged beside it)
//   POST <base>/api/cmh/plan-verify   PlanVerifyRequest  -> PlanVerifyResult   (the coverage run + what it adds)
//   POST <base>/api/cmh/plan-suggest  PlanSuggestRequest -> PlanSuggestResult  (Find sites, stage 1)
//   POST <base>/api/cmh/plan-reach    PlanReachRequest   -> PlanReachResult    (My spot, Planner round 6, Dec 2026: one place
//        against the repeaters around it; meshcore-insights src/server/plan-reach.server.ts, src/lib/plan/reach.ts)
// Round 6 also adds `heights` (PlanSweep for each end raised 5-100 ft, src/lib/plan/height-sweep.ts) to plan-link and
// `progress` (PlanSuggestProgress) to a preparing plan-suggest answer; both are optional, null on older servers.
// The region is the server's (its Host); no request carries a `region` field. Every response carries [PlanProvenance]
// (`model`, `terrain`, `asOf`, `confidence`). Only coordinates and settings leave the phone: never the drive position, a
// name or any identifier of the person. A wizard's approximate point is rounded to about 1 km here, at the seam, so no
// caller can send it more precisely.
//
// Parsing is tolerant (a missing or odd field takes its default) because servers roll out field by field; a response
// without the fields that make it usable throws [FormatException] (the client turns that into a CmatException).
// Pure Dart: no Flutter imports.

/// A point on the map, degrees.
class PlanPoint {
  final double lat, lon;
  const PlanPoint(this.lat, this.lon);

  /// Rounded to 5 places (about a metre) on the wire.
  Map<String, dynamic> toJson() => {'lat': _r(lat, 5), 'lon': _r(lon, 5)};

  /// Rounded to 2 places (about 1 km): the approximate point of the Find sites wizard (privacy rule, plan section 4.4).
  Map<String, dynamic> toApproximateJson() => {'lat': _r(lat, 2), 'lon': _r(lon, 2)};

  static PlanPoint? tryParse(Object? v) {
    if (v is! Map) return null;
    final la = _n(v['lat']), lo = _n(v['lon']);
    return la == null || lo == null ? null : PlanPoint(la, lo);
  }

  @override
  bool operator ==(Object other) => other is PlanPoint && other.lat == lat && other.lon == lon;
  @override
  int get hashCode => Object.hash(lat, lon);
  @override
  String toString() => 'PlanPoint($lat, $lon)';
}

/// The LoRa settings a plan is computed for (never hard-coded: the default comes from the region's radio preset).
class PlanRadio {
  final double freqMHz, bwKHz;
  final int sf, cr;
  const PlanRadio({required this.freqMHz, required this.bwKHz, required this.sf, required this.cr});

  /// The US MeshCore default (910.525 MHz, 62.5 kHz, SF7, CR5), used only when the region has no preset.
  static const usDefault = PlanRadio(freqMHz: 910.525, bwKHz: 62.5, sf: 7, cr: 5);

  Map<String, dynamic> toJson() => {'freqMHz': freqMHz, 'bwKHz': bwKHz, 'sf': sf, 'cr': cr};

  static PlanRadio? tryParse(Object? v) {
    if (v is! Map) return null;
    final f = _n(v['freqMHz']), b = _n(v['bwKHz']), s = _i(v['sf']), c = _i(v['cr']);
    return f == null || b == null || s == null || c == null ? null : PlanRadio(freqMHz: f, bwKHz: b, sf: s, cr: c);
  }

  @override
  bool operator ==(Object other) => other is PlanRadio && other.freqMHz == freqMHz && other.bwKHz == bwKHz && other.sf == sf && other.cr == cr;
  @override
  int get hashCode => Object.hash(freqMHz, bwKHz, sf, cr);
}

/// Tree and clutter loss, an estimate the person can change (labelled as one in the UI).
class PlanClutter {
  final double canopyM, dbPerKm;
  const PlanClutter({this.canopyM = 15, this.dbPerKm = 13.3});
  Map<String, dynamic> toJson() => {'canopyM': canopyM, 'dbPerKm': dbPerKm};
  static PlanClutter? tryParse(Object? v) => v is Map ? PlanClutter(canopyM: _n(v['canopyM']) ?? 15, dbPerKm: _n(v['dbPerKm']) ?? 13.3) : null;
}

/// Which way a link is judged: A to B (downlink, the repeater to the person), B to A (uplink) or both (the weaker one).
enum PlanDirection {
  down('down'),
  up('up'),
  both('both');

  final String wire;
  const PlanDirection(this.wire);
  static PlanDirection parse(Object? v) => values.firstWhere((d) => d.wire == v, orElse: () => PlanDirection.both);
}

/// How a site is mounted: on a pole at ground level, at treetop, or on a building (the candidate pool's heights).
enum PlanMount {
  ground('ground'),
  tree('tree'),
  building('building');

  final String wire;
  const PlanMount(this.wire);
  static PlanMount? tryParse(Object? v) => values.where((m) => m.wire == v).firstOrNull;
}

/// The three-state verdict every link and site shows.
enum PlanVerdict {
  likely('likely'),
  marginal('marginal'),
  unlikely('unlikely');

  final String wire;
  const PlanVerdict(this.wire);
  static PlanVerdict? tryParse(Object? v) => values.where((x) => x.wire == v).firstOrNull;
}

/// How much a number can be trusted: `measured` (our drives/observers say so), `calibrated` (the model, calibrated on
/// nearby measured data) or `estimate` (the model alone, unobserved here).
enum PlanConfidenceLevel {
  measured('measured'),
  calibrated('calibrated'),
  estimate('estimate');

  final String wire;
  const PlanConfidenceLevel(this.wire);
  static PlanConfidenceLevel parse(Object? v) => values.firstWhere((x) => x.wire == v, orElse: () => PlanConfidenceLevel.estimate);
}

/// What every planner response says about itself: which model, which terrain, how fresh and how sure.
class PlanProvenance {
  /// Model name and version, e.g. `profile+bullington+clutter v1`.
  final String model;

  /// Terrain source, e.g. `AWS Terrain Tiles (bare earth)`.
  final String terrain;

  /// When the data behind the answer was last refreshed (null when the server did not say).
  final DateTime? asOf;
  final PlanConfidenceLevel confidence;

  /// The plain-words reason for [confidence], e.g. "412 drive cells within 2 km" or "calibrated on Columbus".
  final String? confidenceNote;
  const PlanProvenance({
    this.model = 'estimate',
    this.terrain = 'terrain tiles',
    this.asOf,
    this.confidence = PlanConfidenceLevel.estimate,
    this.confidenceNote,
  });

  /// Reads `model`, `terrain`, `asOf` and `confidence` from a response. `model` and `terrain` may be strings or objects
  /// with `name`/`source`; `confidence` may be a string or `{level, note}`.
  static PlanProvenance of(Map<String, dynamic> j) {
    final m = j['model'], t = j['terrain'], c = j['confidence'];
    final model = m is String ? m : (m is Map ? _s(m['name']) ?? _s(m['note']) : null);
    final terrain = t is String ? t : (t is Map ? _s(t['source']) ?? _s(t['name']) : null);
    return PlanProvenance(
      model: model ?? 'estimate',
      terrain: terrain ?? 'terrain tiles',
      asOf: _t(j['asOf']),
      confidence: PlanConfidenceLevel.parse(c is Map ? c['level'] : c),
      confidenceNote: c is Map ? _s(c['note']) : null,
    );
  }
}

// ======================================================================================================== plan-link

class PlanLinkRequest {
  final PlanPoint a, b;

  /// Antenna heights above ground at A and B, metres.
  final double haM, hbM;
  final PlanRadio radio;
  final PlanClutter clutter;
  final PlanDirection direction;

  /// Public keys of A and B when they are known network nodes, so the server can attach measured evidence for the pair.
  /// Repeater keys are public data; never the person's own radio unless they picked it as an end.
  final String? aKey, bKey;
  const PlanLinkRequest({
    required this.a,
    required this.b,
    this.haM = 6,
    this.hbM = 6,
    this.radio = PlanRadio.usDefault,
    this.clutter = const PlanClutter(),
    this.direction = PlanDirection.both,
    this.aKey,
    this.bKey,
  });

  Map<String, dynamic> toJson() => {
        'a': a.toJson(),
        'b': b.toJson(),
        'haM': haM,
        'hbM': hbM,
        'radio': radio.toJson(),
        'clutter': clutter.toJson(),
        'direction': direction.wire,
        'aKey': ?aKey,
        'bKey': ?bKey,
      };
}

/// The terrain profile between A and B: ground elevation (m above sea level) at evenly spaced points and each point's
/// distance from A (km). Same shape as score-link's `profile`.
class PlanProfile {
  final List<double> distanceKm, groundM;
  const PlanProfile({required this.distanceKm, required this.groundM});
  static PlanProfile parse(Object? v) {
    final p = v is Map ? v : const {};
    final d = _ds(p['distanceKm']), g = _ds(p['groundM']);
    if (d.length < 2 || d.length != g.length) throw const FormatException('plan-link profile');
    return PlanProfile(distanceKm: d, groundM: g);
  }
}

/// The point where the first Fresnel zone is most obstructed and how much higher the lower end must go to clear it.
class PlanTightestPoint {
  final double km;
  final double raiseM;
  const PlanTightestPoint({required this.km, required this.raiseM});
}

/// The terrain ridge that blocks the line of sight, when one does.
class PlanRidge {
  final double km;
  final PlanPoint? at;
  final double? groundM;
  const PlanRidge({required this.km, this.at, this.groundM});
}

/// What our own data says about a pair of known nodes (`region_link`, hop pairs, neighbour reports).
class PlanMeasured {
  final int echoes;
  final double? meanSnr;
  final DateTime? lastAt;

  /// Where the evidence comes from, in plain words (e.g. `neighbor reports`, `drives`).
  final String source;
  const PlanMeasured({required this.echoes, this.meanSnr, this.lastAt, required this.source});
  static PlanMeasured? tryParse(Object? v) {
    if (v is! Map) return null;
    return PlanMeasured(echoes: _i(v['echoes']) ?? 0, meanSnr: _n(v['meanSnr']), lastAt: _t(v['lastAt']), source: _s(v['source']) ?? 'measured');
  }
}

/// The LoRa Lab's drive-calibrated estimate on a plan-link answer (`lab`, site Planner phase 3, model v1): the expected
/// signal from the terrain model fitted to real drive echoes. Optional: older servers and some regions send none.
class PlanLab {
  final String version;
  final double lossDb;

  /// Expected signal, dBm.
  final double rssiDbm;

  /// 1 SD of held-out drive residuals ("give or take").
  final double spreadDb;

  /// `repeater` when an end is within 100 m of a drive-fitted repeater, else `typical`.
  final String basis;

  /// Which end is the fitted repeater (`a`, `b`) or null.
  final String? end;
  final int echoes;
  final double clutterDb;

  /// `landcover`, `typical` or `none`.
  final String clutterBasis;

  /// dB above what the radio can decode; null when unknown.
  final double? marginDb;
  const PlanLab({
    required this.version,
    required this.lossDb,
    required this.rssiDbm,
    required this.spreadDb,
    this.basis = 'typical',
    this.end,
    this.echoes = 0,
    this.clutterDb = 0,
    this.clutterBasis = 'none',
    this.marginDb,
  });

  static PlanLab? tryParse(Object? v) {
    if (v is! Map) return null;
    final rssi = _n(v['rssiDbm']), loss = _n(v['lossDb']);
    if (rssi == null || loss == null) return null;
    return PlanLab(
      version: _s(v['version']) ?? '',
      lossDb: loss,
      rssiDbm: rssi,
      spreadDb: _n(v['spreadDb']) ?? 0,
      basis: _s(v['basis']) ?? 'typical',
      end: _s(v['end']),
      echoes: _i(v['echoes']) ?? 0,
      clutterDb: _n(v['clutterDb']) ?? 0,
      clutterBasis: _s(v['clutterBasis']) ?? 'none',
      marginDb: _n(v['marginDb']),
    );
  }

  /// The website's sentence (meshcore-insights planner.tsx labSentence), so the app and meshsonar.com/plan say the same.
  String get sentence {
    final lvl = 'about ${rssiDbm.round()} dBm (give or take ${spreadDb.round()} dB)';
    final m = marginDb;
    final margin = m == null
        ? ''
        : m >= 0
            ? ', ${m.round()} dB above what the radio can decode'
            : ', ${(-m).round()} dB below what the radio can decode';
    final from = basis == 'repeater'
        ? 'from $echoes drive ${echoes == 1 ? 'answer' : 'answers'} heard from ${end == 'a' ? 'A' : 'B'}, which folds in its real power, antenna and height'
        : 'from the typical repeater in our drive data';
    final cover = clutterBasis == 'typical'
        ? ' It allows for typical trees and buildings around the low end.'
        : clutterBasis == 'landcover'
            ? ' Trees and buildings around the low end cost about ${clutterDb.round()} dB.'
            : '';
    return 'Heard at $lvl$margin, $from.$cover';
  }
}

/// How the mesh already joins two known nodes that have not heard each other directly (plan-link `route`, site Planner):
/// the fewest hops over neighbour reports and observed hop pairs of the last 30 days.
class PlanRoute {
  final int hops;

  /// From A through the repeaters to B.
  final List<({String? key, String name, double? lat, double? lon})> path;
  final double? weakestSnr;
  const PlanRoute({required this.hops, required this.path, this.weakestSnr});

  static PlanRoute? tryParse(Object? v) {
    if (v is! Map) return null;
    final hops = _i(v['hops']);
    final raw = v['path'];
    if (hops == null || raw is! List || raw.length < 2) return null;
    final path = [
      for (final e in raw)
        if (e is Map) (key: _s(e['key']), name: _s(e['name']) ?? '?', lat: _n(e['lat']), lon: _n(e['lon'])),
    ];
    return PlanRoute(hops: hops, path: path, weakestSnr: _n(v['weakestSnr']));
  }

  /// The website's wording.
  String get sentence {
    final names = path.map((p) => p.name).join(' → ');
    final snr = weakestSnr;
    final weak = snr == null ? '' : ' (weakest hop ${snr < 0 ? '−' : ''}${snr.abs().round()} dB SNR)';
    return 'The mesh already connects them. Not heard directly, but packets get there in $hops ${hops == 1 ? 'hop' : 'hops'}: $names$weak.';
  }
}

class PlanLinkResult {
  final double km;
  final PlanProfile profile;

  /// Smallest clearance of the first Fresnel zone along the path, percent (100 = fully clear, negative = blocked).
  final double? fresnelClearancePct;
  final PlanTightestPoint? tightest;
  final PlanRidge? ridge;

  /// Terrain odds 0..1 that the link works.
  final double? odds;
  final PlanVerdict? verdict;

  /// Link margin above the receiver's sensitivity (after the 10 dB fade margin), dB.
  final double? marginDb;
  final PlanMeasured? measured;

  /// The drive-calibrated estimate, when the server sends one.
  final PlanLab? lab;

  /// The mesh route between two known nodes that do not hear each other directly, when there is one.
  final PlanRoute? route;

  /// What [verdict] and [marginDb] rest on: `drive-model` (the LoRa Lab estimate) or `profile` (the terrain profile model,
  /// as before PR #447). Null on older servers, which means `profile`.
  final String? verdictBasis;

  /// The profile model's margin when the verdict is from the drive model.
  final double? profileMarginDb;
  bool get fromDriveModel => verdictBasis == 'drive-model';

  /// The same verdict with one end raised through 5-100 ft (round 6 `heights`); null on older servers.
  final PlanLinkHeights? heights;
  final PlanProvenance provenance;
  final bool cached;
  const PlanLinkResult({
    required this.km,
    required this.profile,
    this.fresnelClearancePct,
    this.tightest,
    this.ridge,
    this.odds,
    this.verdict,
    this.marginDb,
    this.measured,
    this.lab,
    this.route,
    this.verdictBasis,
    this.profileMarginDb,
    this.heights,
    this.provenance = const PlanProvenance(),
    this.cached = false,
  });

  static PlanLinkResult parse(Map<String, dynamic> j) {
    final profile = PlanProfile.parse(j['profile']);
    final t = _m(j['tightest']), r = j['ridge'];
    return PlanLinkResult(
      km: _n(j['km']) ?? profile.distanceKm.last,
      profile: profile,
      fresnelClearancePct: _n(j['fresnelClearancePct']),
      tightest: _n(t['km']) == null ? null : PlanTightestPoint(km: _n(t['km'])!, raiseM: _n(t['raiseM']) ?? 0),
      ridge: r is Map && _n(r['km']) != null ? PlanRidge(km: _n(r['km'])!, at: PlanPoint.tryParse(r), groundM: _n(r['groundM'])) : null,
      odds: _n(j['odds']),
      verdict: PlanVerdict.tryParse(j['verdict']),
      marginDb: _n(j['marginDb']),
      measured: PlanMeasured.tryParse(j['measured']),
      lab: PlanLab.tryParse(j['lab']),
      route: PlanRoute.tryParse(j['route']),
      verdictBasis: _s(j['verdictBasis']),
      profileMarginDb: _n(j['profileMarginDb']),
      heights: PlanLinkHeights.tryParse(j['heights']),
      provenance: PlanProvenance.of(j),
      cached: j['cached'] == true,
    );
  }
}

// ======================================================================================================== plan-verify

class PlanVerifyRequest {
  final PlanPoint site;
  final PlanRadio radio;

  /// Antenna height above ground, metres.
  final double antennaM;
  final double txDbm, gainDbi;
  final PlanClutter clutter;

  /// The receiver the footprint is drawn for (`handheld`, `mobile`, `rooftop`) and its height above ground, metres.
  final String receiver;
  final double? receiverM;
  final PlanMount? mount;
  final PlanDirection direction;
  const PlanVerifyRequest({
    required this.site,
    this.radio = PlanRadio.usDefault,
    this.antennaM = 10,
    this.txDbm = 22,
    this.gainDbi = 3,
    this.clutter = const PlanClutter(),
    this.receiver = 'handheld',
    this.receiverM,
    this.mount,
    this.direction = PlanDirection.both,
  });

  Map<String, dynamic> toJson() => {
        'site': site.toJson(),
        'radio': radio.toJson(),
        'antennaM': antennaM,
        'txDbm': txDbm,
        'gainDbi': gainDbi,
        'clutter': clutter.toJson(),
        'receiver': receiver,
        'receiverM': ?receiverM,
        'mount': ?mount?.wire,
        'direction': direction.wire,
      };
}

/// Area of one signal band of a footprint.
class PlanBandArea {
  final String id, label;
  final double areaKm2;
  const PlanBandArea(this.id, this.label, this.areaKm2);
}

/// A network node the planned site is predicted to reach.
class PlanPredictedLink {
  final String publicKey, name;
  final double km, marginDb;
  const PlanPredictedLink({required this.publicKey, required this.name, required this.km, required this.marginDb});
}

class PlanVerifyResult {
  final double coveredKm2;
  final List<PlanBandArea> bands;
  final List<PlanPredictedLink> links;

  /// What the site adds to today's measured + modelled coverage.
  final double? newAreaKm2;
  final int? newPeople;
  final PlanProvenance provenance;
  final bool cached;

  /// The whole answer (the coverage run's `footprint` GeoJSON, `sweep`, `population`...), for the footprint layer.
  final Map<String, dynamic> raw;
  const PlanVerifyResult({
    required this.coveredKm2,
    this.bands = const [],
    this.links = const [],
    this.newAreaKm2,
    this.newPeople,
    this.provenance = const PlanProvenance(),
    this.cached = false,
    this.raw = const {},
  });

  static PlanVerifyResult parse(Map<String, dynamic> j) {
    if (j['coveredKm2'] is! num && j['bands'] is! List) throw const FormatException('plan-verify');
    return PlanVerifyResult(
      coveredKm2: _n(j['coveredKm2']) ?? 0,
      bands: [for (final b in _ms(j['bands'])) PlanBandArea(_s(b['id']) ?? '', _s(b['label']) ?? '', _n(b['areaKm2']) ?? 0)],
      links: [
        for (final l in _ms(j['links']))
          PlanPredictedLink(publicKey: _s(l['publicKey']) ?? '', name: _s(l['name']) ?? 'Repeater', km: _n(l['km']) ?? 0, marginDb: _n(l['marginDb']) ?? 0),
      ],
      newAreaKm2: _n(j['newAreaKm2']),
      newPeople: _i(j['newPeople']),
      provenance: PlanProvenance.of(j),
      cached: j['cached'] == true,
      raw: j,
    );
  }
}

// ======================================================================================================== plan-suggest

/// The Find sites goal chips (Map Definition `plan.goals`; default Best overall).
enum PlanGoal {
  coverage('coverage'),
  links('links'),
  redundancy('redundancy'),
  overall('overall');

  final String wire;
  const PlanGoal(this.wire);
  static PlanGoal parse(Object? v) => values.firstWhere((g) => g.wire == v, orElse: () => PlanGoal.overall);
}

class PlanBounds {
  final double south, north, west, east;
  const PlanBounds({required this.south, required this.north, required this.west, required this.east});
  Map<String, dynamic> toJson() => {'south': _r(south, 4), 'north': _r(north, 4), 'west': _r(west, 4), 'east': _r(east, 4)};
}

class PlanSuggestRequest {
  final PlanBounds bounds;
  final PlanGoal goal;

  /// At most 20 (the server caps it too).
  final int limit;
  final PlanRadio radio;
  final double antennaM, txDbm, gainDbi;
  final PlanClutter clutter;
  final PlanMount? mount;
  final double? receiverM;

  /// The wizard's "my approximate location", sent rounded to about 1 km ([PlanPoint.toApproximateJson]); null = none.
  final PlanPoint? near;
  const PlanSuggestRequest({
    required this.bounds,
    this.goal = PlanGoal.overall,
    this.limit = 10,
    this.radio = PlanRadio.usDefault,
    this.antennaM = 10,
    this.txDbm = 22,
    this.gainDbi = 3,
    this.clutter = const PlanClutter(),
    this.mount,
    this.receiverM,
    this.near,
  });

  static const int maxLimit = 20;

  Map<String, dynamic> toJson() => {
        'bounds': bounds.toJson(),
        'goal': goal.wire,
        'limit': limit.clamp(1, maxLimit),
        'radio': radio.toJson(),
        'antennaM': antennaM,
        'txDbm': txDbm,
        'gainDbi': gainDbi,
        'clutter': clutter.toJson(),
        'mount': ?mount?.wire,
        'receiverM': ?receiverM,
        if (near != null) 'near': near!.toApproximateJson(),
      };
}

/// An existing repeater a suggested site would link to.
class PlanSiteLink {
  final String key, name;
  final double km;
  final double? odds;
  final String? tier;
  const PlanSiteLink({required this.key, required this.name, required this.km, this.odds, this.tier});
}

/// How a suggested site changes the mesh's redundancy (from E8).
enum PlanRedundancyGain {
  none('none'),
  secondPath('second_path'),
  joinsComponents('joins_components'),
  removesSpof('removes_spof');

  final String wire;
  const PlanRedundancyGain(this.wire);
  static PlanRedundancyGain parse(Object? v) => values.firstWhere((x) => x.wire == v, orElse: () => PlanRedundancyGain.none);
}

class PlanSiteGain {
  final double? newAreaKm2;
  final int? newPeople;
  final List<PlanSiteLink> newLinks;
  final PlanRedundancyGain redundancy;

  /// The single point of failure this site removes, when [redundancy] is [PlanRedundancyGain.removesSpof].
  final String? spofName;
  const PlanSiteGain({this.newAreaKm2, this.newPeople, this.newLinks = const [], this.redundancy = PlanRedundancyGain.none, this.spofName});
}

class PlanSite {
  final String id;
  final PlanPoint at;
  final double? groundM, heightAboveM;

  /// `terrain`, `pole`, `tower`, `building`, `tree` (the candidate's source).
  final String kind;
  final PlanMount? mount;
  final String? osmId, osmOperator;

  /// 0-100 for the goal asked.
  final double score;

  /// Plain words: why this site.
  final String reason;
  final PlanSiteGain gain;

  /// Drives that went through dead zones this site would cover.
  final int deadZoneDrives;
  const PlanSite({
    required this.id,
    required this.at,
    this.groundM,
    this.heightAboveM,
    this.kind = 'terrain',
    this.mount,
    this.osmId,
    this.osmOperator,
    required this.score,
    this.reason = '',
    this.gain = const PlanSiteGain(),
    this.deadZoneDrives = 0,
  });

  static PlanSite? tryParse(Map<String, dynamic> j) {
    final at = PlanPoint.tryParse(j);
    final id = _s(j['id']) ?? (j['id'] is num ? '${j['id']}' : null);
    if (at == null || id == null) return null;
    final osm = _m(j['osm']), g = _m(j['gain']);
    return PlanSite(
      id: id,
      at: at,
      groundM: _n(j['groundM']),
      heightAboveM: _n(j['heightAboveM']),
      kind: _s(j['kind']) ?? 'terrain',
      mount: PlanMount.tryParse(j['mount']),
      osmId: _s(osm['id']) ?? (osm['id'] is num ? '${osm['id']}' : null),
      osmOperator: _s(osm['operator']),
      score: (_n(j['score']) ?? 0).clamp(0, 100).toDouble(),
      reason: _s(j['reason']) ?? '',
      gain: PlanSiteGain(
        newAreaKm2: _n(g['newAreaKm2']),
        newPeople: _i(g['newPeople']),
        newLinks: [
          for (final l in _ms(g['newLinks']))
            if (_s(l['key']) != null)
              PlanSiteLink(key: _s(l['key'])!, name: _s(l['name']) ?? 'Repeater', km: _n(l['km']) ?? 0, odds: _n(l['odds']), tier: _s(l['tier'])),
        ],
        redundancy: PlanRedundancyGain.parse(g['redundancy']),
        spofName: _s(g['spofName']),
      ),
      deadZoneDrives: _i(_m(j['evidence'])['deadZoneDrives']) ?? 0,
    );
  }
}

/// A repeater whose loss strands others (plan-suggest `critical`, worst first): [stranded] repeaters would lose the mesh.
class PlanCritical {
  final String key, name;
  final int stranded;
  final PlanPoint? at;
  const PlanCritical({required this.key, required this.name, required this.stranded, this.at});

  static PlanCritical? tryParse(Map<String, dynamic> j) {
    final key = _s(j['key']), n = _i(j['stranded']);
    if (key == null || n == null) return null;
    final lat = _n(j['lat']), lon = _n(j['lon']);
    return PlanCritical(key: key, name: _s(j['name']) ?? key.substring(0, key.length < 8 ? key.length : 8), stranded: n, at: lat == null || lon == null ? null : PlanPoint(lat, lon));
  }

  /// The box the site searches for a backup: ±0.15° latitude, ±0.2° longitude.
  PlanBounds? get backupBox => at == null ? null : PlanBounds(south: at!.lat - 0.15, north: at!.lat + 0.15, west: at!.lon - 0.2, east: at!.lon + 0.2);
}

/// The best few of the returned sites to build together, overlap taken out (plan-suggest `plan`).
class PlanBuildTogether {
  final int k;
  final List<({String id, double addsKm2, int? addsPeople, String? via})> sites;
  final double newAreaKm2, overlapKm2;
  final int? newPeople;

  /// Whether every chosen site joins the existing mesh (the server's `joined`; a count is read as "all joined" when it
  /// equals [k]).
  final bool joined;
  const PlanBuildTogether({required this.k, required this.sites, required this.newAreaKm2, required this.overlapKm2, this.newPeople, this.joined = false});

  static PlanBuildTogether? tryParse(Object? v) {
    if (v is! Map<String, dynamic>) return null;
    final sites = [
      for (final s in _ms(v['sites']))
        if (_s(s['id']) != null) (id: _s(s['id'])!, addsKm2: _n(s['addsKm2']) ?? 0, addsPeople: _i(s['addsPeople']), via: _s(s['via'])),
    ];
    if (sites.isEmpty) return null;
    final k = _i(v['k']) ?? sites.length;
    final j = v['joined'];
    return PlanBuildTogether(
      k: k,
      sites: sites,
      newAreaKm2: _n(v['newAreaKm2']) ?? 0,
      overlapKm2: _n(v['overlapKm2']) ?? 0,
      newPeople: _i(v['newPeople']),
      joined: j == true || (j is num && j >= k),
    );
  }

  Map<String, dynamic> toJson() => {
        'k': k,
        'sites': [for (final s in sites) {'id': s.id, 'addsKm2': s.addsKm2, 'addsPeople': s.addsPeople, 'via': s.via}],
        'newAreaKm2': newAreaKm2,
        'newPeople': newPeople,
        'overlapKm2': overlapKm2,
        'joined': joined,
      };
}

class PlanSuggestResult {
  /// How many candidates the region's table holds.
  final int pool;
  final List<PlanSite> sites;
  final List<String> notes;

  /// The region's candidate table is being built (first request in a region): try again shortly.
  final bool preparing;

  /// Repeaters whose loss strands others, worst first (up to 5); empty on older servers.
  final List<PlanCritical> critical;

  /// The best set to build together, or null.
  final PlanBuildTogether? plan;

  /// Where the region's preparation is, while [preparing] (round 6); null on older servers and once ready.
  final PlanSuggestProgress? progress;
  final PlanProvenance provenance;
  final bool cached;
  const PlanSuggestResult({
    this.pool = 0,
    this.sites = const [],
    this.notes = const [],
    this.preparing = false,
    this.critical = const [],
    this.plan,
    this.progress,
    this.provenance = const PlanProvenance(),
    this.cached = false,
  });

  static PlanSuggestResult parse(Map<String, dynamic> j) {
    if (j['sites'] is! List && j['preparing'] != true) throw const FormatException('plan-suggest');
    return PlanSuggestResult(
      pool: _i(j['pool']) ?? 0,
      sites: [for (final s in _ms(j['sites'])) ?PlanSite.tryParse(s)],
      notes: [for (final n in (j['notes'] is List ? j['notes'] as List : const [])) if (n is String && n.isNotEmpty) n],
      preparing: j['preparing'] == true,
      critical: [for (final c in _ms(j['critical'])) ?PlanCritical.tryParse(c)],
      plan: PlanBuildTogether.tryParse(j['plan']),
      progress: PlanSuggestProgress.tryParse(j['progress']),
      provenance: PlanProvenance.of(j),
      cached: j['cached'] == true,
    );
  }
}

/// Where a region's preparation is (plan-suggest `progress` while `preparing`): e.g. queued, step 0 of 6, "waiting its turn".
class PlanSuggestProgress {
  final String status;
  final int step, steps;
  final String label;
  const PlanSuggestProgress({required this.status, required this.step, required this.steps, required this.label});

  static PlanSuggestProgress? tryParse(Object? v) {
    if (v is! Map) return null;
    final steps = _i(v['steps']);
    final label = _s(v['label']);
    if (steps == null && label == null) return null;
    return PlanSuggestProgress(status: _s(v['status']) ?? '', step: _i(v['step']) ?? 0, steps: steps ?? 0, label: label ?? '');
  }

  Map<String, dynamic> toJson() => {'status': status, 'step': step, 'steps': steps, 'label': label};
}

// ======================================================================================================== heights (round 6)

/// One height of a [PlanSweep]: the margin and verdict with that end at [ft] feet above ground.
class PlanSweepRow {
  final int ft;
  final double marginDb;
  final PlanVerdict verdict;
  const PlanSweepRow({required this.ft, required this.marginDb, required this.verdict});
  Map<String, dynamic> toJson() => {'ft': ft, 'marginDb': marginDb, 'verdict': verdict.wire};
}

/// "How high does the antenna need to be?": the verdict with one end raised through 5, 10, 15, 20, 25, 30, 40, 50, 60, 80
/// and 100 ft (meshcore-insights src/lib/plan/height-sweep.ts).
class PlanSweep {
  final List<PlanSweepRow> rows;

  /// The lowest height tried that gives a clear link (margin 0 dB or more after the fade margin), or null.
  final int? clearAtFt;

  /// The lowest height tried that works at least on a good day (marginal or better), or null.
  final int? workableAtFt;
  const PlanSweep({required this.rows, this.clearAtFt, this.workableAtFt});

  static PlanSweep? tryParse(Object? v) {
    if (v is! Map) return null;
    final rows = <PlanSweepRow>[];
    for (final r in _ms(v['rows'])) {
      final ft = _i(r['ft']), m = _n(r['marginDb']), verdict = PlanVerdict.tryParse(r['verdict']);
      if (ft == null || m == null || verdict == null) continue;
      rows.add(PlanSweepRow(ft: ft, marginDb: m, verdict: verdict));
    }
    if (rows.length < 2) return null;
    rows.sort((a, b) => a.ft.compareTo(b.ft));
    return PlanSweep(rows: rows, clearAtFt: _i(v['clearAtFt']), workableAtFt: _i(v['workableAtFt']));
  }

  Map<String, dynamic> toJson() => {'rows': [for (final r in rows) r.toJson()], 'clearAtFt': clearAtFt, 'workableAtFt': workableAtFt};
}

/// plan-link `heights`: the sweep with end A raised and with end B raised (either may be null).
class PlanLinkHeights {
  final PlanSweep? a, b;
  const PlanLinkHeights({this.a, this.b});

  static PlanLinkHeights? tryParse(Object? v) {
    if (v is! Map) return null;
    final a = PlanSweep.tryParse(v['a']), b = PlanSweep.tryParse(v['b']);
    return a == null && b == null ? null : PlanLinkHeights(a: a, b: b);
  }

  Map<String, dynamic> toJson() => {'a': a?.toJson(), 'b': b?.toJson()};
}

// ======================================================================================================== plan-reach (round 6)

/// "Can I reach the mesh from here?": one place against the repeaters around it. The place is rounded to 4 places (about
/// 10 m) here, at the seam, as the server rounds it; it is the person's own spot (the phone's position or a map tap), sent
/// only when they open My spot, never stored or logged by the server. No name or identifier goes with it.
class PlanReachRequest {
  final PlanPoint at;

  /// Antenna height above ground, metres (the server takes 0.5-100).
  final double heightM;
  final PlanRadio? radio;
  final double? txDbm, gainDbi, kFactor;
  const PlanReachRequest({required this.at, this.heightM = 1.5, this.radio, this.txDbm, this.gainDbi, this.kFactor});

  static const double minHeightM = 0.5, maxHeightM = 100;

  Map<String, dynamic> toJson() => {
        'lat': _r(at.lat, 4),
        'lon': _r(at.lon, 4),
        'heightM': _r(heightM.clamp(minHeightM, maxHeightM).toDouble(), 1),
        if (radio != null) 'radio': radio!.toJson(),
        'txDbm': ?txDbm,
        'gainDbi': ?gainDbi,
        'kFactor': ?kFactor,
      };
}

/// What drives measured within 600 m of the place for one repeater: pings it answered, the best SNR, the last time.
class PlanReachNearby {
  final int pings;
  final double? bestSnr;
  final DateTime? lastAt;
  const PlanReachNearby({required this.pings, this.bestSnr, this.lastAt});

  static PlanReachNearby? tryParse(Object? v) {
    if (v is! Map) return null;
    return PlanReachNearby(pings: _i(v['pings']) ?? 0, bestSnr: _n(v['bestSnr']), lastAt: _t(v['lastAt']));
  }

  Map<String, dynamic> toJson() => {'pings': pings, 'bestSnr': bestSnr, 'lastAt': lastAt?.toUtc().toIso8601String()};
}

/// One repeater around the place, tested by plan-link's own model (so the list and a Link check never disagree).
class PlanReachRow {
  final String key, name, role;
  final PlanPoint at;
  final double km, bearingDeg;
  final PlanVerdict verdict;
  final double? marginDb, rssiDbm, fresnelClearancePct;

  /// Nothing on the ground blocks the straight line (null when unknown).
  final bool? los;

  /// Trees or buildings (land cover) rise above the straight line somewhere, as the Line of sight profile draws them (null when unknown).
  final bool? coverAbove;
  final PlanReachNearby? nearby;

  /// The verdict with the person's end raised 5-100 ft.
  final PlanSweep? heights;
  const PlanReachRow({
    required this.key,
    required this.name,
    this.role = 'repeater',
    required this.at,
    required this.km,
    required this.bearingDeg,
    required this.verdict,
    this.marginDb,
    this.rssiDbm,
    this.fresnelClearancePct,
    this.los,
    this.coverAbove,
    this.nearby,
    this.heights,
  });

  bool get heardNearby => (nearby?.pings ?? 0) > 0;

  static PlanReachRow? tryParse(Map<String, dynamic> j) {
    final key = _s(j['key']), at = PlanPoint.tryParse(j), verdict = PlanVerdict.tryParse(j['verdict']);
    if (key == null || at == null || verdict == null) return null;
    return PlanReachRow(
      key: key,
      name: _s(j['name']) ?? key.substring(0, key.length < 8 ? key.length : 8),
      role: _s(j['role']) ?? 'repeater',
      at: at,
      km: _n(j['km']) ?? 0,
      bearingDeg: _n(j['bearingDeg']) ?? 0,
      verdict: verdict,
      marginDb: _n(j['marginDb']),
      rssiDbm: _n(j['rssiDbm']),
      fresnelClearancePct: _n(j['fresnelClearancePct']),
      los: j['los'] is bool ? j['los'] as bool : null,
      coverAbove: j['coverAbove'] is bool ? j['coverAbove'] as bool : null,
      nearby: PlanReachNearby.tryParse(j['nearby']),
      heights: PlanSweep.tryParse(j['heights']),
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'name': name,
        'role': role,
        'lat': at.lat,
        'lon': at.lon,
        'km': km,
        'bearingDeg': bearingDeg,
        'verdict': verdict.wire,
        'marginDb': marginDb,
        'rssiDbm': rssiDbm,
        'los': los,
        if (coverAbove != null) 'coverAbove': coverAbove,
        'fresnelClearancePct': fresnelClearancePct,
        'nearby': nearby?.toJson(),
        'heights': heights?.toJson(),
      };
}

/// The counts and the one plain sentence at the top of a reach answer.
class PlanReachSummary {
  final int clear, marginal, blocked, heardNearby;

  /// The lowest height tried that gives at least one clear link, or null (none within 100 ft).
  final int? clearAtFt;
  final String headline;
  const PlanReachSummary({this.clear = 0, this.marginal = 0, this.blocked = 0, this.heardNearby = 0, this.clearAtFt, this.headline = ''});

  static PlanReachSummary parse(Object? v, List<PlanReachRow> rows) {
    final m = v is Map ? v : const {};
    final clear = _i(m['clear']) ?? rows.where((r) => r.verdict == PlanVerdict.likely).length;
    final marginal = _i(m['marginal']) ?? rows.where((r) => r.verdict == PlanVerdict.marginal).length;
    return PlanReachSummary(
      clear: clear,
      marginal: marginal,
      blocked: _i(m['blocked']) ?? (rows.length - clear - marginal),
      heardNearby: _i(m['heardNearby']) ?? rows.where((r) => r.heardNearby).length,
      clearAtFt: _i(m['clearAtFt']),
      headline: _s(m['headline']) ?? '',
    );
  }

  Map<String, dynamic> toJson() => {'clear': clear, 'marginal': marginal, 'blocked': blocked, 'heardNearby': heardNearby, 'clearAtFt': clearAtFt, 'headline': headline};
}

class PlanReachResult {
  /// The place as the server used it (rounded to about 10 m).
  final PlanPoint at;
  final double heightM;

  /// Best first: heard near here, then verdict, then margin.
  final List<PlanReachRow> reach;
  final PlanReachSummary summary;

  /// Repeaters not finished inside the server's deadline: ask once more and they come back from its cache.
  final List<String> pending;

  /// How many repeaters were tested.
  final int tested;

  /// The mast height assumed for the repeaters (they do not report one), metres.
  final double? repeaterHeightM;

  /// The model's name, when the server sent one.
  final String? model;
  final DateTime? asOf;
  final int? computeMs;
  const PlanReachResult({
    required this.at,
    required this.heightM,
    this.reach = const [],
    this.summary = const PlanReachSummary(),
    this.pending = const [],
    this.tested = 0,
    this.repeaterHeightM,
    this.model,
    this.asOf,
    this.computeMs,
  });

  static PlanReachResult parse(Map<String, dynamic> j) {
    final at = PlanPoint.tryParse(j['at']);
    if (at == null || j['reach'] is! List) throw const FormatException('plan-reach');
    final rows = [for (final r in _ms(j['reach'])) ?PlanReachRow.tryParse(r)];
    final m = j['model'];
    return PlanReachResult(
      at: at,
      heightM: _n(j['heightM']) ?? 1.5,
      reach: rows,
      summary: PlanReachSummary.parse(j['summary'], rows),
      pending: [for (final k in (j['pending'] is List ? j['pending'] as List : const [])) if (k is String && k.isNotEmpty) k],
      tested: _i(j['tested']) ?? rows.length,
      repeaterHeightM: _n(j['repeaterHeightM']),
      model: m is String ? _s(m) : (m is Map ? _s(m['name']) : null),
      asOf: _t(j['asOf']),
      computeMs: _i(j['computeMs']),
    );
  }

  Map<String, dynamic> toJson() => {
        'at': {'lat': at.lat, 'lon': at.lon},
        'heightM': heightM,
        'reach': [for (final r in reach) r.toJson()],
        'summary': summary.toJson(),
        'pending': pending,
        'tested': tested,
        'repeaterHeightM': repeaterHeightM,
        'model': model == null ? null : {'name': model},
        'asOf': asOf?.toUtc().toIso8601String(),
        'computeMs': computeMs,
      };
}

// ======================================================================================================== helpers
double _r(double v, int places) => double.parse(v.toStringAsFixed(places));
double? _n(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
int? _i(Object? v) => v is num && v.isFinite ? v.round() : null;
String? _s(Object? v) => v is String && v.isNotEmpty ? v : null;
DateTime? _t(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;
Map<String, dynamic> _m(Object? v) => v is Map<String, dynamic> ? v : const {};
List<Map<String, dynamic>> _ms(Object? v) => v is List ? [for (final e in v) if (e is Map<String, dynamic>) e] : const [];
List<double> _ds(Object? v) => v is List ? [for (final e in v) if (e is num && e.isFinite) e.toDouble()] : const [];
