import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/wardrive_api.dart';
import 'package:meshsonar/ui/repeater_regions_line.dart';
import 'package:meshsonar/ui/theme.dart';

final key = 'ab' * 32;
final now = DateTime.utc(2026, 12, 20, 12);

Future<void> pumpLine(WidgetTester tester, Future<RepeaterRegions> Function(String) fetch) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: RepeaterRegionsLine(repeaterKey: key, fetch: fetch, now: () => now)),
  ));
  await tester.pump();
}

String text(WidgetTester tester, String k) => tester.widget<Text>(find.byKey(Key(k))).data!;

void main() {
  testWidgets('regions known: the names without "*" and when they were checked', (tester) async {
    String? asked;
    await pumpLine(tester, (k) async {
      asked = k;
      return RepeaterRegions(key: key, regions: const ['*', 'cmh', 'cmh-north'], regionsAt: now.subtract(const Duration(hours: 3)), regionsOk: true);
    });
    expect(asked, key);
    expect(find.text('Regions'), findsOneWidget);
    expect(text(tester, 'repeater-regions-value'), 'cmh, cmh-north');
    expect(text(tester, 'repeater-regions-note'), 'checked 3 h ago');
  });

  testWidgets('only "*": No region set in the warning colour, with how owners add one', (tester) async {
    await pumpLine(tester, (_) async => RepeaterRegions.tryParse({'key': key, 'regions': ['*'], 'regionsAt': '2026-12-20T11:00:00Z', 'regionsOk': true, 'noRegion': true})!);
    expect(text(tester, 'repeater-regions-value'), 'No region set');
    final ctx = tester.element(find.byKey(const Key('repeater-regions-value')));
    expect(tester.widget<Text>(find.byKey(const Key('repeater-regions-value'))).style?.color, MeshSonarColors.of(ctx).warning);
    expect(text(tester, 'repeater-regions-note'),
        'It is not set to any region. Its owner can add one with "region put <name>", then "region save" (firmware 1.10 or newer).');
  });

  testWidgets('never asked or no answer: Not checked yet', (tester) async {
    await pumpLine(tester, (_) async => RepeaterRegions(key: key, name: 'Hill'));
    expect(text(tester, 'repeater-regions-value'), 'Not checked yet');
    expect(text(tester, 'repeater-regions-note'), 'Drivers\u2019 apps ask repeaters they pass.');

    await tester.pumpWidget(const SizedBox());
    await pumpLine(tester, (_) async => RepeaterRegions(key: key, regions: null, regionsOk: false, regionsAt: now));
    expect(text(tester, 'repeater-regions-value'), 'Not checked yet');
  });

  testWidgets('hidden while loading and when the fetch fails', (tester) async {
    final pending = Completer<RepeaterRegions>();
    await pumpLine(tester, (_) => pending.future);
    expect(find.byKey(const Key('repeater-regions-line')), findsNothing);
    expect(find.text('Regions'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pumpLine(tester, (_) async => throw const WardriveApiException('no connection'));
    expect(find.byKey(const Key('repeater-regions-line')), findsNothing);
    expect(find.text('Regions'), findsNothing);
  });

  testWidgets('without an app or a fetcher it renders nothing', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RepeaterRegionsLine(repeaterKey: key))));
    expect(find.byKey(const Key('repeater-regions-line')), findsNothing);
  });
}
