// The words for a hop of a route (lib/core/hop_words.dart); the website's test has the same cases (src/lib/meshcore/hop-words.test.ts).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/hop_resolver.dart';
import 'package:meshsonar/core/hop_words.dart';

void main() {
  test('a name when sure, Likely when leaning, the choices when several fit, never a hash', () {
    expect(hopWords(name: 'Scooter'), 'Scooter');
    expect(hopWords(name: 'Scooter', sure: false), 'Likely Scooter');
    expect(hopWords(candidates: ['Scooter', 'Ridge']), 'Scooter or Ridge');
    expect(hopWords(candidates: ['Scooter', 'Ridge', 'Hill'], total: 5), 'Scooter, Ridge or 3 more');
    expect(hopWords(candidates: ['Scooter'], total: 1), 'Likely Scooter');
    expect(hopWords(candidates: ['Scooter'], total: 3), 'Scooter or 2 more');
    expect(hopWords(), 'Unknown repeater');
  });

  test('a route the way its owner says it', () {
    final r = HopResolver(roster: [
      for (final (k, n) in [('a1', 'OH.fra.park'), ('d4', 'scooter'), ('ff', 'oh.del.rot 1')]) RosterNode(key: k * 32, name: n, lat: 40, lon: -83),
    ]);
    expect(r.resolveAll(['a1', 'd4', 'ff']).map((h) => h.label).join(' › '), 'OH.fra.park › scooter › oh.del.rot 1');
  });
}
