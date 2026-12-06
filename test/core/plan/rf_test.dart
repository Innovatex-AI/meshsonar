// lib/core/plan/rf.dart against the website's src/lib/plan/rf.ts (site PR 457): the numbers in
// test/fixtures/plan_native/rf-golden.json were produced by running rf.ts itself, so the app and meshsonar.com/plan give
// the same budget, verdict, network report and airtime for the same controls.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/plan/rf.dart';
import 'package:meshsonar/core/plan_contract.dart' show PlanVerdict;

final Map<String, dynamic> _g = jsonDecode(File('test/fixtures/plan_native/rf-golden.json').readAsStringSync()) as Map<String, dynamic>;

Hardware _hw(Map j) => Hardware.tryParse(j)!;
RadioSettings _radio(Map j) => RadioSettings.fromJson(j);

void main() {
  test('budgetOf: every row, both directions, the verdict, as rf.ts (${(_g['budgets'] as List).length} cases)', () {
    for (final c in (_g['budgets'] as List).cast<Map>()) {
      final out = c['out'] as Map;
      final b = budgetOf(PathLoss.tryParse(c['loss'])!, _hw(c['a'] as Map), _hw(c['b'] as Map), _radio(c['radio'] as Map));
      final why = jsonEncode({'loss': c['loss'], 'a': c['a'], 'b': c['b']});
      expect(b.verdict.name, out['verdict'], reason: why);
      expect(b.marginDb, (out['marginDb'] as num).toDouble(), reason: why);
      expect(b.rssiDbm, (out['rssiDbm'] as num).toDouble(), reason: why);
      expect(b.snrDb, (out['snrDb'] as num).toDouble(), reason: why);
      expect(b.sensitivityDbm, (out['sensitivityDbm'] as num).toDouble(), reason: why);
      expect(b.noiseDbm, (out['noiseDbm'] as num).toDouble(), reason: why);
      expect(b.worst.from, (out['worst'] as Map)['from'], reason: why);
      final both = (out['both'] as List).cast<Map>();
      for (final (i, d) in [b.both.$1, b.both.$2].indexed) {
        expect(d.from, both[i]['from']);
        expect(d.rssiDbm, (both[i]['rssiDbm'] as num).toDouble(), reason: why);
        expect(d.marginDb, (both[i]['marginDb'] as num).toDouble(), reason: why);
        final rows = (both[i]['rows'] as List).cast<Map>();
        expect(d.rows.map((r) => r.label), rows.map((r) => r['label']), reason: why);
        expect(d.rows.map((r) => r.db), rows.map((r) => (r['db'] as num).toDouble()), reason: why);
        expect(d.rows.map((r) => r.kind.name), rows.map((r) => r['kind']), reason: why);
      }
    }
  });

  test('networkOf and routeOf: groups, cut stations and links, hops, neighbours, routes', () {
    final ids = (_g['ids'] as List).cast<String>();
    final edges = [
      for (final e in (_g['edges'] as List).cast<Map>())
        RfEdge(e['a'] as String, e['b'] as String, PlanVerdict.values.byName(e['verdict'] as String), (e['marginDb'] as num).toDouble())
    ];
    for (final n in (_g['nets'] as List).cast<Map>()) {
      final m = n['marginalCounts'] as bool;
      final out = n['out'] as Map;
      final r = networkOf(ids, edges, m);
      expect(r.groups, out['groups'], reason: 'marginalCounts $m');
      expect(r.cutStations.toSet(), (out['cutStations'] as List).toSet(), reason: 'marginalCounts $m');
      expect(r.cutLinks.map((l) => [l.$1, l.$2]).toList(), out['cutLinks'], reason: 'marginalCounts $m');
      expect(r.diameterHops, out['diameterHops']);
      expect(r.avgNeighbours, (out['avgNeighbours'] as num).toDouble());
      expect(r.neighbours, out['neighbours']);
      expect(routeOf('A', 'F', edges, m), n['route']);
      expect(routeOf('A', 'G', edges, m), n['routeG']);
    }
  });

  test('airtime and sensitivity of every preset, and the most loss a link can take', () {
    for (final a in (_g['air'] as List).cast<Map>()) {
      final p = rfPresets.firstWhere((p) => p.id == a['id']);
      final r = defaultRadio.withPreset(p);
      expect(airtimeMs(r), closeTo((a['ms'] as num).toDouble(), 1e-9), reason: p.id);
      expect(sensitivityOf(r), closeTo((a['sens'] as num).toDouble(), 1e-9), reason: p.id);
    }
    expect(maxLossDb(rfDevices[6], rfDevices[2], defaultRadio), closeTo((_g['maxLoss'] as num).toDouble(), 1e-9));
  });

  test('settings round-trip and presets match by their numbers', () {
    const r = RadioSettings(preset: 'meshcore-eu', freqMHz: 869.618, bwKHz: 62.5, sf: 8, cr: 8, kFactor: 2, clutter: false, liftDb: 3, marginalCounts: true);
    expect(RadioSettings.fromJson(jsonDecode(jsonEncode(r.toJson()))), r);
    expect(presetMatching(869.618, 62.5, 8)!.id, 'meshcore-eu');
    expect(presetMatching(910.525, 62.5, 9), isNull);
    expect(deviceOf('station-g2')!.txDbm, 30);
  });
}
