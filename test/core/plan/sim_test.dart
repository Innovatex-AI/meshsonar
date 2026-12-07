// lib/core/plan/sim.dart against the site's own src/lib/plan/sim.ts: test/fixtures/plan_native/sim-golden.json was written
// by running sim.ts (meshcore-insights c7b60f8) with node --experimental-strip-types. Re-generate it when sim.ts changes.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/plan/sim.dart';

void main() {
  final g = jsonDecode(File('test/fixtures/plan_native/sim-golden.json').readAsStringSync()) as Map<String, dynamic>;
  const margins = [-20.0, -8.0, -3.0, 0.0, 0.5, 4.0, 8.0, 12.0, 25.0];
  final edges = [
    for (final e in (g['edges'] as List).cast<Map<String, dynamic>>())
      SimEdge(e['a'] as String, e['b'] as String, (e['marginDb'] as num).toDouble(), heard: e['heard'] as bool, verdict: e['verdict'] as String),
  ];
  final ids = (g['ids'] as List).cast<String>();

  test('delivery chance: normal CDF of margin / 8 dB, a heard link at least 90%', () {
    for (var i = 0; i < margins.length; i++) {
      expect(normCdf(margins[i] / 8), closeTo((g['normCdf'] as List)[i] as num, 1e-12));
      final d = (g['delivery'] as List)[i] as List;
      expect(deliveryOf(margins[i]), closeTo(d[0] as num, 1e-12));
      expect(deliveryOf(margins[i], heard: true), closeTo(d[1] as num, 1e-12));
    }
  });

  test('best route: same path, chance and time as the site', () {
    for (final c in (g['routes'] as List).cast<Map<String, dynamic>>()) {
      final r = bestRoute(c['from'] as String, c['to'] as String, edges, 412.3, hopOk: const {'C': 0.8});
      final want = c['r'] as Map<String, dynamic>?;
      if (want == null) {
        expect(r, isNull, reason: '${c['from']} to ${c['to']}');
        continue;
      }
      expect(r!.path, want['path'], reason: '${c['from']} to ${c['to']}');
      expect(r.hops, want['hops']);
      expect(r.chance, closeTo(want['chance'] as num, 1e-12));
      expect(r.airMs, closeTo(want['airMs'] as num, 1e-9));
      expect(r.seconds, closeTo(want['seconds'] as num, 1e-12));
    }
  });

  test('flood: who hears it at which hop, when, from whom, and how many copies', () {
    void check(List<FloodStep> got, List want) {
      expect(got.length, want.length);
      for (var i = 0; i < got.length; i++) {
        final w = want[i] as Map<String, dynamic>;
        expect([got[i].id, got[i].hop, got[i].atMs, got[i].from, got[i].copies], [w['id'], w['hop'], (w['atMs'] as num).toDouble(), w['from'], w['copies']]);
      }
    }

    for (final f in (g['floods'] as List).cast<Map<String, dynamic>>()) {
      check(floodOf(f['from'] as String, edges, 250), f['steps'] as List);
    }
    final all = (g['floodsAll'] as List).first as Map<String, dynamic>;
    check(floodOf('A', edges, 250, usable: (e) => e.verdict != 'unlikely' || e.heard), all['steps'] as List);
  });

  test('what if one station is down: stranded stations and groups', () {
    for (final d in (g['down'] as List).cast<Map<String, dynamic>>()) {
      final r = whatIfDown(d['down'] as String, ids, edges);
      expect(r.stranded, d['stranded'], reason: 'down ${d['down']}');
      expect(r.groups, d['groups']);
    }
  });

  test('bearings, antenna tilt and compass words', () {
    for (final b in (g['bearings'] as List).cast<Map<String, dynamic>>()) {
      final i = (b['in'] as List).map((v) => (v as num).toDouble()).toList();
      expect(bearingOf(i[0], i[1], i[2], i[3]), closeTo(b['deg'] as num, 1e-9));
    }
    for (final t in (g['tilts'] as List).cast<Map<String, dynamic>>()) {
      final i = (t['in'] as List).map((v) => (v as num).toDouble()).toList();
      expect(elevationAngleDeg(i[0], i[1], i[2]), closeTo(t['deg'] as num, 1e-9));
    }
    for (final c in (g['compass'] as List).cast<Map<String, dynamic>>()) {
      expect(compass16((c['in'] as num).toDouble()), c['w']);
    }
  });

  test('line of sight words match the site: Clear, N% open, Blocked N% (never negative)', () {
    expect(clearWords(null), '–');
    expect(clearWords(100), 'Clear');
    expect(clearWords(60), 'Clear');
    expect(clearWords(59.6), '60% open');
    expect(clearWords(12.4), '12% open');
    expect(clearWords(0), '0% open');
    expect(clearWords(-7.5), 'Blocked 8%');
    expect(clearWords(-250), 'Blocked 99%');
    expect(chanceText(0.004), 'under 1%');
    expect(chanceText(0.874), '87%');
    expect(chanceText(0.994), '99%');
    expect(chanceText(0.999), 'over 99%');
  });
}
