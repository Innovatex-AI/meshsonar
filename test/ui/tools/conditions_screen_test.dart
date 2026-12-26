import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/conditions_api.dart';
import 'package:meshsonar/core/units.dart' show Units;
import 'package:meshsonar/ui/app.dart' show AppScope;
import 'package:meshsonar/ui/region/region_switcher.dart' show RegionSwitcherSheet;
import 'package:meshsonar/ui/theme.dart';
import 'package:meshsonar/ui/tools/conditions_screen.dart';
import 'package:meshsonar/ui/tools/tool_kit.dart' show ToolMap;

import '../fakes.dart' show Harness;

String sample() => File('test/fixtures/conditions/sample-v1.json').readAsStringSync();

const indexJson = '{"bounds":[[21,-130],[53,-60]],"frames":[{"t":"2026-12-06T15:00Z","kind":"analysis","run":"x","has_png":true},'
    '{"t":"2026-12-06T16:00Z","kind":"analysis","run":"x","has_png":true},{"t":"2026-12-06T17:00Z","kind":"forecast","run":"x","has_png":true},'
    '{"t":"2026-12-06T18:00Z","kind":"forecast","run":"x","has_png":false}],'
    '"last_night":{"links":[{"a":[33.58,-86.77],"b":[34.9,-85.1],"km":183,"hour":"2026-12-06T06:00Z","region":"Tarrant, US"}]}}';

http.Response route(http.Request r, {int status = 200}) =>
    r.url.queryParameters.isEmpty ? http.Response(indexJson, 200) : http.Response(status == 200 ? sample() : '{}', status);

// A 1x1 transparent PNG.
final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

