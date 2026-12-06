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
        'Heard at about -100 dBm (give or take 13 dB), 4 dB below what the radio can decode, from 1 drive echo heard from B, which folds in its real power, antenna and height. '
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
}
