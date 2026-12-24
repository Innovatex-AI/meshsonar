// The planner's radio model, mirrored from meshcore-insights src/lib/plan/rf.ts (site PR 457, Dec 2026): same names,
// same numbers, so the app and meshsonar.com/plan give the same answer for the same controls. Keep them in step.
//
// Every control on the Radio panel and on a station feeds one link budget, so moving a control recolours every line at
// once without asking the server again. The server (plan-mesh `loss`, plan-link `lab`) supplies the path loss once per
// geometry: free space + terrain diffraction (Deygout/Bullington, k-factor) + low-end clutter, and the drive-calibrated
// offset.
//   rssi(A->B) = txA + gainA - cableA + gainB - cableB - pathLoss + calibration + lift
//   calibration = offsetDb - 28: what drives measured against a 22 dBm / 3 dBi + 3 dBi textbook link.
//   A repeater the lab fitted from drives keeps its measured transmitter (its power and antenna are in its offset).
//   margin = rssi - sensitivity(BW, NF, SF); clear: margin >= fade margin; marginal: 0 to fade margin; blocked: below.
import 'dart:collection';
import 'dart:math' as math;

import '../plan_contract.dart' show PlanVerdict;
import 'airtime_calc.dart' show meshcorePreamble;
import 'link_model.dart' show snrFloorForSf;

// ---------------------------------------------------------------- radio settings (one per plan)

class RfPreset {
  final String id, label;
  final double freqMHz, bwKHz;
  final int sf, cr;
  const RfPreset(this.id, this.label, this.freqMHz, this.bwKHz, this.sf, this.cr);
}

const List<RfPreset> rfPresets = [
  RfPreset('meshcore-us', 'MeshCore US (910.525 MHz, 62.5 kHz, SF7)', 910.525, 62.5, 7, 5),
  RfPreset('meshcore-us-sf8', 'MeshCore US, SF8', 910.525, 62.5, 8, 5),
  RfPreset('meshcore-us-250', 'MeshCore long range (250 kHz, SF10)', 910.525, 250, 10, 5),
  RfPreset('meshcore-us-500', 'MeshCore wide (500 kHz, SF7)', 910.525, 500, 7, 5),
  RfPreset('meshcore-eu', 'MeshCore EU/UK (869.618 MHz, 62.5 kHz, SF8)', 869.618, 62.5, 8, 8),
  RfPreset('meshtastic-longfast', 'Meshtastic LongFast (906.875 MHz, 250 kHz, SF11)', 906.875, 250, 11, 5),
  RfPreset('meshtastic-mediumfast', 'Meshtastic MediumFast (250 kHz, SF9)', 906.875, 250, 9, 5),
  RfPreset('meshtastic-shortfast', 'Meshtastic ShortFast (250 kHz, SF7)', 906.875, 250, 7, 5),
];

const List<double> rfBandwidths = [62.5, 125, 250, 500];

const List<(double, String)> rfKFactors = [
  (0.67, '0.67, sub-refraction (fog, cold ground)'),
  (1, '1, no bending'),
  (1.33, '4/3, standard atmosphere'),
  (2, '2, warm humid evening'),
  (4, '4, strong ducting'),
];

class RadioSettings {
  final String preset;
  final double freqMHz, bwKHz;
  final int sf, cr;

  /// Receiver noise figure, dB (SX1262 boards about 6).
  final double noiseFigureDb;

  /// Margin a link must have above sensitivity to count as clear (fading, bodies, weather), dB.
  final double fadeMarginDb;

  /// Earth-curve k-factor for terrain clearance (server side; changing it asks the server again).
  final double kFactor;

  /// Trees and buildings around ends at or under 3 m (server side).
  final bool clutter;

  /// Extra signal for tropospheric lift tonight, dB (0 = normal air).
  final double liftDb;

  /// Count marginal links as usable when the network analysis builds routes.
  final bool marginalCounts;

