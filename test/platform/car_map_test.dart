// The CarPlay Map tab's pins (lib/platform/car_map.dart): at most 12, the person's own nearby repeaters first, then the
// nearest; colours from My repeaters, from this drive's pings, or grey.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/conditions_api.dart';
import 'package:meshsonar/core/drive_next.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/platform/car_map.dart';

RepeaterRef _r(String key, double lat, double lon, {String name = ''}) => RepeaterRef(key: key, name: name, lat: lat, lon: lon);

void main() {
  // Columbus, OH
  const lat = 39.9612, lon = -82.9988;

  test('at most 12 pins, nearest first, (0,0) positions skipped', () {
    final all = [
      for (var i = 0; i < 20; i++) _r('aa${i.toString().padLeft(2, '0')}', lat + i * 0.01, lon, name: 'R$i'),
      _r('bbbb', 0, 0, name: 'Nowhere'),
    ];
    final pins = nearestCarRepeaters(all: all.reversed.toList(), lat: lat, lon: lon);
    expect(pins, hasLength(carMapMaxPins));
    expect(pins.first['name'], 'R0');
    expect(pins.map((p) => p['name']), isNot(contains('Nowhere')));
    expect((pins[1]['km'] as double) > (pins[0]['km'] as double), isTrue);
  });

  test('my repeaters within 40 km come first, with their My repeaters status; far ones do not jump the queue', () {
    final all = [
      _r('0001', lat + 0.001, lon, name: 'Close'),
      _r('0002', lat + 0.2, lon, name: 'Mine 22 km'),
      _r('0003', lat + 2, lon, name: 'Mine 220 km'),
    ];
    final pins = nearestCarRepeaters(
      all: all,
      lat: lat,
      lon: lon,
      mine: {'0002', '0003'},
      mineStatus: {
        '0002': {'status': 'quiet', 'word': 'Quiet', 'lastTsMs': 5},
      },
    );
    expect(pins.map((p) => p['name']), ['Mine 22 km', 'Close', 'Mine 220 km']);
    expect(pins.first['status'], 'quiet');
    expect(pins.first['word'], 'Quiet');
    expect(pins.first['lastTsMs'], 5);
    expect(pins.first['mine'], isTrue);
    expect(pins.last['status'], 'none');
    expect(pins.last['word'], '', reason: 'the pin already says Yours');
  });

  test('a repeater that heard a ping of this drive (by key prefix) shows as heard, newest hearing wins', () {
    final pings = [
      DrivePing(id: '1', ts: DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true), lat: lat, lon: lon,
          echoes: const [Echo(repeater: 'ab')]),
      DrivePing(id: '2', ts: DateTime.fromMillisecondsSinceEpoch(2000, isUtc: true), lat: lat, lon: lon,
          echoes: const [Echo(repeater: 'AB')]),
    ];
    final heard = heardOnDrive(pings);
    expect(heard, {'ab': 2000});
    final pins = nearestCarRepeaters(all: [_r('abcd', lat, lon, name: 'Heard'), _r('cdef', lat, lon, name: 'Not')],
        lat: lat, lon: lon, heard: heard);
    final byName = {for (final p in pins) p['name']: p};
    expect(byName['Heard']!['status'], 'heard');
    expect(byName['Heard']!['lastTsMs'], 2000);
    expect(byName['Not']!['status'], 'none');
  });

  test('a repeater with no name shows its key', () {
    final pins = nearestCarRepeaters(all: [_r('a1b2c3d4e5', lat, lon)], lat: lat, lon: lon);
    expect(pins.single['name'], 'A1B2C3D4');
  });

  test('compass in 8 points', () {
    expect([0, 44, 46, 90, 180, 225, 270, 337.6, 359].map((d) => carCompass(d.toDouble())), ['N', 'NE', 'NE', 'E', 'S', 'SW', 'W', 'N', 'N']);
  });

  test('Drive here rows: nearest first, kind words, units and direction, ping counts', () {
    final rows = carGapRows(
      const [
        DriveTarget(kind: DriveTargetKind.unmapped, lat: lat - 0.05, lon: lon, distanceM: 5560),
        DriveTarget(kind: DriveTargetKind.silent, lat: lat + 0.02, lon: lon + 0.02, distanceM: 2700, pings: 3),
        DriveTarget(kind: DriveTargetKind.silent, lat: lat, lon: lon + 0.01, distanceM: 850, pings: 1),
      ],
      lat: lat,
      lon: lon,
      distance: (m) => '${(m / 1609.344).toStringAsFixed(1)} mi',
    );
    expect(rows.map((r) => r['title']), ['Silent spot · 0.5 mi E', 'Silent spot · 1.7 mi NE', 'Not driven yet · 3.5 mi S']);
    expect(rows.map((r) => r['detail']),
        ['1 ping here, no repeater answered', '3 pings here, no repeater answered', 'Nobody has driven here yet']);
    expect(rows.first['kind'], 'silent');
    expect(rows.last['kind'], 'unmapped');
    expect(rows.first['metres'], 850);
  });

  test('Conditions for the car: the hour now in the site\'s words, when it changes, and a better hour ahead', () {
    final now = DateTime.utc(2026, 12, 8, 20, 30);
    final c = Conditions(version: 1, hours: [
      ConditionsHour(t: DateTime.utc(2026, 12, 8, 20), forecast: false, outlook: 1, k: 1.333, extraRangePct: 2),
      ConditionsHour(t: DateTime.utc(2026, 12, 8, 21), forecast: true, outlook: 4),
      ConditionsHour(t: DateTime.utc(2026, 12, 9, 2), forecast: true, outlook: 7),
    ]);
    final m = carConditions(c, now)!;
    expect(m['word'], 'Normal range');
    expect(m['score'], 1);
    expect(m['k'], 1.33);
    expect(m['extraRangePct'], 2);
    expect(m['untilMs'], DateTime.utc(2026, 12, 8, 21).millisecondsSinceEpoch);
    expect(m['bestWord'], 'Good extra range');
    expect(m['bestAtMs'], DateTime.utc(2026, 12, 9, 2).millisecondsSinceEpoch);
    expect(carConditions(const Conditions(version: 1, hours: []), now), isNull);
  });

  test('the latest ping: repeaters that heard it are flagged with their best SNR', () {
    final last = lastPingEchoes(DrivePing(id: '9', ts: DateTime.utc(2026), lat: lat, lon: lon,
        echoes: const [Echo(repeater: 'ab', snrDb: -7.25), Echo(repeater: 'AB', snrDb: -3.0), Echo(repeater: 'cd')]));
    expect(last, {'ab': -3.0, 'cd': null});
    final pins = nearestCarRepeaters(all: [_r('abcd', lat, lon, name: 'A'), _r('cdef', lat, lon, name: 'C'), _r('ef01', lat, lon, name: 'E')],
        lat: lat, lon: lon, lastPing: last);
    final by = {for (final p in pins) p['name']: p};
    expect(by['A']!['lastPing'], isTrue);
    expect(by['A']!['snr'], -3.0);
    expect(by['C']!['lastPing'], isTrue);
    expect(by['C']!.containsKey('snr'), isFalse);
    expect(by['E']!['lastPing'], isFalse);
    expect(lastPingEchoes(null), isEmpty);
  });
}
