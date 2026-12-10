// Smart pinging: skip an automatic ping where this drive has already measured the coverage well. Pure Dart.
//
// The drive is cut into cells of about 250 m (0.0025 degrees of latitude; longitude scaled by latitude so cells stay
// near square). A cell counts as covered once two of this drive's pings in it were heard by two or more repeaters.
// Stuck in traffic or driving a loop, the radio then stays quiet until the car reaches a new cell.
import 'dart:math' as math;

class SmartPingCells {
  static const double cellDeg = 0.0025;
  static const int goodPingsToSkip = 2;
  static const int repeatersForGood = 2;

  final Map<(int, int), int> _good = {};

  (int, int) _cell(double lat, double lon) {
    final lonDeg = cellDeg / math.max(0.2, math.cos(lat * math.pi / 180));
    return ((lat / cellDeg).floor(), (lon / lonDeg).floor());
  }

  /// One ping of this drive and how many repeaters heard it.
  void record(double lat, double lon, int repeatersHeard) {
    if (repeatersHeard < repeatersForGood) return;
    final c = _cell(lat, lon);
    _good[c] = (_good[c] ?? 0) + 1;
  }

  /// An automatic ping here would add little.
  bool covered(double lat, double lon) => (_good[_cell(lat, lon)] ?? 0) >= goodPingsToSkip;

  void clear() => _good.clear();
}

/// Hybrid pinging (MeshMapper's Hybrid mode): spots the network map already shows as recently covered. There an automatic
/// ping checks nearby repeaters with a zero-hop discovery request instead of flooding the #wardriving channel
/// (lib/radio/wardrive_engine.dart `discoverHere`). Built from the public coverage cells the app already holds: a cell
/// counts when a repeater heard a ping there within [maxAge]. On the hexagon grid cells are grouped at [hexRes] (about
/// 170 m across) so a fix matches the cell it is in; on the square grid by the grid's own squares.
class RecentCoverage {
  static const Duration maxAge = Duration(days: 14);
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
