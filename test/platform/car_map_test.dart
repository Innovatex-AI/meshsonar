// The CarPlay Map tab's pins (lib/platform/car_map.dart): at most 12, the person's own nearby repeaters first, then the
// nearest; colours from My repeaters, from this drive's pings, or grey.
import 'package:flutter_test/flutter_test.dart';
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
    expect(pins.last['word'], 'Yours');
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
}
