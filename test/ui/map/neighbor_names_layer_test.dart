// The names of the regions around the viewed one, on the map, when it also shows their repeaters.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/ui/map/layers/region_borders_layer.dart';
import 'package:meshsonar/ui/map/layers/repeater_name_labels.dart' show labelBoundsFor, rectInside;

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
