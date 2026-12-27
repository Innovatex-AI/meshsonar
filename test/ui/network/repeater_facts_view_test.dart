// The repeater page's tiles and charts: the words for known, zero, shared and unknown; no overflow on a small phone or at the largest text.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/time_format.dart';
import 'package:meshsonar/core/units.dart';
import 'package:meshsonar/core/v1/nodes_api.dart';
import 'package:meshsonar/ui/network/nodes/node_ui.dart' show clockText;
import 'package:meshsonar/ui/network/nodes/repeater_facts_view.dart';
import 'package:meshsonar/ui/theme.dart';

final now = DateTime.utc(2026, 12, 26, 22, 44);
final full = RepeaterFacts(
  lastHeardAt: now.subtract(const Duration(minutes: 4)), lastHeardBy: 'OH.FRA.EASTON', hoursHeard7d: 68, hoursKnown7d: 168, relayed24h: 400, relayed7d: 5764,
  neighbours: 20, neighboursNotSeen2d: 2, strongestName: 'SolarShed', strongestSnrDb: 5.5, regionPackets24h: 6958, regionShare24h: .0575, regionShare7d: .144,
  regionRank: 10, regionRankOf: 100, batteryMv: 3896, batteryAt: now.subtract(const Duration(hours: 23)), batteryTempC: -6.7, regionName: 'Columbus, US',
  days: [for (var i = 0; i < 7; i++) FactDay(DateTime.utc(2026, 12, 20 + i), 900 - i * 100, regionPackets: 6000, regionHearings: 30000)],
);
final line = [for (var h = 0; h < 160; h++) (DateTime.utc(2026, 12, 20).add(Duration(hours: h)), h % 80, h % 70)];

