import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/conditions_api.dart';
import 'package:meshsonar/ui/theme.dart';
import 'package:meshsonar/ui/tools/conditions_screen.dart';

String sample() => File('test/fixtures/conditions/sample-v1.json').readAsStringSync();

void main() {
  final now = DateTime.utc(2026, 12, 6, 16, 30);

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

  test('outlook words', () {
    expect(outlookWord(0), 'Normal');
    expect(outlookWord(3), 'A little better than usual');
    expect(outlookWord(6), 'Better than usual');
    expect(outlookWord(9), startsWith('Ducting'));
  });

  test('an unknown version is refused', () {
    expect(() => Conditions.parse({'version': 2}), throwsFormatException);
  });

  Future<void> pump(WidgetTester tester, http.Client client, {double w = 390, double h = 844, double scale = 1}) async {
    conditionsApiFactory = (b) => ConditionsApi(b, client: client);
    addTearDown(() => conditionsApiFactory = (b) => ConditionsApi(b));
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
    await pump(tester, MockClient((r) async => http.Response(sample(), 200)));
    expect(find.byKey(const Key('conditions-now')), findsOneWidget);
    expect(find.textContaining('No duct at 915 MHz'), findsOneWidget);
    expect(find.byKey(const Key('conditions-hour-0')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('conditions-last-night')), 200);
    expect(find.text('183 km'), findsOneWidget);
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
    expect(calls, 2);
  });

  for (final scale in [1.0, 3.1]) {
    testWidgets('fits an iPhone SE at ${scale}x text', (tester) async {
      await pump(tester, MockClient((r) async => http.Response(sample(), 200)), w: 375, h: 667, scale: scale);
      expect(tester.takeException(), isNull);
    });
  }
}

Map<String, dynamic> jsonDecodeMap(String s) => jsonDecode(s) as Map<String, dynamic>;
