// What's here (the website's /map right-click / long-press card, src/components/map/one/spot.ts): the repeaters nearest a place picked
// on the map, closest first, with distance and an 8-point compass direction. Same rule as the site: at most 5, within 80 km.
import 'drive_next.dart' show bearingDegrees;
import 'drive_stats.dart' show haversineM;

class SpotRepeater {
  final String key;
  final String name;
  final double lat, lon;
  final DateTime? lastHeardAt;
  const SpotRepeater({required this.key, required this.name, required this.lat, required this.lon, this.lastHeardAt});
}

class NearRepeater {
  final SpotRepeater repeater;
  final double metres, degrees;
  const NearRepeater(this.repeater, this.metres, this.degrees);
  String get direction => compass8(degrees);
}

const _points8 = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];

/// "NE" for 45 degrees (8 points, as the website's compassWord).
String compass8(double deg) {
  final d = deg.isFinite ? ((deg % 360) + 360) % 360 : 0.0;
  return _points8[((d / 45).round()) % 8];
}

List<NearRepeater> nearestRepeaters(Iterable<SpotRepeater> all, double lat, double lon, {int n = 5, double maxKm = 80}) {
  final out = <NearRepeater>[];
  for (final r in all) {
    if (!r.lat.isFinite || !r.lon.isFinite) continue;
    final m = haversineM(lat, lon, r.lat, r.lon);
    if (m > maxKm * 1000) continue;
    out.add(NearRepeater(r, m, bearingDegrees(lat, lon, r.lat, r.lon)));
  }
  out.sort((a, b) => a.metres.compareTo(b.metres));
  return out.take(n).toList();
}