  const RadioSettings({
    this.preset = 'meshcore-us',
    this.freqMHz = 910.525,
    this.bwKHz = 62.5,
    this.sf = 7,
    this.cr = 5,
    this.noiseFigureDb = 6,
    this.fadeMarginDb = 10,
    this.kFactor = 1.33,
    this.clutter = true,
    this.liftDb = 0,
    this.marginalCounts = false,
  });

  RadioSettings copyWith({String? preset, double? freqMHz, double? bwKHz, int? sf, int? cr, double? noiseFigureDb, double? fadeMarginDb, double? kFactor, bool? clutter, double? liftDb, bool? marginalCounts}) =>
      RadioSettings(
        preset: preset ?? this.preset,
        freqMHz: freqMHz ?? this.freqMHz,
        bwKHz: bwKHz ?? this.bwKHz,
        sf: sf ?? this.sf,
        cr: cr ?? this.cr,
        noiseFigureDb: noiseFigureDb ?? this.noiseFigureDb,
        fadeMarginDb: fadeMarginDb ?? this.fadeMarginDb,
        kFactor: kFactor ?? this.kFactor,
        clutter: clutter ?? this.clutter,
        liftDb: liftDb ?? this.liftDb,
        marginalCounts: marginalCounts ?? this.marginalCounts,
      );

  /// A region's own preset as the starting point (each region starts on its own settings, never Columbus's).
  RadioSettings withPreset(RfPreset p) => copyWith(preset: p.id, freqMHz: p.freqMHz, bwKHz: p.bwKHz, sf: p.sf, cr: p.cr);

  Map<String, dynamic> toJson() => {
        'preset': preset,
        'freqMHz': freqMHz,
        'bwKHz': bwKHz,
        'sf': sf,
        'cr': cr,
        'noiseFigureDb': noiseFigureDb,
        'fadeMarginDb': fadeMarginDb,
        'kFactor': kFactor,
        'clutter': clutter,
        'liftDb': liftDb,
        'marginalCounts': marginalCounts,
      };

  static RadioSettings fromJson(Object? j, {RadioSettings fallback = defaultRadio}) {
    if (j is! Map) return fallback;
    double d(String k, double v) => j[k] is num ? (j[k] as num).toDouble() : v;
    int i(String k, int v) => j[k] is num ? (j[k] as num).round() : v;
    bool b(String k, bool v) => j[k] is bool ? j[k] as bool : v;
    return RadioSettings(
      preset: j['preset'] is String ? j['preset'] as String : fallback.preset,
      freqMHz: d('freqMHz', fallback.freqMHz),
      bwKHz: d('bwKHz', fallback.bwKHz),
      sf: i('sf', fallback.sf),
      cr: i('cr', fallback.cr),
      noiseFigureDb: d('noiseFigureDb', fallback.noiseFigureDb),
      fadeMarginDb: d('fadeMarginDb', fallback.fadeMarginDb),
      kFactor: d('kFactor', fallback.kFactor),
      clutter: b('clutter', fallback.clutter),
      liftDb: d('liftDb', fallback.liftDb),
      marginalCounts: b('marginalCounts', fallback.marginalCounts),
    );
  }

  @override
  bool operator ==(Object other) => other is RadioSettings && _same(toJson(), other.toJson());
  @override
  int get hashCode => Object.hashAll(toJson().values);
}

bool _same(Map a, Map b) => a.length == b.length && a.keys.every((k) => a[k] == b[k]);

const RadioSettings defaultRadio = RadioSettings();

/// The preset whose numbers these are (matched on frequency, bandwidth and SF), or null for a custom setting.
RfPreset? presetMatching(double freqMHz, double bwKHz, int sf) {
  for (final p in rfPresets) {
    if ((p.freqMHz - freqMHz).abs() < 0.0005 && (p.bwKHz - bwKHz).abs() < 0.05 && p.sf == sf) return p;
  }
  return null;
}

/// Thermal noise over the bandwidth plus the receiver's noise figure, dBm.
double noiseFloorDbm(double bwHz, double nfDb) => -174 + 10 * math.log(bwHz) / math.ln10 + nfDb;
double noiseDbm(RadioSettings r) => noiseFloorDbm(r.bwKHz * 1000, r.noiseFigureDb);

