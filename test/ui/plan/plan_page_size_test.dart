// The Planner's screens stay small: controls and words of each as it opens (test/support/page_count.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/plan/plan_model.dart';

import '../fakes.dart';
import '../shell_test.dart' show phone, drain;
import '../../support/page_count.dart';
import 'modes/coverage_kit.dart';
import 'planner_test.dart' show openPlanner, tapIn, settle;

PlanLinkResult _link() => PlanLinkResult.parse(jsonDecode(File('test/fixtures/plan_server/plan-link.estimate.response.json').readAsStringSync()) as Map<String, dynamic>);

PlanVerifyResult _verify() => PlanVerifyResult.parse(Map<String, dynamic>.from(verifyAt(0, 0, links: const [PlanPredictedLink(publicKey: 'ab', name: 'North Ridge', km: 6.2, marginDb: 7.1)]).raw)..remove('params'));

void main() {
  Future<void> fits(WidgetTester t, String name, int controls, int words) async {
    final n = await countPage(t);
    expect(n.controls, lessThanOrEqualTo(controls), reason: '$name: controls');
    expect(n.words, lessThanOrEqualTo(words), reason: '$name: words');
  }

  testWidgets('Link: the sheet with its answer and five spots, and the glossary', (t) async {
    phone(t, w: 390, h: 7000); // tall: the map and the mode bar behind a scrolled sheet would count again at every step
    final h = Harness();
    h.client.planLinkResult = _link();
    final st = await openPlanner(t, h);
    final c = st.controller!;
    c.addNode(name: 'Hill site', lat: 37.1, lon: -80.2, heightM: 10);
    c.addNode(name: 'Walker', lat: 37.12, lon: -80.14, role: PlanNodeRole.handheld);
    for (var i = 0; i < 3; i++) {
      c.addNode(name: 'Barn $i', lat: 37.13 + i / 100, lon: -80.1);
    }
    await settle(t);
    await fits(t, 'link', 40, 140);
    await tapIn(t, find.byKey(const Key('link-details')));
    await fits(t, 'link with details', 41, 280);
    await tapIn(t, find.byKey(const Key('link-glossary')));
    await settle(t);
    await fits(t, 'glossary', 1, 150);
    await drain(t);
  });

  testWidgets('Coverage: the sheet with its answer', (t) async {
    phone(t, w: 390, h: 7000); // tall: the map and the mode bar behind a scrolled sheet would count again at every step
    final h = Harness();
    h.client.planVerifyResult = _verify();
    final st = await openPlanner(t, h);
    final c = st.controller!;
    c.addNode(name: 'Hilltop', lat: 40.1, lon: -82.9);
    c.addNode(name: 'Barn', lat: 40.13, lon: -82.9);
    await tapIn(t, find.byKey(const Key('planner-mode-coverage')));
    await settle(t);
    await fits(t, 'coverage before the estimate', 33, 95);
    await tapIn(t, find.byKey(const Key('coverage-run-all')));
    await settle(t);
    await settle(t);
    await fits(t, 'coverage', 35, 145);
    await tapIn(t, find.byKey(const Key('coverage-details')));
    await fits(t, 'coverage with details', 36, 215);
    await drain(t);
  });

  testWidgets('The spot editor, Radio and trees, and the empty plan', (t) async {
    phone(t, w: 390, h: 7000); // tall: the map and the mode bar behind a scrolled sheet would count again at every step
    final h = Harness();
    final st = await openPlanner(t, h);
    await fits(t, 'empty plan', 21, 70);
    final n = st.controller!.addNode(name: 'Hilltop', lat: 40.1, lon: -82.9);
    await settle(t);
    await fits(t, 'one spot', 25, 80);
    await tapIn(t, find.byKey(Key('plan-node-edit-${n.id}')));
    await settle(t);
    await fits(t, 'spot editor', 17, 70);
    Navigator.of(t.element(find.byKey(const Key('node-editor')))).pop();
    await settle(t);
    await tapIn(t, find.byKey(const Key('plan-radio-summary')));
    await settle(t);
    await fits(t, 'radio and trees', 9, 80);
    await drain(t);
  });
}
