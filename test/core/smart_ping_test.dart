import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/smart_ping.dart';

void main() {
  test('a cell has a good result once one of this drive\'s pings was heard by a repeater', () {
    final c = SmartPingCells();
    c.record(40.0001, -83.0001, 0); // nobody heard it: not a result
    expect(c.covered(40.0002, -83.0002), isFalse);
    c.record(40.0003, -83.0003, 1);
    expect(c.covered(40.0002, -83.0002), isTrue);
    expect(c.covered(40.01, -83.0002), isFalse); // ~1 km north: a new cell
    c.clear();
    expect(c.covered(40.0002, -83.0002), isFalse);
  });

  test('the old smart_ping and ping_notes settings are gone and an old settings file still loads', () {
    final s = Settings.fromJson({...const Settings().toJson(), 'smart_ping': false, 'ping_notes': true, 'interval_sec': 10});
    expect(s.toJson().containsKey('smart_ping'), isFalse);
    expect(s.toJson().containsKey('ping_notes'), isFalse);
    expect(s.intervalSec, 30, reason: 'the automatic ping is never closer than 30 s');
  });

  group('RecentCoverage (no flood on mapped roads)', () {
    final now = DateTime.utc(2026, 12, 10, 3);
    String ago(int days) => now.subtract(Duration(days: days)).toIso8601String();
    test('square grid: a cell a repeater heard in the last 14 days counts; silent or old cells do not', () {
      final r = RecentCoverage.build(
        cells: [
          (lat: 39.9615, lon: -83.0005, heard: 3, lastAt: ago(2), h3: null),
          (lat: 39.9715, lon: -83.0005, heard: 0, lastAt: ago(1), h3: null),
          (lat: 39.9815, lon: -83.0005, heard: 2, lastAt: ago(30), h3: null),
        ],
        now: now,
        cellDeg: 0.005,
      );
      expect(r.length, 1);
      expect(r.covered(39.9611, -83.0009), isTrue, reason: 'same square');
      expect(r.covered(39.9711, -83.0009), isFalse, reason: 'pinged, nobody heard it: a gap');
      expect(r.covered(39.9811, -83.0009), isFalse, reason: 'older than 14 days');
      expect(r.covered(40.5, -82.0), isFalse);
    });
    test('hexagon grid: cells group at res 9 through the injected H3 functions', () {
      String hexOf(double lat, double lon, int res) => 'p$res:${(lat * 100).floor()}:${(lon * 100).floor()}';
      final r = RecentCoverage.build(
        cells: [(lat: 39.961, lon: -83.001, heard: 1, lastAt: ago(1), h3: 'abc')],
        now: now,
        gridRes: 11,
        cellDeg: 0.005,
        hexOf: hexOf,
        parentOf: (id, res) => 'p$res:3996:-8301',
      );
      expect(r.covered(39.9655, -83.0049), isTrue);
      expect(r.covered(39.95, -83.0049), isFalse);
    });
  });
}
