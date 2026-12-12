import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/whats_here.dart';

SpotRepeater _r(String k, double lat, double lon) => SpotRepeater(key: k, name: k, lat: lat, lon: lon);

void main() {
  test('nearest repeaters: closest first, compass direction, far ones left out (same case as the website)', () {
    final near = nearestRepeaters([_r('east', 40, -82.9), _r('north', 40.05, -83), _r('far', 42, -83), _r('bad', double.nan, 0)], 40, -83);
    expect([for (final n in near) n.repeater.key], ['north', 'east']);
    expect(near[0].direction, 'N');
    expect(near[1].direction, 'E');
    expect(near[0].metres, inInclusiveRange(5000, 6000));
    expect(nearestRepeaters(const [], 40, -83), isEmpty);
  });
  test('compass8', () {
    expect([compass8(0), compass8(44), compass8(46), compass8(180), compass8(359), compass8(-90)], ['N', 'NE', 'NE', 'S', 'N', 'W']);
  });
}