void main() {
  final now = DateTime.utc(2026, 12, 6, 16, 30);

  group('nowSentence (site PR 549, word for word)', () {
    ConditionsHour h({int? pct, bool possible = false, bool d915 = false}) =>
        ConditionsHour(t: now, forecast: false, outlook: possible ? 6 : 1, extraRangePct: pct, ductPossible: possible, duct: {'915': d915});
    test('plain hours: the horizon only', () {
      expect(nowSentence(h(pct: 0)), 'Radio horizon about normal.');
      expect(nowSentence(h(pct: 12)), 'Radio horizon about 12% further than normal.');
      expect(nowSentence(h(pct: -3)), 'Radio horizon about 3% shorter than normal.');
      expect(nowSentence(h(pct: 400)), 'Radio horizon about more than 150% further than normal.');
      expect(nowSentence(h(pct: 40, d915: true)), 'Radio horizon about 40% further than normal, with a duct that can trap 915 MHz.');
    });
    test('duct possible with a short horizon says why, with the balloon hit rate', () {
      expect(
        nowSentence(h(pct: -3, possible: true), far: 0.62),
        'About normal range on average (radio horizon about 3% shorter than normal), but one thin layer may form a duct. '
        'If it does, repeaters far past the horizon can hear each other. Weather balloons confirmed about 4 in 10 of these calls over the last 30 days.',
      );
      expect(nowSentence(h(pct: 14, possible: true)), allOf(startsWith('More range than usual on average (radio horizon about 14% further'), endsWith('can hear each other.')));
    });
    test('duct_possible_rule.far is parsed', () {
      final j = jsonDecode(sample()) as Map<String, dynamic>;
      j['duct_possible_rule'] = {'gmin_below': -120, 'far': 0.62};
      expect(Conditions.parse(j).ductRuleFar, 0.62);
      expect(Conditions.parse(jsonDecode(sample()) as Map<String, dynamic>).ductRuleFar, isNull);
    });
  });

  test('parses contract v1: hours in order, current hour, hours ahead, links by length', () {
    final c = ConditionsApi('https://x').uriFor(39.961, -83.0012);
    expect(c.toString(), 'https://x/api/public/conditions?lat=39.96&lon=-83.00');
    final r = Conditions.parse(Map<String, dynamic>.from(jsonDecodeMap(sample())));
    expect(r.version, 1);
    expect(r.hours, isNotEmpty);
    expect(r.hourAt(now)!.t, DateTime.utc(2026, 12, 6, 16));
    expect(r.ahead(now).every((h) => h.t.isAfter(now)), isTrue);
    expect(r.lastNight.first.km, 183);
    expect(r.attribution, contains('HRRR'));
  });

  test('horizon: about 11 miles (18 km) in normal air (site horizonMi)', () {
    expect(horizonM(4 / 3) / 1609.344, closeTo(11.17, 0.05));
    expect(horizonM(2.0), greaterThan(horizonM(4 / 3)));
  });

  test('weather balloon: parse and the site words, heights in feet', () {
    final s = Sonde.parse(jsonDecodeMap('{"station":{"id":"ILN","name":"Wilmington, OH","lat":39.4,"lon":-83.8,"km":72.4},'
        '"latest":{"valid":"2026-12-06T12:00:00Z","levels":[],"gmin":-180,"gmin_z":250,"g300":-60,"k":1.6,"extra_range_pct":18,'
        '"ducts":[{"base":120,"top":310,"dm":4,"lambda_m":0.3,"traps915":true,"surface":false}]},"previous":null,"source":"IEM"}'));
    expect(s.stationName, 'Wilmington, OH');
    expect(s.verdict(Units.imperial), 'a duct from 390 to 1,020 ft deep enough to trap 915 MHz');
    expect(s.verdict(Units.metric), 'a duct from 120 to 310 m deep enough to trap 915 MHz');
    final calm = Sonde.parse(jsonDecodeMap('{"station":{"name":"X","km":10},"latest":{"valid":"2026-12-06T12:00:00Z","gmin":-50,"ducts":[]}}'));
    expect(calm.verdict(Units.imperial), 'no duct: the air bent radio about normally');
    expect(() => Sonde.parse(jsonDecodeMap('{"hours":[]}')), throwsFormatException);
  });

  test('outlook words and tones match meshsonar.com/conditions', () {
    expect([for (final o in [0, 2, 3, 5, 6, 7, 8, 10]) outlookWord(o)],
        ['Normal range', 'Normal range', 'Some extra range', 'Some extra range', 'Good extra range', 'Good extra range', 'Ducting likely', 'Ducting likely']);
    expect(outlookOf(8).tone, OutlookTone.duct);
    expect(outlookOf(6).tone, OutlookTone.good);
  });

  test('duct_possible (balloon-calibrated, additive): "Duct possible" in the good tone, never over a full 915 duct', () {
    ConditionsHour h(Map<String, dynamic> j) => ConditionsHour.parse({'t': '2026-12-06T22:00:00Z', 'kind': 'forecast', ...j})!;
    final possible = h({'outlook': 6, 'duct': {'915': false}, 'duct_possible': true});
    expect(possible.ductPossible, isTrue);
    expect(hourOutlook(possible), (word: 'Duct possible', tone: OutlookTone.good));
    final full = h({'outlook': 9, 'duct': {'915': true}, 'duct_possible': true});
    expect(hourOutlook(full).word, 'Ducting likely');
    final plain = h({'outlook': 4, 'duct': {'915': false}});
    expect(plain.ductPossible, isFalse, reason: 'absent on older servers');
    expect(hourOutlook(plain).word, 'Some extra range');
  });

  test('index: corners, drawable frames, frame stamp and URL', () {
    final ix = ConditionsIndex.parse(jsonDecodeMap(indexJson));
    expect([ix.south, ix.west, ix.north, ix.east], [21, -130, 53, -60]);
    expect(ix.drawable, hasLength(3));
    expect(ix.indexAt(now), 1);
    expect(ix.indexAt(DateTime.utc(2026, 12, 6, 1)), 0);
    expect(ConditionsApi('https://x/').frameUri(ix.drawable.first).toString(), 'https://x/api/public/conditions-frame/2026120615.png');
    expect(ix.lastNight.single.km, 183);
    expect(() => ConditionsIndex.parse({'bounds': [[53, -60], [21, -130]]}), throwsFormatException);
  });

  test('the math: horizon and extra range', () {
    expect(ConditionsMath.horizonKm(4 / 3, 10), closeTo(13.03, 0.01));
    expect(ConditionsMath.extraPct(4 / 3), closeTo(0, 1e-9));
    expect(ConditionsMath.extraPct(1.65), closeTo(11.25, 0.01));
  });

  test('an unknown version is refused', () {
    expect(() => Conditions.parse({'version': 2}), throwsFormatException);
  });

  Future<void> pump(WidgetTester tester, http.Client client, {double w = 390, double h = 844, double scale = 1}) async {
    conditionsApiFactory = (b) => ConditionsApi(b, client: client);
    conditionsFrameImage = (u) => MemoryImage(png);
    ToolMap.tilesEnabled = false;
    addTearDown(() {
      conditionsApiFactory = (b) => ConditionsApi(b);
      conditionsFrameImage = (u) => NetworkImage(u.toString());
      ToolMap.tilesEnabled = true;
    });
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(size: Size(w, h), textScaler: TextScaler.linear(scale)),
        child: ConditionsScreen(at: (lat: 39.96, lon: -83.0), baseUrl: 'https://meshsonar.example', now: () => now),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('shows now, the next hours and last night', (tester) async {
    await pump(tester, MockClient((r) async => route(r)));
    expect(find.byKey(const Key('conditions-now')), findsOneWidget);
    expect(find.textContaining('No duct at 915 MHz'), findsOneWidget);
    expect(find.byKey(const Key('conditions-map')), findsOneWidget);
    // 16:30 UTC: the 16:00 analysis frame is shown; 18:00 has no picture, so the slider has 3 stops.
    expect(find.byKey(const ValueKey('conditions-frame-2026120616')), findsOneWidget);
    expect(find.byKey(const Key('conditions-map-slider')), findsOneWidget);
    expect(find.byKey(const Key('conditions-figures')), findsOneWidget);
    expect(find.byKey(const Key('conditions-fig-links')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('conditions-hour-0')), 200);
    await tester.scrollUntilVisible(find.byKey(const Key('conditions-tabs')), -200);
    await tester.tap(find.byKey(const Key('conditions-tab-links')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('conditions-last-night')), 200);
    expect(find.byKey(const Key('conditions-last-night')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('conditions-tabs')), -200);
    await tester.tap(find.byKey(const Key('conditions-tab-how')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('conditions-math-outlook')), 200);
    // 16:00 in the sample: k 1.31, no duct, outlook 0.
    expect(find.textContaining('Outlook 0 of 10'), findsWidgets);
  });

  testWidgets('not published yet: says so and offers Try again', (tester) async {
    var calls = 0;
    await pump(tester, MockClient((r) async {
      calls++;
      return http.Response('{}', 404);
    }));
    expect(find.byKey(const Key('conditions-unavailable')), findsOneWidget);
    expect(find.textContaining('aren\'t published'), findsOneWidget);
    await tester.tap(find.byKey(const Key('conditions-retry')));
    await tester.pumpAndSettle();
    expect(calls, 4, reason: "two requests per load: the spot and the map index");
  });

  testWidgets('no internet: the same page as everywhere else', (tester) async {
    await pump(tester, MockClient((r) async => throw http.ClientException('no route')));
    expect(find.text('No connection'), findsOneWidget);
    expect(find.text('The Propagation Lab needs the internet. Connect, then tap Try again.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
  });

  testWidgets('no location and no region: the button opens the list of regions, not another try', (tester) async {
    final h = Harness()..location.currentFix = () => null;
    await h.state.init();
    await tester.pumpWidget(AppScope(state: h.state, child: MaterialApp(theme: meshSonarTheme(Brightness.light), home: const ConditionsScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Turn on location, or choose a region, to see conditions near you.'), findsOneWidget);
    expect(find.byKey(const Key('conditions-retry')), findsNothing);
    await tester.tap(find.byKey(const Key('conditions-region')));
    await tester.pumpAndSettle();
    expect(find.byType(RegionSwitcherSheet), findsOneWidget);
  });

  for (final scale in [1.0, 3.1]) {
    testWidgets('fits an iPhone SE at ${scale}x text', (tester) async {
      await pump(tester, MockClient((r) async => route(r)), w: 375, h: 667, scale: scale);
      expect(tester.takeException(), isNull);
    });
  }
}

Map<String, dynamic> jsonDecodeMap(String s) => jsonDecode(s) as Map<String, dynamic>;
