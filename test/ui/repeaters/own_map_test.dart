// The map on My repeaters: one pin for each repeater with a public position, a tap opens it.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/repeaters/own_map.dart';

void main() {
  Future<List<String>> pump(WidgetTester t, List<OwnRepeater> l) async {
    final opened = <String>[];
    await t.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: Scaffold(body: OwnRepeatersMap(repeaters: l, onOpen: opened.add, tiles: false))));
    await t.pumpAndSettle();
    return opened;
  }

  testWidgets('one pin each, none for a hidden or unknown position; a tap opens the repeater', (t) async {
    final opened = await pump(t, const [
      OwnRepeater(key: 'a', name: 'Crossgate', lat: 40.08, lon: -83.03),
      OwnRepeater(key: 'b', name: 'Easton', lat: 40.05, lon: -82.91, freshness: 'stale'),
      OwnRepeater(key: 'c', name: 'No position'),
      OwnRepeater(key: 'd', name: 'Hidden \u{1F6AB}', lat: 40, lon: -83),
    ]);
    expect(find.byKey(const Key('own-pin-a')), findsOneWidget);
    expect(find.byKey(const Key('own-pin-b')), findsOneWidget);
    expect(find.byKey(const Key('own-pin-c')), findsNothing);
    expect(find.byKey(const Key('own-pin-d')), findsNothing);
    await t.tap(find.byKey(const Key('own-pin-b')));
    expect(opened, ['b']);
  });

  testWidgets('no position at all: no map', (t) async {
    await pump(t, const [OwnRepeater(key: 'c', name: 'No position')]);
    expect(find.byType(FlutterMap), findsNothing);
  });
}
