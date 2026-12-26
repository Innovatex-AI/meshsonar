// The Planner's My spot mode (Planner round 6, Dec 2026; meshcore-insights PR #571 plan-reach): from the phone's position
// at 15 ft by default, the headline and counts, the repeaters best first with rays on the map in the verdict colours, the
// height chips, the height chart for the row picked, "See the terrain between" (Link mode on the pair), "Add both to my
// plan", the one pending retry, a picked spot (press and hold), and a server without plan-reach. Driven through the real
// Planner with the fake CmatClient answering plan-reach from test/fixtures/plan_server/plan-reach*.json.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart' show RadioKind;
import 'package:meshsonar/core/antenna_profile.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/plan/plan_model.dart';
import 'package:meshsonar/core/units.dart' show Units;
import 'package:meshsonar/ui/app.dart' show meshSonarTheme;
import 'package:meshsonar/ui/map/layers/map_layer.dart' show LongPressHit, PlanNodeHit;
import 'package:meshsonar/ui/plan/modes/height_chart.dart';
import 'package:meshsonar/ui/plan/modes/reach_mode.dart';
import 'package:meshsonar/ui/plan/plan_modes.dart';
import 'package:meshsonar/ui/plan/planner_screen.dart';

import '../../fakes.dart';
import '../../shell_test.dart' show phone, drain;
import '../planner_test.dart' show openPlanner, tapIn, settle;

PlanReachResult _reach(String name) =>
    PlanReachResult.parse(jsonDecode(File('test/fixtures/plan_server/$name.json').readAsStringSync()) as Map<String, dynamic>);

const _top = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';
const _mid = 'b7c8d9e0f1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c';

Future<PlannerScreenState> _openReach(WidgetTester tester, Harness h) async {
  final st = await openPlanner(tester, h);
  await tapIn(tester, find.byKey(const Key('planner-mode-reach')));
  await settle(tester);
  return st;
}