/// LoRa sensitivity: thermal noise over the bandwidth + noise figure + the spreading factor's demodulation floor.
double sensitivityOf(RadioSettings r) => noiseDbm(r) + snrFloorForSf(r.sf);

/// LoRa time on air for one packet (Semtech AN1200.13), ms. Default payload: a MeshCore text message of about 40 bytes.
/// Default preamble: MeshCore's for the spreading factor (32 symbols up to SF8, 16 above).
double airtimeMs(RadioSettings r, {int payload = 40, int? preamble}) {
  final tSym = math.pow(2, r.sf) / (r.bwKHz * 1000) * 1000;
  final de = tSym > 16 ? 1 : 0;
  final n = 8 + math.max(((8 * payload - 4 * r.sf + 28 + 16) / (4 * (r.sf - 2 * de))).ceil() * r.cr, 0);
  return ((preamble ?? meshcorePreamble(r.sf)) + 4.25) * tSym + n * tSym;
}

// ---------------------------------------------------------------- hardware (one per station)

class Hardware {
  final double txDbm, gainDbi, cableDb;
  const Hardware({required this.txDbm, required this.gainDbi, required this.cableDb});

  Map<String, dynamic> toJson() => {'txDbm': txDbm, 'gainDbi': gainDbi, 'cableDb': cableDb};
  static Hardware? tryParse(Object? j) {
    if (j is! Map || j['txDbm'] is! num || j['gainDbi'] is! num || j['cableDb'] is! num) return null;
    return Hardware(txDbm: (j['txDbm'] as num).toDouble(), gainDbi: (j['gainDbi'] as num).toDouble(), cableDb: (j['cableDb'] as num).toDouble());
  }

  @override
  bool operator ==(Object other) => other is Hardware && other.txDbm == txDbm && other.gainDbi == gainDbi && other.cableDb == cableDb;
  @override
  int get hashCode => Object.hash(txDbm, gainDbi, cableDb);
}

class DeviceProfile extends Hardware {
  final String id, label, note;
  const DeviceProfile(this.id, this.label, this.note, {required super.txDbm, required super.gainDbi, required super.cableDb});
}

/// Board + antenna + feed line, as people actually mount them. Powers are conducted output; cable includes connectors.
const List<DeviceProfile> rfDevices = [
  DeviceProfile('custom', 'Custom', 'Your own numbers', txDbm: 22, gainDbi: 3, cableDb: 0),
  DeviceProfile('heltec-stock', 'Heltec V3 / V4, stock antenna', '22 dBm, small spring antenna (about 0 dBi real gain)', txDbm: 22, gainDbi: 0, cableDb: 0),
  DeviceProfile('rak-stock', 'RAK4631, stock antenna', '22 dBm, 2 dBi blade', txDbm: 22, gainDbi: 2, cableDb: 0),
  DeviceProfile('t1000e', 'Seeed T1000-E card', '21 dBm, internal antenna', txDbm: 21, gainDbi: -2, cableDb: 0),
  DeviceProfile('tdeck', 'T-Deck / T-Echo handheld', '22 dBm, stock whip held in hand', txDbm: 22, gainDbi: 0, cableDb: 1),
  DeviceProfile('roof-58', 'Repeater, 5.8 dBi fiberglass + 10 ft LMR-240', '22 dBm, short run', txDbm: 22, gainDbi: 5.8, cableDb: 1.2),
  DeviceProfile('mast-58-lmr400', 'Repeater, 5.8 dBi + 30 ft LMR-400', '22 dBm on a mast, low-loss coax', txDbm: 22, gainDbi: 5.8, cableDb: 1.6),
  DeviceProfile('mast-8', 'Repeater, 8 dBi omni + 30 ft LMR-400', '22 dBm, tall omni (flatter pattern)', txDbm: 22, gainDbi: 8, cableDb: 1.6),
  DeviceProfile('station-g2', 'Station G2 + 5.8 dBi', '30 dBm PA, US maximum into 6 dBi', txDbm: 30, gainDbi: 5.8, cableDb: 1.2),
  DeviceProfile('yagi', 'Point-to-point Yagi, 11 dBi', '22 dBm, aimed link (pattern not modelled off-axis)', txDbm: 22, gainDbi: 11, cableDb: 1.2),
  DeviceProfile('rg58-long', 'Repeater, 5.8 dBi + 50 ft RG-58', 'The common mistake: thin coax loses about 8 dB', txDbm: 22, gainDbi: 5.8, cableDb: 8),
];

