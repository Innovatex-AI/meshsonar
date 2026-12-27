// The regions around a region (lib/core/neighbor_regions.dart): outlines within 60 km, the region itself never.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/neighbor_regions.dart';
import 'package:meshsonar/core/region_lookup.dart';

RegionIndexEntry region(String code, List<double>? bbox, {Map<String, dynamic>? boundary}) =>
    RegionIndexEntry(code: code, slug: code.toLowerCase(), name: code, url: 'https://${code.toLowerCase()}.meshsonar.com', bbox: bbox, boundary: boundary);

void main() {
  final cmh = region('CMH', const [-83.7, 39.4, -82.0, 40.7]);

  test('a region next door counts, one a state away does not, and a region is not its own neighbor', () {
    final day = region('DAY', const [-84.8, 39.5, -83.7, 40.5]), bos = region('BOS', const [-72, 41, -70, 43]);
    expect(neighborRegions(cmh, [cmh, day, bos]).map((r) => r.code), ['DAY']);
  });

  test('60 km between the outlines is the limit', () {
    final near = region('NEA', const [-85.5, 39.4, -84.3, 40.7]); // about 51 km west
    final far = region('FAR', const [-86.5, 39.4, -84.5, 40.7]); // about 68 km west
    expect(neighborRegions(cmh, [near, far]).map((r) => r.code), ['NEA']);
  });

  test('the outline decides, not the box around it', () {
    final corner = region('COR', const [-85.0, 38.0, -83.0, 40.0], boundary: const {
      'type': 'Polygon',
      'coordinates': [
        [[-85.0, 38.0], [-84.8, 38.0], [-84.8, 38.2], [-85.0, 38.0]],
      ],
    });
    expect(neighborRegions(cmh, [corner]), isEmpty);
  });

  test('a region without a box has no neighbors and is nobody\'s neighbor', () {
    expect(neighborRegions(region('NON', null), [cmh]), isEmpty);
    expect(neighborRegions(cmh, [region('NON', null)]), isEmpty);
  });
}
