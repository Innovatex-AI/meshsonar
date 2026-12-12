import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/backbone.dart';
import 'package:meshsonar/core/m3_data.dart';

SnrLink _l(String a, String b, int packets) => SnrLink(
    aKey: a, bKey: b, aName: a, bName: b, aLat: 0, aLon: 0, bLat: 1, bLon: 1, snr: null, band: 0, packets: packets, source: 'observed', width: 1);

void main() {
  test('the backbone is the busiest links up to half the traffic, ranked, a lone link flagged (same case as the website)', () {
    // ring x-y-z, bridge z-w, leaf w-v: total 60
    final r = backboneOf([_l('x', 'y', 20), _l('y', 'z', 5), _l('z', 'x', 4), _l('z', 'w', 25), _l('w', 'v', 6)]);
    expect(r.total, 60);
    expect([for (final l in r.links) '${l.aKey}-${l.bKey}'], ['z-w', 'x-y']);
    expect(r.share, closeTo(45 / 60, 1e-9));
    expect(r.of, 5);
    expect([for (final x in r.repeaters) x.key], ['w', 'z', 'x', 'y']);
    expect(r.repeaters.firstWhere((x) => x.key == 'z').strands, 2);
    expect(r.repeaters.firstWhere((x) => x.key == 'w').strands, 1);
    expect(r.repeaters.firstWhere((x) => x.key == 'x').strands, isNull);
    expect(backboneOf(const []).links, isEmpty);
  });

  test('strandedByAll: a chain strands the far side, a ring strands nothing', () {
    expect(strandedByAll(['a', 'b', 'c'], [('a', 'b'), ('b', 'c')]), {'b': 1});
    expect(strandedByAll(['a', 'b', 'c'], [('a', 'b'), ('b', 'c'), ('c', 'a')]), isEmpty);
  });
}
