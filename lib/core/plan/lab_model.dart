// LoRa Lab propagation model v1 on the phone: a port of the site's runtime (meshcore-insights src/lib/predictor/lab-model.ts
// and lab-estimate.ts), which mirrors ~/MeshSonar/lora-lab/bin/terrain.py and clutter.py. Free-space loss, ITU-R P.526
// Deygout (depth 2) and Bullington diffraction over a terrain profile with a k-factor earth bulge, and trees and buildings
// at a low end. v1 loss = fspl + diffScale x (deygout + bullington) / 2 + clutter; rssi = offset - loss, with a per-repeater
// offset fitted to drive echoes (lab_params.g.dart). test/core/plan/lab_model_test.dart holds it to the lab's 60 golden
// paths (test/fixtures/plan_native/lab-golden.json) as the site's test does. Pure Dart.
import 'dart:convert';
import 'dart:math' as math;

import '../plan_contract.dart' show PlanLab, PlanPoint;
import 'lab_params.g.dart';

const String labModelVersion = 'v1-2026-12-06';
const double labEarthRadiusM = 6371e3;
const int labDeygoutDepth = 2;
const double labKDefault = 4 / 3;

double _log10(double x) => math.log(x) / math.ln10;
double _rad(double d) => d * math.pi / 180;

/// Great-circle distance in metres, as the lab computes it.
double labHaversineM(double lat1, double lon1, double lat2, double lon2) {
  final a = _rad(lat1), b = _rad(lon1), c = _rad(lat2), d = _rad(lon2);
  final s = math.pow(math.sin((c - a) / 2), 2) + math.cos(a) * math.cos(c) * math.pow(math.sin((d - b) / 2), 2);
  return 2 * labEarthRadiusM * math.asin(math.sqrt(s));
}

/// P.526 single knife-edge loss J(v), dB; zero at or below v = -0.78.
double knifeEdgeDb(double v) => v <= -0.78 ? 0 : 6.9 + 20 * _log10(math.sqrt(math.pow(v - 0.1, 2) + 1) + v - 0.1);

/// Deygout: the worst edge between [i0] and [i1], then the worst on each side of it, [depth] levels deep. [y] carries the
/// bulge and both antennas.
double deygoutDb(List<double> x, List<double> y, double lam, int i0, int i1, int depth) {
  if (depth == 0 || i1 - i0 < 2) return 0;
  final d = x[i1] - x[i0];
  var vm = double.negativeInfinity;
  var im = -1;
  for (var i = i0 + 1; i < i1; i++) {
    final d1 = x[i] - x[i0], d2 = x[i1] - x[i];
    final los = y[i0] + (y[i1] - y[i0]) * d1 / d;
    final v = (y[i] - los) * math.sqrt(2 * d / (lam * d1 * d2));
    if (v > vm) {
      vm = v;
      im = i;
    }
  }
  if (vm <= -0.78) return 0;
  return knifeEdgeDb(vm) + deygoutDb(x, y, lam, i0, im, depth - 1) + deygoutDb(x, y, lam, im, i1, depth - 1);
}

/// The profile with the earth bulge and both antennas added.
List<double> raisedProfile(List<double> x, List<double> z, double h1, double h2, [double k = labKDefault]) {
  final n = x.length, dTot = x[n - 1];
  final y = [for (var i = 0; i < n; i++) z[i] + x[i] * (dTot - x[i]) / (2 * k * labEarthRadiusM)];
  y[0] += h1;
  y[n - 1] += h2;
  return y;
}

