// Where an automatic flood is not needed (wardriving plan v2, Stage 1). Pure Dart.
//
// A flood goes out only where there is no good result from the last 3 days (the region's window): neither on the network map
// ([RecentCoverage]) nor from this drive ([SmartPingCells]). Everywhere else the automatic ping is zero-hop discovery.
import 'dart:math' as math;

/// This drive's own results: cells of about 250 m (0.0025 degrees of latitude; longitude scaled by latitude so cells stay
/// near square) where a repeater heard one of this drive's pings (a flood echo or a discovery answer).
class SmartPingCells {
  static const double cellDeg = 0.0025;

  final Set<(int, int)> _good = {};

  (int, int) _cell(double lat, double lon) {
    final lonDeg = cellDeg / math.max(0.2, math.cos(lat * math.pi / 180));
    return ((lat / cellDeg).floor(), (lon / lonDeg).floor());
  }

  /// One ping of this drive and how many repeaters heard it.
  void record(double lat, double lon, int repeatersHeard) {
    if (repeatersHeard < 1) return;
    _good.add(_cell(lat, lon));
  }

  /// This drive already has a good result here.
  bool covered(double lat, double lon) => _good.contains(_cell(lat, lon));

  void clear() => _good.clear();
}

/// The network map's recent results: spots the network map already shows as recently covered. There an automatic
/// ping checks nearby repeaters with a zero-hop discovery request and never floods the #wardriving channel
/// (lib/radio/wardrive_engine.dart `mappedHere`). Built from the public coverage cells the app already holds: a cell
/// counts when a repeater heard a ping there within [maxAge]. On the hexagon grid cells are grouped at [hexRes] (about
/// 170 m across) so a fix matches the cell it is in; on the square grid by the grid's own squares.
class RecentCoverage {
  /// The default freshness window; a region can set its own (wardrive rules `freshnessDays`).
  static const Duration maxAge = Duration(days: 3);
  static const int hexRes = 9;

  final Set<Object> _cells;
  final int? _res; // null = square grid
  final double _cellDeg;
  final Object? Function(double lat, double lon, int res)? _hexOf;

  RecentCoverage._(this._cells, this._res, this._cellDeg, this._hexOf);

  /// [cells] as (lat, lon, heard, lastAt, h3 hex id). [hexOf] maps a point to its H3 cell at a resolution, and [parentOf]
  /// a cell id to its parent; both null on the square grid or without an H3 engine.
  factory RecentCoverage.build({
    required Iterable<({double lat, double lon, int heard, String lastAt, String? h3})> cells,
    required DateTime now,
    Duration maxAge = RecentCoverage.maxAge,
    int? gridRes,
    required double cellDeg,
    Object? Function(double lat, double lon, int res)? hexOf,
    Object? Function(String h3, int res)? parentOf,
  }) {
    final cutoff = now.subtract(maxAge);
    final hex = gridRes != null && hexOf != null && parentOf != null;
    final res = hex ? math.min(gridRes, hexRes) : null;
    final out = <Object>{};
    for (final c in cells) {
      if (c.heard <= 0) continue;
      final at = DateTime.tryParse(c.lastAt);
      if (at == null || at.isBefore(cutoff)) continue;
      if (res != null) {
        final id = c.h3 == null ? hexOf!(c.lat, c.lon, res) : parentOf!(c.h3!, res);
        if (id != null) out.add(id);
      } else {
        out.add(((c.lat / cellDeg).floor(), (c.lon / cellDeg).floor()));
      }
    }
    return RecentCoverage._(out, res, cellDeg, hex ? hexOf : null);
  }

  int get length => _cells.length;

  /// A repeater heard a ping in this spot within [maxAge].
  bool covered(double lat, double lon) {
    final res = _res;
    if (res != null) {
      final id = _hexOf?.call(lat, lon, res);
      return id != null && _cells.contains(id);
    }
    return _cells.contains(((lat / _cellDeg).floor(), (lon / _cellDeg).floor()));
  }
}
