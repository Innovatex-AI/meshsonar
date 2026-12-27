// The regions around a region: those whose outline comes within 60 km of its own, as the server counts neighbors
// (`ms_near_regions`). Read from the regions list the app already keeps, so it costs no request.
import 'dart:math' as math;

import 'region_lookup.dart' show RegionIndexEntry;

const double kNeighborRegionKm = 60;

List<(double lat, double lon)> _corners(RegionIndexEntry r) {
  final out = <(double, double)>[];
  void walk(Object? c) {
    if (c is! List) return;
    if (c.length >= 2 && c[0] is num && c[1] is num) {
      out.add(((c[1] as num).toDouble(), (c[0] as num).toDouble()));
    } else {
      c.forEach(walk);
    }
  }

  walk(r.boundary?['coordinates']);
  final b = r.bbox;
  if (out.isEmpty && b != null && b.length == 4) out.addAll([(b[1], b[0]), (b[1], b[2]), (b[3], b[2]), (b[3], b[0])]);
  return out;
}

/// The neighbors of [home] in [index], in the index's own order.
List<RegionIndexEntry> neighborRegions(RegionIndexEntry home, Iterable<RegionIndexEntry> index) {
  final h = home.bbox;
  if (h == null || h.length != 4) return const [];
  final mine = _corners(home);
  final kmPerLon = 111.32 * math.cos((h[1] + h[3]) / 2 * math.pi / 180);
  final padLat = kNeighborRegionKm / 110.57, padLon = kNeighborRegionKm / kmPerLon;
  bool near(RegionIndexEntry r) {
    final b = r.bbox;
    if (b == null || b.length != 4) return false;
    if (b[0] > h[2] + padLon || b[2] < h[0] - padLon || b[1] > h[3] + padLat || b[3] < h[1] - padLat) return false;
    const max2 = kNeighborRegionKm * kNeighborRegionKm;
    for (final p in _corners(r)) {
      for (final q in mine) {
        final dy = (p.$1 - q.$1) * 110.57, dx = (p.$2 - q.$2) * kmPerLon;
        if (dx * dx + dy * dy <= max2) return true;
      }
    }
    return false;
  }

  return [
    for (final r in index)
      if (r.code != home.code && near(r)) r,
  ];
}