/// P.526 Bullington: one equivalent knife edge.
double labBullingtonDb(List<double> x, List<double> y, double lam) {
  final n = x.length;
  if (n < 3) return 0;
  final dTot = x[n - 1], ts = y[0], rs = y[n - 1];
  var sTim = double.negativeInfinity;
  for (var i = 1; i < n - 1; i++) {
    sTim = math.max(sTim, (y[i] - ts) / x[i]);
  }
  final sTr = (rs - ts) / dTot;
  if (sTim < sTr) {
    var vm = double.negativeInfinity;
    for (var i = 1; i < n - 1; i++) {
      final xi = x[i];
      vm = math.max(vm, (y[i] - (ts * (dTot - xi) + rs * xi) / dTot) * math.sqrt(2 * dTot / (lam * xi * (dTot - xi))));
    }
    return knifeEdgeDb(vm);
  }
  var sRim = double.negativeInfinity;
  for (var i = 1; i < n - 1; i++) {
    sRim = math.max(sRim, (y[i] - rs) / (dTot - x[i]));
  }
  final dbp = math.min(math.max((rs - ts + sRim * dTot) / (sTim + sRim), 1.0), dTot - 1);
  final vb = (ts + sTim * dbp - (ts * (dTot - dbp) + rs * dbp) / dTot) * math.sqrt(2 * dTot / (lam * dbp * (dTot - dbp)));
  return knifeEdgeDb(vb);
}

typedef LabTerms = ({double fsplDb, double deygoutDb, double bullingtonDb});

/// Free space, Deygout and Bullington on one profile (terrain.path_terms).
LabTerms labTerms(List<double> x, List<double> z, double h1, double h2, double freqMHz, [double k = labKDefault]) {
  final n = x.length;
  if (n < 2 || z.length != n) throw ArgumentError('profile needs at least two points and one height per point');
  final y = raisedProfile(x, z, h1, h2, k);
  final lam = 299.792458 / freqMHz;
  final dTot = x[n - 1];
  return (
    fsplDb: 32.44 + 20 * _log10(math.max(dTot, 1) / 1000) + 20 * _log10(freqMHz),
    deygoutDb: deygoutDb(x, y, lam, 0, n - 1, labDeygoutDepth),
    bullingtonDb: labBullingtonDb(x, y, lam),
  );
}

// ---------------------------------------------------------------- clutter (trees and buildings at the low end)
const double _clutterNearM = 300, _clutterFarM = 3000, _lowEndM = 3;
const int _tree = 10, _built = 50;

typedef ClutterFractions = ({double treeNear, double builtNear, double treeFar, double builtFar});

/// The low end: the one at or under 3 m. A repeater's own clutter is in its offset.
String? labLowEnd(double h1, double h2) {
  final a = h1 <= _lowEndM, b = h2 <= _lowEndM;
  return a && (!b || h1 <= h2) ? 'a' : (b ? 'b' : null);
}

/// Tree and built fractions in the near (0-300 m) and far (300-3,000 m) zones, from the low end. [classes] run A to B.
ClutterFractions clutterFractions(List<int> classes, double distanceM, String from) {
  final n = classes.length;
  var nn = 0, nt = 0, nb = 0, fn = 0, ft = 0, fb = 0;
  for (var i = 0; i < n; i++) {
    final x = n == 1 ? 0.0 : i / (n - 1) * distanceM;
    final d = from == 'a' ? x : distanceM - x;
    if (d <= _clutterNearM) {
      nn++;
      if (classes[i] == _tree) nt++;
      if (classes[i] == _built) nb++;
    } else if (d <= _clutterFarM) {
      fn++;
      if (classes[i] == _tree) ft++;
      if (classes[i] == _built) fb++;
    }
  }
  double f(int k, int m) => m == 0 ? 0 : k / m;
  return (treeNear: f(nt, nn), builtNear: f(nb, nn), treeFar: f(ft, fn), builtFar: f(fb, fn));
}

double lossV1(LabTerms t, double diffScale, double clutter) => t.fsplDb + diffScale * (t.deygoutDb + t.bullingtonDb) / 2 + clutter;

// ---------------------------------------------------------------- the fitted parameters and the estimate
class LabParams {
  final String version;
  final double globalOffsetDb, diffScale, freqMHz, testStdDb;
  final ClutterFractions dbPerFraction;
  final List<({double lat, double lon, double offsetDb, int n})> repeaters;
  const LabParams({
    required this.version,
    required this.globalOffsetDb,
    required this.diffScale,
    required this.freqMHz,
    required this.testStdDb,
    required this.dbPerFraction,
    required this.repeaters,
  });