DeviceProfile? deviceOf(String? id) {
  for (final d in rfDevices) {
    if (d.id == id) return d;
  }
  return null;
}

const Hardware typicalHardware = Hardware(txDbm: 22, gainDbi: 3, cableDb: 0);

// ---------------------------------------------------------------- the budget of one line

/// The server's loss split for a pair (plan-mesh `loss`, plan-link `lab`).
class PathLoss {
  final double totalDb, fsplDb, diffractionDb, clutterDb, offsetDb;

  /// `repeater`: the lab fitted an end from drives; `typical`: the global offset.
  final String basis;
  final int fitEchoes;

  /// Which end was fitted: 'a', 'b' or null.
  final String? fitEnd;

  const PathLoss({required this.totalDb, required this.fsplDb, required this.diffractionDb, required this.clutterDb, required this.offsetDb, required this.basis, this.fitEchoes = 0, this.fitEnd});

  static PathLoss? tryParse(Object? j) {
    if (j is! Map) return null;
    double? n(String k) => j[k] is num ? (j[k] as num).toDouble() : null;
    final total = n('totalDb'), fspl = n('fsplDb'), diff = n('diffractionDb'), clutter = n('clutterDb'), offset = n('offsetDb');
    if (total == null || fspl == null || diff == null || clutter == null || offset == null) return null;
    final end = j['fitEnd'];
    return PathLoss(
      totalDb: total,
      fsplDb: fspl,
      diffractionDb: diff,
      clutterDb: clutter,
      offsetDb: offset,
      basis: j['basis'] == 'repeater' ? 'repeater' : 'typical',
      fitEchoes: j['fitEchoes'] is num ? (j['fitEchoes'] as num).round() : 0,
      fitEnd: end == 'a' || end == 'b' ? end as String : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'totalDb': totalDb,
        'fsplDb': fsplDb,
        'diffractionDb': diffractionDb,
        'clutterDb': clutterDb,
        'offsetDb': offsetDb,
        'basis': basis,
        'fitEchoes': fitEchoes,
        'fitEnd': fitEnd,
      };
}

enum BudgetKind { gain, loss, sum, note }

class BudgetRow {
  final String label;
  final double db;
  final BudgetKind kind;
  final String? hint;
  const BudgetRow(this.label, this.db, this.kind, {this.hint});
}

class RfDirection {
  /// 'a' (A transmits to B) or 'b'.
  final String from;
  final double rssiDbm, marginDb;
  final List<BudgetRow> rows;
  const RfDirection(this.from, this.rssiDbm, this.marginDb, this.rows);
}

class Budget {
  final PlanVerdict verdict;
  final double marginDb, rssiDbm, snrDb, sensitivityDbm, noiseDbm;
  final RfDirection worst;
  final (RfDirection, RfDirection) both;
  const Budget({required this.verdict, required this.marginDb, required this.rssiDbm, required this.snrDb, required this.sensitivityDbm, required this.noiseDbm, required this.worst, required this.both});
}


double _jsRound1(double v) => (v * 10 + 0.5).floorToDouble() / 10 + 0.0;

PlanVerdict verdictFor(double marginDb, double fadeMarginDb) =>
    marginDb >= fadeMarginDb ? PlanVerdict.likely : (marginDb >= 0 ? PlanVerdict.marginal : PlanVerdict.unlikely);

/// [a], [b]: each end's hardware. [fitted]: which end the lab fitted from drives (null: none); a fitted end transmits as
/// measured. The weaker direction is the verdict (a mesh link must work both ways).
Budget budgetOf(PathLoss loss, Hardware a, Hardware b, RadioSettings radio, {String? fitted, bool useFitEnd = true}) {
  final fit = useFitEnd ? (fitted ?? loss.fitEnd) : fitted;
  final sens = sensitivityOf(radio), noise = noiseDbm(radio);
  final calib = loss.offsetDb - (typicalHardware.txDbm + 2 * typicalHardware.gainDbi);
  RfDirection one(String from) {
    final t = from == 'a' ? a : b, rx = from == 'a' ? b : a;
    final measuredTx = fit == from && loss.basis == 'repeater';
    final tx = measuredTx ? typicalHardware : t;
    final rows = <BudgetRow>[
      BudgetRow(measuredTx ? 'Transmitter power (measured on drives)' : 'Transmitter power', tx.txDbm, BudgetKind.gain),
      BudgetRow('Transmit antenna', tx.gainDbi, BudgetKind.gain),
      BudgetRow('Transmit cable and connectors', -tx.cableDb, BudgetKind.loss),
      BudgetRow('Free-space loss', -loss.fsplDb, BudgetKind.loss, hint: 'distance and frequency'),
      BudgetRow('Terrain (diffraction)', -loss.diffractionDb, BudgetKind.loss, hint: 'hills and earth curve between the ends'),
      BudgetRow('Trees and buildings', -loss.clutterDb, BudgetKind.loss, hint: 'around an end at or under 10 ft'),
      BudgetRow(loss.basis == 'repeater' ? 'Measured on drives (${loss.fitEchoes} echoes of this repeater)' : 'Real-world correction from drives', calib, BudgetKind.loss,
          hint: 'what MeshSonar drives heard against the textbook budget'),
      if (radio.liftDb != 0) BudgetRow('Tropo lift', radio.liftDb, BudgetKind.gain),
      BudgetRow('Receive antenna', rx.gainDbi, BudgetKind.gain),
      BudgetRow('Receive cable and connectors', -rx.cableDb, BudgetKind.loss),
    ];
    final rssi = rows.fold<double>(0, (s, r) => s + r.db);
    return RfDirection(from, _jsRound1(rssi), _jsRound1(rssi - sens), [for (final r in rows) BudgetRow(r.label, _jsRound1(r.db), r.kind, hint: r.hint)]);
  }

  final ab = one('a'), ba = one('b');
  final worst = ab.marginDb <= ba.marginDb ? ab : ba;
  return Budget(
    verdict: verdictFor(worst.marginDb, radio.fadeMarginDb),
    marginDb: worst.marginDb,
    rssiDbm: worst.rssiDbm,
    snrDb: _jsRound1(worst.rssiDbm - noise),
    sensitivityDbm: _jsRound1(sens),
    noiseDbm: _jsRound1(noise),
    worst: worst,
    both: (ab, ba),
  );
}

/// The most path loss (free space + terrain + clutter) a link between this hardware can take and still be clear, with
/// the drive correction.
double maxLossDb(Hardware a, Hardware b, RadioSettings radio, {double offsetDb = 19.5}) {
  final calib = offsetDb - (typicalHardware.txDbm + 2 * typicalHardware.gainDbi);
  return a.txDbm + a.gainDbi - a.cableDb + b.gainDbi - b.cableDb + calib + radio.liftDb - sensitivityOf(radio) - radio.fadeMarginDb;
}

// ---------------------------------------------------------------- the network

class RfEdge {
  final String a, b;
  final PlanVerdict verdict;
  final double marginDb;
  const RfEdge(this.a, this.b, this.verdict, this.marginDb);
}

class NetworkReport {
  final List<List<String>> groups;

