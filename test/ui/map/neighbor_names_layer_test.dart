// The names of the regions around the viewed one, on the map, when it also shows their repeaters.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/ui/map/coverage_map.dart';
import 'package:meshsonar/ui/map/layers/region_borders_layer.dart';
import 'package:meshsonar/ui/map/layers/repeater_name_labels.dart' show labelBoundsFor, rectInside;
import 'package:meshsonar/ui/theme.dart';

void main() {
  testWidgets('each region with a border has its name in the middle of it; one without a border has none', (t) async {
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    await t.pumpWidget(MaterialApp(
      home: FlutterMap(
        options: const MapOptions(initialCenter: LatLng(40, -84), initialZoom: 7),
        children: const [
          NeighborNamesLayer(neighbors: [(name: 'Dayton, OH', rings: [square]), (name: 'Nowhere', rings: [])]),
        ],
      ),
    ));
    await t.pump();
    expect(find.text('Dayton, OH'), findsOneWidget);
    expect(find.text('Nowhere'), findsNothing);
    final at = t.getCenter(find.text('Dayton, OH')), mid = t.getCenter(find.byType(FlutterMap));
    expect((at - mid).distance, lessThan(4));
  });

  testWidgets('on the phone\'s own map, with nothing to say above the panel, the names are drawn', (t) async {
    t.view.physicalSize = const Size(440, 956);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    Widget map(double clearance) => MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: Scaffold(
        body: CoverageMap(
          pings: const [],
          showTiles: false,
          fallbackCenter: const LatLng(40, -84),
          onLayers: () {},
          bottomClearance: clearance,
          creditClearance: 150,
          topLeading: const Text('Region'),
          topTrailing: const Text('Radio'),
          bottom: const Align(alignment: Alignment.bottomLeft, child: SizedBox.shrink()),
          neighborBorders: const [(name: 'Dayton, OH', rings: [square])],
        ),
      ),
    );
    await t.pumpWidget(map(150));
    await t.pump();
    await t.pumpWidget(map(160)); // the slots have been laid out once: their boxes are read now
    await t.pump();
    final rects = (t.state(find.byType(CoverageMap)) as dynamic).debugOverlayRects() as List<Rect>;
    expect(rects, isNotEmpty);
    expect(rects.every((r) => r.isFinite), isTrue);
    expect(find.text('Dayton, OH'), findsOneWidget);
  });

  testWidgets('a name the host\'s floating card would cover is not drawn half', (t) async {
    t.view.physicalSize = const Size(1000, 1300);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    Widget map(Rect? card) => MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: Scaffold(
        body: CoverageMap(
          pings: const [],
          showTiles: false,
          fallbackCenter: const LatLng(40, -84),
          hostCard: card,
          neighborBorders: const [(name: 'Dayton, OH', rings: [square])],
        ),
      ),
    );
    await t.pumpWidget(map(null));
    await t.pump();
    final name = t.getRect(find.text('Dayton, OH'));
    await t.pumpWidget(map(Rect.fromLTRB(0, name.top, name.center.dx, name.bottom))); // over its left half
    await t.pump();
    expect(find.text('Dayton, OH'), findsNothing);
    await t.pumpWidget(map(Rect.fromLTRB(0, name.bottom + 40, name.center.dx, name.bottom + 200))); // clear of it
    await t.pump();
    expect(find.text('Dayton, OH'), findsOneWidget);
  });

  test('a name an edge would cut moves inside; one whose spot is taken or off the screen is not there', () {
    const screen = Size(400, 800), size = Size(100, 24);
    final bounds = labelBoundsFor(screen, const EdgeInsets.only(top: 100, bottom: 200));
    Rect? at(Offset o, [List<Rect> taken = const []]) => neighborNameRect(at: o, size: size, screen: screen, bounds: bounds, taken: taken);
    expect(at(const Offset(200, 400)), const Rect.fromLTWH(150, 388, 100, 24));
    for (final o in const [Offset(5, 400), Offset(395, 400), Offset(200, 20), Offset(200, 700)]) {
      expect(rectInside(bounds, at(o)!), isTrue, reason: '$o');
    }
    expect(at(const Offset(-5, 400)), isNull);
    expect(at(const Offset(200, 400), const [Rect.fromLTWH(240, 390, 40, 40)]), isNull);
    expect(neighborNameRect(at: const Offset(200, 400), size: const Size(500, 24), screen: screen, bounds: bounds, taken: const []), isNull);
  });
}
