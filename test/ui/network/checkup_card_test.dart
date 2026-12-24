// Repeater check-up (Dec 11 2026): the /v1 shape parses, the card shows the verdict and headline, problems first with
// "What to do", and folds the things that work under one row.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/v1/nodes_api.dart';
import 'package:meshsonar/ui/network/nodes/checkup_card.dart';
import 'package:meshsonar/ui/theme.dart';

final _body = {
  'key': 'ab' * 32,
  'name': 'Hilltop',
  'role': 'repeater',
  'verdict': 'attention',
  'headline': 'Clock is 2 hours fast',
  'findings': [
    {'code': 'clock', 'severity': 'warn', 'title': 'Clock is 2 hours fast', 'detail': 'Adverts carry the clock.', 'fix': 'Run "clock sync".', 'see': 'clock'},
    {'code': 'on_air', 'severity': 'ok', 'title': 'Heard 4 minutes ago', 'detail': 'It is on the air.', 'fix': null, 'see': 'health'},
    {'code': 'relaying', 'severity': 'ok', 'title': 'Relayed 120 packets in 24 hours', 'detail': 'Packets travel through it.', 'fix': null, 'see': 'paths'},
  ],
  'facts': {},
  'region': {'slug': 'aus', 'name': 'Austin, TX'},
  'checkedAt': '2026-12-11T12:00:00.000Z',
};

void main() {
  test('parses the /v1 check-up', () {
    final c = NodeCheckup.fromJson(_body);
    expect(c.verdict, 'attention');
    expect(c.word, 'Needs a look');
    expect(c.findings.map((f) => f.code), ['clock', 'on_air', 'relaying']);
    expect(c.findings.first.fix, 'Run "clock sync".');
    expect(c.regionName, 'Austin, TX');
    expect(NodeCheckup.fromJson(null).isEmpty, isTrue);
  });

  test('battery an observer read over the radio (site 0223): "3.42 V" from facts, null when none', () {
    final c = NodeCheckup.fromJson({'verdict': 'attention', 'headline': 'Battery low (3.42 V)', 'findings': [], 'facts': {'batteryMv': 3420, 'batteryAt': '2026-12-22T17:00:00Z'}});
    expect(c.batteryMv, 3420);
    expect(c.batteryText, '3.42 V');
    expect(c.batteryAt, DateTime.utc(2026, 12, 22, 17));
    expect(NodeCheckup.fromJson(_body).batteryText, isNull);
  });

  testWidgets('card: verdict, headline, the fix, and working things folded', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: Scaffold(body: SingleChildScrollView(child: CheckupCard(NodeCheckup.fromJson(_body))))));
    expect(find.text('NEEDS A LOOK'), findsOneWidget);
    // The headline is the first finding's own title: said once.
    expect(find.byKey(const Key('node-checkup-headline')), findsNothing);
    expect(find.text('Clock is 2 hours fast'), findsOneWidget);
    expect(find.textContaining('clock sync', findRichText: true), findsOneWidget);
    expect(find.text('Heard 4 minutes ago'), findsNothing);
    await tester.tap(find.byKey(const Key('node-checkup-ok')));
    await tester.pump();
    expect(find.text('Heard 4 minutes ago'), findsOneWidget);
    expect(find.textContaining('Austin, TX'), findsOneWidget);
  });
}
