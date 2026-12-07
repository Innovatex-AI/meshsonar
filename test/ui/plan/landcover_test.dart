// Planner land cover (site parity with meshsonar.com/plan): the server's WorldCover tiles, the switch and the legend.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/plan/landcover_layer.dart';

void main() {
  tearDown(() => planLandcoverShown.value = false);

  test('tile URL is the site endpoint on the configured server, z 9 to 14', () {
    expect(landcoverTileUrl('https://meshsonar.com'), 'https://meshsonar.com/api/cmh/landcover-tile?z={z}&x={x}&y={y}');
    expect(landcoverTileUrl('https://cmh.meshsonar.com/'), 'https://cmh.meshsonar.com/api/cmh/landcover-tile?z={z}&x={x}&y={y}');
    expect(landcoverAttribution, 'Land cover: ESA WorldCover 2021');
  });

  testWidgets('the switch shows the layer and the legend; off by default', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PlanLandcoverControl()))));
    expect(planLandcoverShown.value, isFalse);
    expect(find.byKey(const Key('plan-landcover-legend')), findsNothing);
    await t.tap(find.byKey(const Key('plan-landcover')));
    await t.pump();
    expect(planLandcoverShown.value, isTrue);
    expect(find.byKey(const Key('plan-landcover-legend')), findsOneWidget);
    for (final w in ['Trees', 'Buildings', 'Water', 'Shrubs', 'Land cover: ESA WorldCover 2021']) {
      expect(find.text(w), findsOneWidget);
    }
  });
}
