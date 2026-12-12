import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/units.dart';
import 'package:meshsonar/core/whats_here.dart';
import 'package:meshsonar/ui/map/sheets/whats_here_sheet.dart';
import 'package:meshsonar/ui/theme.dart';

void main() {
  testWidgets("What's here: nearest repeater first, distance in the person's units, a tap picks it, actions run", (tester) async {
    final near = nearestRepeaters(const [
      SpotRepeater(key: 'aa', name: 'Hilltop RPT', lat: 40.05, lon: -83),
      SpotRepeater(key: 'bb', name: 'Water Tower', lat: 40, lon: -82.9),
    ], 40, -83);
    String? picked;
    var met = false;
    await tester.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.dark),
      home: Scaffold(
        body: WhatsHereSheet(
          lat: 40,
          lon: -83,
          near: near,
          units: Units.imperial,
          scrollController: ScrollController(),
          onPickRepeater: (k) => picked = k,
          actions: [SpotAction('Meet here', Icons.place_rounded, () => met = true, key: const Key('meet'))],
        ),
      ),
    ));
    expect(find.text('Nearest repeater: Hilltop RPT, 3.5 mi N.'), findsOneWidget);
    expect(find.text('5.3 mi E'), findsOneWidget);
    await tester.tap(find.byKey(const Key('whats-here-row-bb')));
    expect(picked, 'bb');
    await tester.tap(find.byKey(const Key('meet')));
    expect(met, isTrue);
  });

  testWidgets("What's here with no repeater nearby says so", (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: Scaffold(body: WhatsHereSheet(lat: 40, lon: -83, near: const [], units: Units.metric, scrollController: ScrollController(), onPickRepeater: (_) {})),
    ));
    expect(find.text('No known repeater within 80 km of here.'), findsOneWidget);
  });
}
