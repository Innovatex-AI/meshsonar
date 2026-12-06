// The phone's copy of the LoRa Lab model v1 against the lab's golden paths (copied from meshcore-insights
// src/lib/predictor/lab-golden.json), with the same tolerances as the site's lab-model.test.ts and lab-estimate.test.ts.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/plan/lab_model.dart';
import 'package:meshsonar/core/plan_contract.dart';

List<double> _d(Object? v) => [for (final e in v as List) (e as num).toDouble()];

void main() {
  final paths = (jsonDecode(File('test/fixtures/plan_native/lab-golden.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
  final p = LabParams.bundled;

  test('bundled params are model v1 and the golden set is the lab\'s', () {
    expect(p.version, labModelVersion);
    expect(paths.length, greaterThanOrEqualTo(50));
    expect(p.repeaters, isNotEmpty);
  });

  test('every term and the total match every golden path', () {
    var worst = 0.0;
    for (var i = 0; i < paths.length; i++) {
      final g = paths[i];
      final x = _d(g['profile_x_m']), z = _d(g['profile_z_m']);
      final h1 = (g['h1'] as num).toDouble(), h2 = (g['h2'] as num).toDouble();
      final t = labTerms(x, z, h1, h2, p.freqMHz, (g['k'] as num).toDouble());
      expect((t.fsplDb - (g['fspl_db'] as num)).abs(), lessThan(0.01), reason: 'path $i free space');
      expect((t.deygoutDb - (g['deygout_db'] as num)).abs(), lessThan(0.05), reason: 'path $i Deygout');
      expect((t.bullingtonDb - (g['bullington_db'] as num)).abs(), lessThan(0.05), reason: 'path $i Bullington');
      final low = labLowEnd(h1, h2);
      final classes = [for (final c in g['classes_20m'] as List) (c as num).round()];
      final c = low == null ? 0.0 : p.clutterDb(clutterFractions(classes, x.last, low));
      expect((c - (g['clutter_db'] as num)).abs(), lessThan(0.05), reason: 'path $i clutter');
      final loss = lossV1(t, p.diffScale, c);
      worst = (loss - (g['loss_db'] as num)).abs() > worst ? (loss - (g['loss_db'] as num)).abs() : worst;
    }
    expect(worst, lessThan(0.1));
  });

  test('low end and knife edge', () {
    expect(labLowEnd(1.5, 10), 'a');
    expect(labLowEnd(10, 1.5), 'b');
    expect(labLowEnd(10, 10), isNull);
    expect(knifeEdgeDb(-1), 0);
    expect(knifeEdgeDb(0), closeTo(6.03, 0.05));
  });

  group('estimate (the site\'s lab-estimate.test.ts)', () {
    final top = (p.repeaters.toList()..sort((a, b) => b.n.compareTo(a.n))).first;
    final flat = List<double>.filled(50, 250);

    test('a fitted repeater within 100 m, not beyond', () {
      expect(p.fitAt(PlanPoint(top.lat + 0.0005, top.lon))?.n, top.n);
      expect(p.fitAt(PlanPoint(top.lat + 0.01, top.lon)), isNull);
    });

    test('uses the repeater\'s own offset when one end is fitted', () {
      final e = labEstimate(PlanPoint(top.lat - 0.02, top.lon), PlanPoint(top.lat, top.lon), 1.5, 10, flat, 915, -130)!;
      expect(e.basis, 'repeater');
      expect(e.end, 'b');
      expect(e.echoes, top.n);
      expect(e.spreadDb, p.testStdDb);
      expect(e.clutterBasis, 'typical');
      expect(e.clutterDb, typicalLowEndClutterDb);
      expect(e.rssiDbm, closeTo(top.offsetDb - e.lossDb, 0.5));
      expect(e.marginDb, closeTo(e.rssiDbm + 130, 0.5));
    });

    test('falls back to the typical repeater elsewhere', () {
      final e = labEstimate(const PlanPoint(10, 10), const PlanPoint(10.02, 10), 30, 30, flat, 915, null)!;
      expect(e.basis, 'typical');
      expect(e.end, isNull);
      expect(e.clutterBasis, 'none');
      expect(e.marginDb, isNull);
      expect(e.lossDb, inInclusiveRange(97, 100));
    });

    test('refuses a broken profile', () {
      expect(labEstimate(const PlanPoint(1, 1), const PlanPoint(1.01, 1), 2, 2, [1], 915, null), isNull);
      expect(labEstimate(const PlanPoint(1, 1), const PlanPoint(1.01, 1), 2, 2, [1, double.nan, 2], 915, null), isNull);
    });
  });
}
