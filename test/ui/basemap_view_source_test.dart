import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/basemap.dart';
import 'package:meshsonar/ui/map/basemap_layer.dart';

void main() {
  test('a view that leaves our North America map uses the world map, also past the 180th meridian', () {
    BasemapSource at(double lat, double lon, double zoom, [Size size = const Size(1217, 800)]) =>
        basemapSourceAt(MapCamera(crs: const Epsg3857(), center: LatLng(lat, lon), zoom: zoom, rotation: 0, nonRotatedSize: size), health: BasemapHealth());
    expect(at(60, -175, 3), BasemapSource.openFreeMap, reason: 'Bering Sea, zoomed out');
    expect(at(60, -178, 5), BasemapSource.openFreeMap, reason: 'Bering Sea');
    expect(at(60, 179, 5), BasemapSource.openFreeMap, reason: 'from the other side');
    expect(at(40, -98, 3.5), BasemapSource.openFreeMap, reason: 'a wide tablet over North America');
    expect(at(61, -150, 5), BasemapSource.ours, reason: 'Alaska');
    expect(at(40, -98, 4, const Size(390, 700)), BasemapSource.ours, reason: 'a phone over the middle of the continent');
    expect(at(40, -83, 10), BasemapSource.ours);
  });
}
