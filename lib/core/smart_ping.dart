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