void main() {
  test('height chips are round numbers in feet and in meters', () {
    const m = Units.metric, ft = Units.imperial;
    expect([for (final x in reachHeightChipsM) reachHeightText(m, x)], ['1.5 m', '5 m', '8 m', '10 m', '18 m']);
    expect([for (final x in reachHeightChipsFt) reachHeightText(ft, x)], ['5 ft', '15 ft', '25 ft', '35 ft', '60 ft']);
    expect(reachHeightText(m, reachDefaultFt), '5 m', reason: 'the default lands on a chip');
  });

  test('coverAbove (trees or buildings above the line, site PR 590) parses, round-trips, and is optional', () {
    final j = {'key': _top, 'name': 'ATX1 South', 'lat': 30.27, 'lon': -97.74, 'km': 0.3, 'bearingDeg': 2, 'verdict': 'likely', 'los': true, 'coverAbove': true};
    final r = PlanReachRow.tryParse(j)!;
    expect(r.coverAbove, isTrue);
    expect(r.toJson()['coverAbove'], isTrue);
    expect(PlanReachRow.tryParse({...j}..remove('coverAbove'))!.coverAbove, isNull);
  });

  test('My spot is the first chip', () {
    expect(planModes.first.id, PlanModeId.reach);
    expect(planModes.first.label, 'My spot');
    expect(planModes.first.needsNodes, isFalse);
  });

  testWidgets('from the phone at 15 ft: headline, counts, ranked rows, rays coloured by verdict; nothing added to the plan', (tester) async {
    phone(tester, h: 1400);
    final h = Harness();
    h.client.planReachResult = _reach('plan-reach.response');
    final st = await _openReach(tester, h);
    expect(st.mode, PlanModeId.reach);
    expect(h.client.planReachAsks, hasLength(1));
    final ask = h.client.planReachAsks.single.toJson();
    // The phone's position rounded to about 10 m, 15 ft, the plan's radio; never a name or an id.
    expect(ask['lat'], 40.126);
    expect(ask['lon'], -82.93);
    expect(ask['heightM'], 4.6);
    expect(ask['radio'], isA<Map>());
    expect(jsonEncode(ask), isNot(contains('My location')));
    expect(tester.widget<ChoiceChip>(find.byKey(const Key('reach-height-16'))).selected, isTrue);

    expect(find.byKey(const Key('reach-result')), findsOneWidget);
    expect(find.text('Yes. From 5 m you should reach 1 repeater clearly, and 1 more on a good day.'), findsOneWidget);
    expect(find.text('1 clear · 1 good day · 1 blocked · 1 heard by drivers near here'), findsOneWidget);
    expect(find.text('Hilltop Water Tower'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
    expect(find.text('Good day'), findsOneWidget);
    expect(find.text('Blocked'), findsOneWidget);
    expect(find.textContaining('heard here 14×, best 7 dB (SNR)'), findsOneWidget);
    expect(find.textContaining(' NW'), findsOneWidget, reason: 'compass direction of the 312° repeater');
    // Best first, as the server ranked them.
    final y1 = tester.getTopLeft(find.byKey(const Key('reach-row-$_top'))).dy;
    final y2 = tester.getTopLeft(find.byKey(const Key('reach-row-$_mid'))).dy;
    expect(y1, lessThan(y2));
    // The map: the person's spot and each repeater, a ray to each in its verdict.
    final ov = st.overlayForTest;
    expect(ov.targets.map((t) => t.id), contains('reach-me'));
    expect(ov.plan.links.map((l) => l.verdict.name).toList(), ['likely', 'marginal', 'unlikely']);
    expect(st.controller!.nodes, isEmpty);
    await drain(tester);
  });

  testWidgets('a tap on a repeater on the map opens its row and brings it into view', (tester) async {
    phone(tester);
    final h = Harness();
    h.client.planReachResult = _reach('plan-reach.response');
    final st = await _openReach(tester, h);
    final row = find.byKey(const Key('reach-row-$_mid'), skipOffstage: false);
    expect(tester.getRect(row).top, greaterThan(800), reason: 'below the edge of the screen');
    expect(await st.tapNodeForTest(const PlanNodeHit(nodeId: 'reach-$_mid', name: 'x', lat: 40, lon: -83)), isTrue);
    await settle(tester);
    await settle(tester);
    expect(find.byKey(const Key('reach-heights-$_mid')), findsOneWidget, reason: 'its row is open');
    expect(tester.getRect(row).bottom, lessThan(700), reason: 'and in view');
    await drain(tester);
  });

  testWidgets('the antenna saved for the radio is what My spot asks with: its height, gain and the radio\'s power', (tester) async {
    phone(tester, h: 1400);
    final h = Harness();
    h.client.planReachResult = _reach('plan-reach.response');
    h.settings.saved = const Settings().copyWith(antennaProfiles: {
      'abcdef0123': AntennaProfile(mount: AntennaMount.fixedMast, gainDbi: 5.8, heightM: 9, updatedAt: DateTime.utc(2026, 10, 16)),
    });
    await openPlanner(tester, h);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await settle(tester);
    await tapIn(tester, find.byKey(const Key('planner-mode-reach')));
    await settle(tester);
    final ask = h.client.planReachAsks.single.toJson();
    expect(ask['txDbm'], h.state.selfInfo!.radio.txDbm);
    expect(ask['gainDbi'], 5.8);
    expect(ask['heightM'], closeTo(9, 0.2));
    await drain(tester);
  });

  testWidgets('a height chip asks again at that height; the row opens its height chart, a tap on a height sets it', (tester) async {
    phone(tester, h: 1600);
    final h = Harness();
    h.client.planReachResult = _reach('plan-reach.response');
    await _openReach(tester, h);
    await tapIn(tester, find.byKey(const Key('reach-height-33')));
    await settle(tester);
    expect(h.client.planReachAsks, hasLength(2));
    expect(h.client.planReachAsks.last.toJson()['heightM'], 10.1);
    expect(tester.state<ReachModeBodyState>(find.byType(ReachModeBody)).heightFt, 33);

    await tapIn(tester, find.byKey(const Key('reach-row-$_mid')));
    await settle(tester);
    expect(find.byKey(const Key('reach-heights-$_mid')), findsOneWidget);
    final words = tester.widget<Text>(find.descendant(of: find.byKey(const Key('reach-heights-$_mid')), matching: find.byKey(const Key('height-chart-words'))));
    expect(words.data, startsWith('Clear from '), reason: 'the marginal repeater turns clear at 40 ft');
    expect(find.textContaining('No drive near here has tested this one yet.'), findsOneWidget);
    // A tap on the chart's 60 ft point (index 8 of 11) sets the height and asks again.
    final paint = find.descendant(of: find.byKey(const Key('reach-heights-$_mid')), matching: find.byKey(const Key('height-chart-paint')));
    final box = tester.getRect(paint);
    final x = box.left + 34 + 8 * (box.width - 42) / 10;
    await tester.tapAt(Offset(x, box.top + 40));
    await settle(tester);
    expect(tester.state<ReachModeBodyState>(find.byType(ReachModeBody)).heightFt, 60);
    expect(h.client.planReachAsks.last.toJson()['heightM'], 18.3);
    await drain(tester);
  });

  testWidgets('Add both to my plan, then See the terrain between opens Link mode on the pair', (tester) async {
    phone(tester, h: 1600);
    final h = Harness();
    h.client.planReachResult = _reach('plan-reach.response');
    final st = await _openReach(tester, h);
    await tapIn(tester, find.byKey(const Key('reach-row-$_top')));
    await settle(tester);
    await tapIn(tester, find.byKey(const Key('reach-add-$_top')));
    await settle(tester);
    final nodes = st.controller!.nodes;
    expect(nodes, hasLength(2));
    final me = nodes.firstWhere((n) => n.existingKey == null);
    final rep = nodes.firstWhere((n) => n.existingKey == _top);
    expect(me.name, 'My location');
    expect(me.mine, isTrue);
    expect(me.role, PlanNodeRole.handheld);
    expect(me.heightM, closeTo(15 * 0.3048, 1e-9));
    expect(rep.status, PlanNodeStatus.existing);
    expect(rep.name, 'Hilltop Water Tower');

    await tapIn(tester, find.byKey(const Key('reach-link-$_top')));
    await settle(tester);
    expect(st.controller!.nodes, hasLength(2), reason: 'the same two spots, not a second copy');
    expect(st.mode, PlanModeId.link);
    expect(h.client.planLinkAsks, isNotEmpty);
    final l = h.client.planLinkAsks.last;
    expect(l.bKey, _top);
    expect(l.a.lat, me.lat);
    await drain(tester);
  });

  testWidgets('pending repeaters: asked once more after about 1.5 s, the full list replaces the first', (tester) async {
    phone(tester, h: 1400);
    final h = Harness();
    h.client.planReachResults.addAll([_reach('plan-reach.pending.response'), _reach('plan-reach.response')]);
    await openPlanner(tester, h);
    await tapIn(tester, find.byKey(const Key('planner-mode-reach')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(h.client.planReachAsks, hasLength(2));
    expect(find.byKey(const Key('reach-pending')), findsNothing);
    expect(find.text('River Valley'), findsOneWidget);
    await drain(tester);
  });

  testWidgets('a spot picked by press and hold replaces the phone; Use my location goes back', (tester) async {
    phone(tester, h: 1400);
    final h = Harness();
    h.client.planReachResult = _reach('plan-reach.response');
    final st = await _openReach(tester, h);
    await st.longPressForTest(const LongPressHit(lat: 40.0123456, lon: -83.1));
    await settle(tester);
    expect(h.client.planReachAsks.last.toJson()['lat'], 40.0123);
    expect(find.textContaining('From the spot you picked'), findsOneWidget);
    expect(st.controller!.nodes, isEmpty, reason: 'press and hold in My spot picks the place, it does not drop a spot');
    await tapIn(tester, find.byKey(const Key('reach-use-phone')));
    await settle(tester);
    expect(h.client.planReachAsks.last.toJson()['lat'], 40.126);
    await drain(tester);
  });

  testWidgets('on a phone the answer comes into view: under the edge of the sheet, a picked spot seemed to do nothing', (tester) async {
    phone(tester, h: 844);
    final h = Harness();
    final st = await _openReach(tester, h);
    await st.longPressForTest(const LongPressHit(lat: 40.0123456, lon: -83.1));
    await settle(tester);
    expect(tester.getRect(find.byKey(const Key('reach-retry'))).bottom, lessThanOrEqualTo(844));
    expect(find.byKey(const Key('reach-retry')).hitTestable(), findsOneWidget);
    h.client.planReachResult = _reach('plan-reach.response');
    await tester.tap(find.byKey(const Key('reach-retry')));
    await settle(tester);
    expect(find.byKey(const Key('reach-headline')).hitTestable(), findsOneWidget);
    await drain(tester);
  });

  testWidgets('a server without plan-reach: says so with a retry', (tester) async {
    phone(tester, h: 1400);
    final h = Harness();
    await _openReach(tester, h);
    expect(find.byKey(const Key('reach-error')), findsOneWidget);
    expect(find.byKey(const Key('reach-retry')), findsOneWidget);
    expect(find.byKey(const Key('reach-result')), findsNothing);
    await drain(tester);
  });

  group('height chart', () {
    const sweep = PlanSweep(rows: [
      PlanSweepRow(ft: 5, marginDb: -14, verdict: PlanVerdict.unlikely),
      PlanSweepRow(ft: 10, marginDb: -6, verdict: PlanVerdict.marginal),
      PlanSweepRow(ft: 15, marginDb: 1, verdict: PlanVerdict.likely),
    ], clearAtFt: 15, workableAtFt: 10);

    test('the sentence', () {
      expect(sweepWords(sweep, Units.imperial), 'Clear from 15 ft.');
      expect(sweepWords(const PlanSweep(rows: [PlanSweepRow(ft: 5, marginDb: -4, verdict: PlanVerdict.marginal), PlanSweepRow(ft: 100, marginDb: -2, verdict: PlanVerdict.marginal)], workableAtFt: 5), Units.imperial),
          'Works on a good day from 5 ft; not clear even at 100 ft.');
      expect(sweepWords(const PlanSweep(rows: [PlanSweepRow(ft: 5, marginDb: -40, verdict: PlanVerdict.unlikely), PlanSweepRow(ft: 100, marginDb: -20, verdict: PlanVerdict.unlikely)]), Units.imperial),
          'Not reachable even at 100 ft.');
      expect(reachVerdictWords(PlanVerdict.marginal), 'Good day');
    });

    testWidgets('a tap near a height picks it; read-only without onPick', (tester) async {
      int? picked;
      await tester.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.dark),
        home: Scaffold(body: SizedBox(width: 342, child: HeightChart(sweep: sweep, units: Units.imperial, name: 'Hill', nowFt: 5, onPick: (ft) => picked = ft))),
      ));
      final r = tester.getRect(find.byKey(const Key('height-chart-paint')));
      await tester.tapAt(Offset(r.left + 34 + (r.width - 42) / 2, r.top + 30));
      expect(picked, 10);
      await tester.tapAt(Offset(r.right - 8, r.top + 30));
      expect(picked, 15);
      expect(find.text('Tap a height to try it.'), findsOneWidget);
      await tester.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.light),
        home: const Scaffold(body: HeightChart(sweep: sweep, units: Units.metric, name: 'Hill')),
      ));
      expect(find.text('Tap a height to try it.'), findsNothing);
      expect(find.text('Clear from 5 m.'), findsOneWidget);
    });
  });
}
