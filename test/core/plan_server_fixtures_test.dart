// The app parses the server's real plan-link / plan-verify answers (fixtures copied from meshcore-insights src/test/fixtures/plan).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/plan/link_model.dart' show labVerdictMargin;
import 'package:meshsonar/core/plan/plan_api.dart' show planLinkResultJson, planSuggestResultJson;

Map<String, dynamic> _f(String n) => jsonDecode(File('test/fixtures/plan_server/$n').readAsStringSync()) as Map<String, dynamic>;

void main() {
  for (final n in ['plan-link.estimate', 'plan-link.measured']) {
    test('$n response parses', () {
      final r = PlanLinkResult.parse(_f('$n.response.json'));
      expect(r.profile.distanceKm.length, greaterThan(1));
      expect(r.verdict, isNotNull);
      expect(r.provenance.model, isNotEmpty);
    });
  }
  test('measured link carries measured evidence', () {
    expect(PlanLinkResult.parse(_f('plan-link.measured.response.json')).measured, isNotNull);
  });
  test('lab (drive-calibrated estimate): parsed, and worded as meshsonar.com/plan words it', () {
    final est = PlanLinkResult.parse(_f('plan-link.estimate.response.json')).lab!;
    expect(est.version, startsWith('v1'));
    expect(est.clutterBasis, 'typical');
    expect(est.sentence,
        'Heard at about -115 dBm (give or take 13 dB), 15 dB above what the radio can decode, from the typical repeater in our drive data. '
        'It allows for typical trees and buildings around the low end.');
    final meas = PlanLinkResult.parse(_f('plan-link.measured.response.json')).lab!;
    expect(meas.clutterBasis, 'none');
    expect(meas.sentence, endsWith('from the typical repeater in our drive data.'));
    const fitted = PlanLab(version: 'v1', lossDb: 120, rssiDbm: -100.4, spreadDb: 13.2, basis: 'repeater', end: 'b', echoes: 1, marginDb: -3.6, clutterBasis: 'landcover', clutterDb: 7.4);
    expect(fitted.sentence,
        'Heard at about -100 dBm (give or take 13 dB), 4 dB below what the radio can decode, from 1 drive answer heard from B, which folds in its real power, antenna and height. '
        'Trees and buildings around the low end cost about 7 dB.');
    expect(PlanLab.tryParse(null), isNull);
    expect(PlanLab.tryParse({'version': 'x'}), isNull);
  });

  test('route: absent in the fixtures, worded as the website words it when present', () {
    expect(PlanLinkResult.parse(_f('plan-link.measured.response.json')).route, isNull);
    final r = PlanRoute.tryParse({
      'hops': 3,
      'path': [
        {'key': 'aa', 'name': 'A', 'lat': 40.0, 'lon': -83.0},
        {'name': 'X'},
        {'name': 'Y'},
        {'key': 'bb', 'name': 'B'},
      ],
      'weakestSnr': -8.2,
    })!;
    expect(r.sentence, 'The mesh already connects them. Not heard directly, but packets get there in 3 hops: A → X → Y → B (weakest hop −8 dB SNR).');
    expect(PlanRoute.tryParse({'hops': 2, 'path': []}), isNull);
  });

  test('plan-suggest critical and plan (additive): parsed, cached round trip, absent on older answers', () {
    final j = {
      'pool': 40,
      'sites': <Object>[],
      'critical': [
        {'key': 'abcdef0123', 'name': 'Hilltop', 'stranded': 4, 'lat': 40.0, 'lon': -83.0},
        {'key': 'ffff', 'name': 'NoPos', 'stranded': 1, 'lat': null, 'lon': null},
      ],
      'plan': {
        'k': 2,
        'sites': [
          {'id': 's1', 'addsKm2': 30.5, 'addsPeople': 1200, 'via': 'Hilltop'},
          {'id': 's2', 'addsKm2': 12.0, 'addsPeople': null, 'via': null},
        ],
        'newAreaKm2': 40.1,
        'newPeople': null,
        'overlapKm2': 2.4,
        'joined': true,
      },
    };
    final r = PlanSuggestResult.parse(j);
    expect(r.critical.map((c) => c.stranded), [4, 1]);
    expect(r.critical.first.backupBox!.south, closeTo(39.85, 1e-9));
    expect(r.critical.first.backupBox!.east, closeTo(-82.8, 1e-9));
    expect(r.critical.last.backupBox, isNull);
    expect(r.plan!.k, 2);
    expect(r.plan!.sites.first.via, 'Hilltop');
    expect(r.plan!.joined, isTrue);
    final again = PlanSuggestResult.parse(planSuggestResultJson(r));
    expect(again.critical.length, 2);
    expect(again.plan!.newAreaKm2, 40.1);
    final old = PlanSuggestResult.parse({'sites': <Object>[]});
    expect(old.critical, isEmpty);
    expect(old.plan, isNull);
  });

  test('verdict basis (site PR #447): drive-model verdicts carry the older profile margin; labVerdictMargin is the site labVerdict', () {
    final r = PlanLinkResult.parse(_f('plan-link.estimate.response.json'));
    expect(r.fromDriveModel, isTrue);
    expect(r.profileMarginDb, isNotNull);
    // A typical-basis estimate at the default power and gains: lab margin minus the fade margin.
    expect(labVerdictMargin(PlanDirection.both, r.lab), r.marginDb);
    const lab = PlanLab(version: 'v1', lossDb: 130, rssiDbm: -110, spreadDb: 13, basis: 'typical', marginDb: 15);
    expect(labVerdictMargin(PlanDirection.down, lab, aTxDbm: 30), 13.0);
    expect(labVerdictMargin(PlanDirection.both, lab, aTxDbm: 30), 5.0);
    const fitted = PlanLab(version: 'v1', lossDb: 130, rssiDbm: -110, spreadDb: 13, basis: 'repeater', end: 'a', marginDb: 15);
    expect(labVerdictMargin(PlanDirection.down, fitted, aTxDbm: 30), 5.0);
    expect(labVerdictMargin(PlanDirection.both, const PlanLab(version: 'v1', lossDb: 1, rssiDbm: 1, spreadDb: 1)), isNull);
  });

  test('plan-link lab and route survive the stored copy', () {
    final r = PlanLinkResult.parse(_f('plan-link.estimate.response.json'));
    final again = PlanLinkResult.parse(planLinkResultJson(r));
    expect(again.lab!.rssiDbm, r.lab!.rssiDbm);
    expect(again.lab!.clutterBasis, r.lab!.clutterBasis);
  });

  test('plan-verify single site response parses', () {
    final r = PlanVerifyResult.parse(_f('plan-verify.site.response.json'));
    expect(r.provenance.model, isNotEmpty);
  });
  test('plan-verify sites form is a results list of parseable site answers', () {
    final j = _f('plan-verify.sites.response.json');
    final list = j['results'] as List;
    expect(list, isNotEmpty);
    for (final e in list) {
      PlanVerifyResult.parse((e as Map).cast<String, dynamic>());
    }
  });

  // ---- Planner round 6 (meshcore-insights PR #571): heights on plan-link, progress on plan-suggest, plan-reach.
  test('plan-link heights (round 6): both ends swept 5-100 ft, sorted, survive the stored copy', () {
    final est = PlanLinkResult.parse(_f('plan-link.estimate.response.json'));
    final a = est.heights!.a!;
    expect(a.rows.map((r) => r.ft), [5, 10, 15, 20, 25, 30, 40, 50, 60, 80, 100]);
    expect(a.clearAtFt, 5);
    expect(a.workableAtFt, 5);
    expect(est.heights!.b, isNotNull);
    final meas = PlanLinkResult.parse(_f('plan-link.measured.response.json')).heights!;
    expect(meas.a!.clearAtFt, 10);
    expect(meas.a!.workableAtFt, 5);
    final again = PlanLinkResult.parse(planLinkResultJson(est)).heights!;
    expect(again.a!.rows.length, 11);
    expect(again.a!.rows.first.marginDb, a.rows.first.marginDb);
    expect(again.b!.clearAtFt, est.heights!.b!.clearAtFt);
  });

  test('plan-link heights: absent or unreadable on older servers is null, never a failure', () {
    final j = _f('plan-link.estimate.response.json')..remove('heights');
    expect(PlanLinkResult.parse(j).heights, isNull);
    expect(PlanLinkResult.parse({...j, 'heights': {'a': null, 'b': null}}).heights, isNull);
    expect(PlanLinkResult.parse({...j, 'heights': 'x'}).heights, isNull);
    final one = PlanLinkResult.parse({
      ...j,
      'heights': {
        'a': {
          'rows': [
            {'ft': 10, 'marginDb': -3, 'verdict': 'marginal'},
            {'ft': 5, 'marginDb': -12.5, 'verdict': 'unlikely'},
            {'ft': 15, 'verdict': 'likely'},
          ],
          'clearAtFt': null,
          'workableAtFt': 10,
        },
        'b': null,
      },
    }).heights!;
    expect(one.a!.rows.map((r) => r.ft), [5, 10]);
    expect(one.a!.clearAtFt, isNull);
    expect(one.b, isNull);
  });

  test('plan-suggest progress (round 6): read while preparing, kept in the stored copy, null on older answers', () {
    final r = PlanSuggestResult.parse(_f('plan-suggest.preparing.json'));
    expect(r.preparing, isTrue);
    expect(r.progress!.status, 'queued');
    expect(r.progress!.step, 0);
    expect(r.progress!.steps, 6);
    expect(r.progress!.label, 'waiting its turn');
    expect(PlanSuggestResult.parse(planSuggestResultJson(r)).progress!.label, 'waiting its turn');
    expect(PlanSuggestResult.parse({'sites': <Object>[], 'preparing': true}).progress, isNull);
  });

  test('plan-reach: rows best first, summary, nearby and heights; survives the stored copy', () {
    final r = PlanReachResult.parse(_f('plan-reach.response.json'));
    expect(r.at, const PlanPoint(39.9601, -83.0055));
    expect(r.heightM, 4.6);
    expect(r.reach.map((x) => x.verdict), [PlanVerdict.likely, PlanVerdict.marginal, PlanVerdict.unlikely]);
    expect(r.reach.first.name, 'Hilltop Water Tower');
    expect(r.reach.first.heardNearby, isTrue);
    expect(r.reach.first.nearby!.pings, 14);
    expect(r.reach.first.nearby!.lastAt, DateTime.utc(2026, 12, 9, 18, 22, 4));
    expect(r.reach.first.los, isTrue);
    expect(r.reach[1].nearby, isNull);
    expect(r.reach[2].heardNearby, isFalse);
    expect(r.reach[2].rssiDbm, isNull);
    expect(r.reach.first.heights!.rows.length, 11);
    expect(r.summary.clear, 1);
    expect(r.summary.blocked, 1);
    expect(r.summary.clearAtFt, 5);
    expect(r.summary.headline, startsWith('Yes. From 15 ft'));
    expect(r.pending, isEmpty);
    expect(r.tested, 3);
    expect(r.repeaterHeightM, closeTo(9.144, 1e-9));
    expect(r.model, startsWith('LoRa Lab'));
    final again = PlanReachResult.parse(r.toJson());
    expect(again.reach.length, 3);
    expect(again.reach.first.nearby!.bestSnr, 6.5);
    expect(again.reach[1].heights!.clearAtFt, r.reach[1].heights!.clearAtFt);
    expect(again.summary.headline, r.summary.headline);
    expect(again.model, r.model);
    expect(PlanReachResult.parse(_f('plan-reach.pending.response.json')).pending, hasLength(2));
  });

  test('plan-reach: missing fields take defaults, rows without key or verdict are left out, no at/reach is unreadable', () {
    final r = PlanReachResult.parse({
      'at': {'lat': 40.0, 'lon': -83.0},
      'reach': [
        {'key': 'abc', 'lat': 40.1, 'lon': -83.1, 'verdict': 'marginal'},
        {'lat': 40.1, 'lon': -83.1, 'verdict': 'likely'},
        {'key': 'def', 'lat': 40.1, 'lon': -83.1, 'verdict': 'maybe'},
      ],
    });
    expect(r.reach.single.key, 'abc');
    expect(r.summary.marginal, 1);
    expect(r.summary.headline, '');
    expect(r.heightM, 1.5);
    expect(() => PlanReachResult.parse({'reach': <Object>[]}), throwsFormatException);
    expect(() => PlanReachResult.parse({'at': {'lat': 1, 'lon': 2}}), throwsFormatException);
  });

  test('plan-reach request: the place rounded to about 10 m, the height clamped to what the server takes', () {
    const q = PlanReachRequest(at: PlanPoint(39.960123456, -83.005549), heightM: 15 * 0.3048);
    expect(q.toJson(), {'lat': 39.9601, 'lon': -83.0055, 'heightM': 4.6});
    expect(const PlanReachRequest(at: PlanPoint(1, 2), heightM: 400).toJson()['heightM'], 100.0);
    expect(const PlanReachRequest(at: PlanPoint(1, 2), heightM: 0).toJson()['heightM'], 0.5);
    final full = const PlanReachRequest(at: PlanPoint(1, 2), radio: PlanRadio.usDefault, txDbm: 22, gainDbi: 3).toJson();
    expect(full['radio'], PlanRadio.usDefault.toJson());
    expect(full.containsKey('kFactor'), isFalse);
    expect(full.keys, isNot(contains('name')));
  });
}