  static LabParams parse(Map<String, dynamic> j) {
    final c = j['db_per_fraction'] as Map<String, dynamic>;
    double n(Object? v) => (v as num).toDouble();
    return LabParams(
      version: j['model_version'] as String,
      globalOffsetDb: n(j['global_offset_db']),
      diffScale: n(j['diff_scale']),
      freqMHz: n(j['freq_mhz']),
      testStdDb: n(j['test_std_db']),
      dbPerFraction: (treeNear: n(c['tree_near']), builtNear: n(c['built_near']), treeFar: n(c['tree_far']), builtFar: n(c['built_far'])),
      repeaters: [
        for (final e in (j['per_repeater'] as Map<String, dynamic>).entries)
          (
            lat: double.parse(e.key.split(',')[0]),
            lon: double.parse(e.key.split(',')[1]),
            offsetDb: n((e.value as Map)['offset_db']),
            n: ((e.value as Map)['n'] as num).round(),
          ),
      ],
    );
  }

  static final LabParams bundled = parse(jsonDecode(labParamsJson) as Map<String, dynamic>);

  /// The fitted repeater within 100 m of [p], nearest first; null when none.
  ({double offsetDb, int n})? fitAt(PlanPoint p) {
    ({double offsetDb, int n})? best;
    var bestD = double.infinity;
    for (final r in repeaters) {
      if ((r.lat - p.lat).abs() > 0.01 || (r.lon - p.lon).abs() > 0.01) continue;
      final d = labHaversineM(p.lat, p.lon, r.lat, r.lon);
      if (d <= 100 && d < bestD) {
        bestD = d;
        best = (offsetDb: r.offsetDb, n: r.n);
      }
    }
    return best;
  }

  double clutterDb(ClutterFractions f) =>
      dbPerFraction.treeNear * f.treeNear + dbPerFraction.builtNear * f.builtNear + dbPerFraction.treeFar * f.treeFar + dbPerFraction.builtFar * f.builtFar;
}

/// Median low-end clutter of the lab's golden car paths (v1), used until the phone reads land cover itself.
const double typicalLowEndClutterDb = 11.1;

double _r1(double v) => (v * 10 + 0.5).floorToDouble() / 10; // JavaScript Math.round, as the site rounds

/// The drive-calibrated estimate for a link, as the site's `labEstimate`: [elev] are ground heights evenly spaced from A to
/// B, heights in metres above ground. Null for an unusable profile.
PlanLab? labEstimate(PlanPoint a, PlanPoint b, double haM, double hbM, List<double> elev, double freqMHz, double? sensitivityDbm,
    {List<int>? classes, LabParams? params}) {
  if (elev.length < 2 || elev.any((e) => !e.isFinite)) return null;
  final p = params ?? LabParams.bundled;
  final dTot = labHaversineM(a.lat, a.lon, b.lat, b.lon);
  final x = [for (var i = 0; i < elev.length; i++) i / (elev.length - 1) * dTot];
  final terms = labTerms(x, elev, haM, hbM, freqMHz);
  final low = labLowEnd(haM, hbM);
  final (double, String) clutter = low == null
      ? (0, 'none')
      : classes != null && classes.length >= 3
          ? (p.clutterDb(clutterFractions(classes, dTot, low)), 'landcover')
          : (typicalLowEndClutterDb, 'typical');
  final loss = lossV1(terms, p.diffScale, clutter.$1);
  final fa = p.fitAt(a), fb = p.fitAt(b);
  final String? end = fa != null && (fb == null || fa.n >= fb.n) ? 'a' : (fb != null ? 'b' : null);
  final fit = end == 'a' ? fa : (end == 'b' ? fb : null);
  final rssi = (fit?.offsetDb ?? p.globalOffsetDb) - loss;
  return PlanLab(
    version: p.version,
    lossDb: _r1(loss),
    rssiDbm: _r1(rssi),
    spreadDb: p.testStdDb,
    basis: fit == null ? 'typical' : 'repeater',
    end: end,
    echoes: fit?.n ?? 0,
    clutterDb: _r1(clutter.$1),
    clutterBasis: clutter.$2,
    marginDb: sensitivityDbm == null ? null : _r1(rssi - sensitivityDbm),
  );
}