void main() {
  setUp(() => activeTimeZone = TimeZonePreference.utc);
  tearDown(() => activeTimeZone = TimeZonePreference.phone);

  Future<void> show(WidgetTester t, Widget w, {double width = 390, double scale = 1}) async {
    t.view.physicalSize = Size(width, 4000);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await t.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: w))));
    await t.pump();
  }

  Finder inTile(String id, String text) => find.descendant(of: find.byKey(Key('fact-$id')), matching: find.text(text));

  testWidgets('all five, in the words of the plan', (t) async {
    await show(t, RepeaterFactTiles(facts: full, units: Units.metric, now: now, days: [for (final d in full.days) d.relayed]));
    expect(inTile('battery', '3.90 V'), findsOneWidget);
    expect(inTile('heard', '4 min ago'), findsOneWidget);
    expect(inTile('heard', 'by OH.FRA.EASTON'), findsOneWidget);
    expect(inTile('heard', 'Heard in 68 of the last 168 hours'), findsOneWidget);
    expect(inTile('traffic', '400'), findsOneWidget);
    expect(inTile('traffic', '5,764 packets in 7 days'), findsOneWidget);
    expect(inTile('neighbours', '18'), findsOneWidget);
    expect(inTile('neighbours', '2 more not seen in 2 days'), findsOneWidget);
    expect(inTile('neighbours', 'Strongest SolarShed, 5.5 dB'), findsOneWidget);
    expect(inTile('share', 'of 6,958 packets in 24 h'), findsOneWidget);
    expect(inTile('share', '10th of 100 repeaters. 14% over 7 days'), findsOneWidget);
  });

  testWidgets('nothing known: words, never a 0; the share tile is left out', (t) async {
    await show(t, RepeaterFactTiles(facts: const RepeaterFacts(), units: Units.metric, now: now));
    expect(inTile('battery', 'No reading'), findsOneWidget);
    expect(inTile('heard', 'Not heard yet'), findsOneWidget);
    expect(inTile('traffic', 'Not known'), findsOneWidget);
    expect(inTile('neighbours', 'Not known'), findsOneWidget);
    expect(find.byKey(const Key('fact-share')), findsNothing);
    expect(find.text('0'), findsNothing);
    expect(inTile('battery', 'Nobody has read it yet. Its owner can read it in the app.'), findsOneWidget);
    await show(t, RepeaterFactTiles(facts: const RepeaterFacts(), units: Units.metric, now: now, mine: true));
    expect(inTile('battery', 'Nobody has read it yet. Read it in My repeaters, with Check all.'), findsOneWidget);
  });

  testWidgets('a repeater not heard for 2 days has no neighbors now', (t) async {
    final quiet = now.subtract(const Duration(days: 4));
    await show(t, RepeaterFactTiles(facts: RepeaterFacts(lastHeardAt: quiet, neighbours: 2, neighboursNotSeen2d: 1, strongestName: 'TJ00', strongestSnrDb: 4), units: Units.metric, now: now));
    expect(inTile('neighbours', 'None now'), findsOneWidget);
    expect(inTile('neighbours', '2 before it went quiet'), findsOneWidget);
    expect(find.textContaining('not seen in 2 days'), findsNothing);
    expect(find.textContaining('Strongest'), findsNothing);
    expect(neighbourWords(RepeaterFacts(lastHeardAt: quiet), now: now), ('None now', ''));
    expect(neighbourWords(const RepeaterFacts(neighbours: 3), heardAt: now, now: now), ('3', ''));
  });

  testWidgets('a real 0 is a 0; a shared Short ID is not counted', (t) async {
    await show(t, RepeaterFactTiles(facts: const RepeaterFacts(neighbours: 0, neighboursNotSeen2d: 0, relayed24h: 0, relayed7d: 0), units: Units.metric, now: now));
    expect(inTile('neighbours', '0'), findsOneWidget);
    expect(inTile('neighbours', 'None seen in 7 days'), findsOneWidget);
    expect(inTile('traffic', '0'), findsOneWidget);
    await show(t, RepeaterFactTiles(facts: const RepeaterFacts(sharedBytes: 1, sharedOthers: 2), units: Units.metric, now: now));
    expect(inTile('traffic', 'Not counted'), findsOneWidget);
    expect(inTile('traffic', 'Its 1-byte Short ID is also used by 2 other repeaters.'), findsOneWidget);
  });

  for (final (w, s) in [(320.0, 1.0), (320.0, 1.3), (390.0, 3.1), (1024.0, 1.0)]) {
    testWidgets('tiles and charts fit at $w points and text $s', (t) async {
      await show(t, Column(children: [RepeaterFactTiles(facts: full, units: Units.imperial, now: now), HeardHours(line, now: now), TrafficBars(line, now: now), ShareByDay(full, now: now)]), width: w, scale: s);
      expect(t.takeException(), isNull);
      for (final k in ['fact-hours', 'fact-traffic-chart', 'fact-share-days']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      expect(find.text('× is how many times observers heard each Columbus packet that day.'), findsOneWidget);
    });
  }

  testWidgets('a tap on an hour says its count, a second tap takes it away', (t) async {
    await show(t, HeardHours(line, now: now));
    final box = t.getRect(find.descendant(of: find.byKey(const Key('fact-hours')), matching: find.byType(GestureDetector)).first);
    final at = box.topLeft + Offset(46 + (box.width - 46) / 24 * 5.5, 8);
    await t.tapAt(at);
    await t.pump();
    expect(t.widget<Text>(find.byKey(const Key('fact-hours-pick'))).data, contains('5 packets'));
    await t.tapAt(at);
    await t.pump();
    expect(find.byKey(const Key('fact-hours-pick')), findsNothing);
  });

  testWidgets('heard only by outside maps: nothing it did not count is a 0', (t) async {
    final f = RepeaterFacts.fromJson({
      'facts': {'lastHeardAt': now.subtract(const Duration(minutes: 7)).toIso8601String(), 'lastHeardBy': 'x', 'heardOutside': true, 'sharedPrefix': {'bytes': 1, 'others': 3}, 'neighbours': 4, 'neighboursNotSeen2d': 0},
    });
    await show(t, RepeaterFactTiles(facts: f, units: Units.metric, now: now));
    expect(inTile('heard', '7 min ago'), findsOneWidget);
    expect(inTile('heard', 'on outside maps'), findsOneWidget);
    expect(inTile('heard', 'None of our observers heard it in 7 days.'), findsOneWidget);
    expect(inTile('traffic', 'Not counted'), findsOneWidget);
    expect(inTile('traffic', 'Counts come from our own observers.'), findsOneWidget);
    expect(find.byKey(const Key('fact-share')), findsNothing);
    expect(trafficWords(f), 'Not counted, none of our observers heard it');
  });

  testWidgets('an answer with figures left out is asked again until it is whole, and no longer', (t) async {
    var n = 0;
    final api = NodesApi('https://meshsonar.com', client: MockClient((r) async {
      n++;
      return http.Response(
          jsonEncode({
            'meta': {'apiVersion': '1.0', 'generatedAt': now.toIso8601String(), 'status': {'state': n < 3 ? 'partial' : 'ready'}},
            'data': {'facts': {'relayed24h': n}},
          }),
          200,
          headers: {'content-type': 'application/json'});
    }));
    final got = <int?>[];
    FactsRead(api, 'a' * 64, (f) => got.add(f.relayed24h));
    await t.pump();
    expect(got, [1]);
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 8));
    await t.pump();
    expect(got, [1, 2, 3]);
    await t.pump(const Duration(minutes: 1));
    expect(n, 3);
  });

  test('words', () {
    expect([1, 2, 3, 4, 11, 12, 13, 21, 22, 101, 111].map(ordinal), ['1st', '2nd', '3rd', '4th', '11th', '12th', '13th', '21st', '22nd', '101st', '111th']);
    expect([0.0, .0002, .0575, .104, 1.0, 1.4].map(sharePercent), ['0', 'under 0.1', '5.8', '10.4', '100', '100']);
    expect([8.0, -840.0, 0.4, 7260.0, -400000.0].map(clockText), ['8 s fast', '14 min slow', 'Right on time', '2 h 1 min fast', '5 days slow']);
    expect(hoursHeardText(const RepeaterFacts(hoursHeard7d: 168, hoursKnown7d: 168)), 'Heard every hour for 7 days');
    expect([1, 4, 5, 153, 1000].map(countAxis), [(1, 1), (4, 1), (6, 2), (200, 50), (1000, 500)]);
  });
}