  /// Stations whose loss splits the mesh (articulation points), and links whose loss does (bridges).
  final List<String> cutStations;
  final List<(String, String)> cutLinks;

  /// Most hops between two stations of the largest group, and the average number of usable neighbours.
  final int diameterHops;
  final double avgNeighbours;
  final Map<String, int> neighbours;
  const NetworkReport({required this.groups, required this.cutStations, required this.cutLinks, required this.diameterHops, required this.avgNeighbours, required this.neighbours});
}

bool _usable(RfEdge e, bool marginalCounts) => e.verdict == PlanVerdict.likely || (marginalCounts && e.verdict == PlanVerdict.marginal);

NetworkReport networkOf(List<String> ids, List<RfEdge> edges, bool marginalCounts) {
  final ok = edges.where((e) => _usable(e, marginalCounts));
  final adj = {for (final id in ids) id: <String>[]};
  for (final e in ok) {
    if (adj.containsKey(e.a) && adj.containsKey(e.b)) {
      adj[e.a]!.add(e.b);
      adj[e.b]!.add(e.a);
    }
  }
  // groups
  final seen = <String>{};
  final groups = <List<String>>[];
  for (final id in ids) {
    if (seen.contains(id)) continue;
    final g = <String>[];
    final q = Queue<String>()..add(id);
    seen.add(id);
    while (q.isNotEmpty) {
      final x = q.removeFirst();
      g.add(x);
      for (final y in adj[x]!) {
        if (seen.add(y)) q.add(y);
      }
    }
    groups.add(g);
  }
  // JS sort is stable, as is Dart's List.sort for this size? Not guaranteed: sort with the original order as tiebreak.
  final order = {for (var i = 0; i < groups.length; i++) groups[i]: i};
  groups.sort((x, y) => y.length != x.length ? y.length - x.length : order[x]! - order[y]!);
  // articulation points and bridges (Tarjan)
  final disc = <String, int>{}, low = <String, int>{};
  final cut = <String>{};
  final bridges = <(String, String)>[];
  var t = 0;
  void dfs(String u, String? parent) {
    disc[u] = t;
    low[u] = t;
    t++;
    var kids = 0;
    for (final v in adj[u]!) {
      if (!disc.containsKey(v)) {
        kids++;
        dfs(v, u);
        low[u] = math.min(low[u]!, low[v]!);
        if (parent != null && low[v]! >= disc[u]!) cut.add(u);
        if (low[v]! > disc[u]!) bridges.add((u, v));
      } else if (v != parent) {
        low[u] = math.min(low[u]!, disc[v]!);
      }
    }
    if (parent == null && kids > 1) cut.add(u);
  }

  for (final id in ids) {
    if (!disc.containsKey(id)) dfs(id, null);
  }
  // hops: BFS from every station of the largest group
  var diameter = 0;
  for (final s in groups.isEmpty ? const <String>[] : groups.first) {
    final d = {s: 0};
    final q = Queue<String>()..add(s);
    while (q.isNotEmpty) {
      final x = q.removeFirst();
      for (final y in adj[x]!) {
        if (!d.containsKey(y)) {
          d[y] = d[x]! + 1;
          q.add(y);
        }
      }
    }
    for (final v in d.values) {
      diameter = math.max(diameter, v);
    }
  }
  final neighbours = {for (final id in ids) id: adj[id]!.length};
  final avg = ids.isEmpty ? 0.0 : ids.fold<int>(0, (s, id) => s + adj[id]!.length) / ids.length;
  return NetworkReport(groups: groups, cutStations: cut.toList(), cutLinks: bridges, diameterHops: diameter, avgNeighbours: _jsRound1(avg), neighbours: neighbours);
}

/// Fewest hops from one station to another over usable links (null: not joined).
List<String>? routeOf(String from, String to, List<RfEdge> edges, bool marginalCounts) {
  final ok = edges.where((e) => _usable(e, marginalCounts)).toList();
  final prev = <String, String?>{from: null};
  final q = Queue<String>()..add(from);
  while (q.isNotEmpty) {
    final x = q.removeFirst();
    if (x == to) break;
    for (final e in ok) {
      final y = e.a == x ? e.b : (e.b == x ? e.a : null);
      if (y != null && !prev.containsKey(y)) {
        prev[y] = x;
        q.add(y);
      }
    }
  }
  if (!prev.containsKey(to)) return null;
  final path = <String>[];
  for (String? c = to; c != null; c = prev[c]) {
    path.insert(0, c);
  }
  return path;
}
