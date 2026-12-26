// Several paths at once: every path keeps its number and its color, links they share run side by side, and nothing is drawn that is not
// known. The colors come from the file the website tests too (test/fixtures/path-model.fixture.json).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/hop_words.dart';
import 'package:meshsonar/core/path_model.dart';

const _at = {'a': (40.0, -83.0), 'b': (40.1, -83.0), 'c': (40.2, -83.1), 'd': (40.3, -83.0)};
PathStop _hop(String k, int n) => PathStop(n: n, key: k == '?' ? null : k, name: k == '?' ? 'A, B or 3 more' : 'R-$k', lat: _at[k]?.$1, lon: _at[k]?.$2);
PathItem _path(int n, String keys, {int count = 1, List<PathHearer> heard = const [], bool ahead = false}) =>
    PathItem(n: n, id: 'p$n', count: count, heardBy: heard, ahead: ahead, hops: [for (final (i, k) in keys.split('').indexed) _hop(k, i + 1)]);

void main() {
  test('colors: the shared cases', () {
    final j = jsonDecode(File('test/fixtures/path-model.fixture.json').readAsStringSync()) as Map<String, dynamic>;
    for (final c in j['slots'] as List) {
      final got = pathSlots([for (final n in c['shown'] as List) n as int]);
      expect({for (final e in c['slots'] as List) e[0]: e[1]}, got, reason: '${c['shown']}');
    }
  });

  test('one link used by three paths: three lines, evenly to both sides, in color order whichever way a path runs', () {
    final slots = pathSlots([1, 2, 3]);
    final all = sideBySide([for (final p in [_path(1, 'ab'), _path(2, 'ba'), _path(3, 'abc')]) ...p.legs(slots[p.n]!)]);
    final ab = [for (final l in all) if (l.aLon == -83 && l.bLon == -83) l];
    expect([for (final l in ab) (l.slot, l.off)], [(0, -1), (1, 0), (2, 1)]);
    expect({for (final l in ab) l.aLat}, hasLength(1), reason: 'all counted from the same end');
    expect([for (final l in all) if (l.slot == 2) l.off], [1, 0], reason: 'b to c is path 3\'s alone: in the middle');
  });

  test('four paths over one link: one line that knows all of them, each path in its own color again after it', () {
    final slots = pathSlots([1, 2, 3, 4, 5]);
    final legs = sideBySide([for (final p in [_path(1, 'ab'), _path(2, 'ba'), _path(3, 'abc'), _path(4, 'abd'), _path(5, 'ab')]) ...p.legs(slots[p.n]!)]);
    expect([for (final l in legs) (l.slot, l.off, l.many.map((p) => p.n).join(','))], [(kSharedSlot, 0, '1,2,3,4,5'), (2, 0, ''), (3, 0, '')]);
    Spot at(double lat, double lon) => (x: (lon + 84) * 3000, y: lat * 3000);
    expect([for (final c in chipSpots(legs, at)) c.n], [1, 2, 3, 4, 5], reason: 'also a path with no line to itself');
    expect([for (final c in countSpots(legs, at)) c.text], ['5 paths']);
  });

  test('a gray path does not hide under a colored one', () {
    expect([for (final l in sideBySide([..._path(1, 'ab').legs(0), ..._path(7, 'ab').legs(-1)])) l.slot], [0]);
  });

  test('the line stops at a hop nobody can place; only a path whose last repeater has a place runs on to its observer', () {
    const obs = [PathHearer(name: 'Obs', lat: 40.5, lon: -83, snr: 3)];
    expect([for (final l in _path(1, 'abc', heard: obs).legs()) l.last], [false, false, true]);
    expect(_path(1, 'ab?', heard: obs).legs(), hasLength(1));
    expect([for (final l in _path(1, 'a?bc', heard: obs).legs()) l.last], [false, true]);
    expect(_path(1, 'ab', heard: const [PathHearer(name: 'Private')]).legs(), hasLength(1), reason: 'an observer with a private place');
    expect(_path(1, 'ab', heard: obs, ahead: true).legs(), hasLength(1), reason: 'the route still ahead');
  });

  test('filters and order never renumber; the facts are about what is shown', () {
    final items = [
      _path(1, 'ab', heard: const [PathHearer(name: 'Owl', snr: -3)]),
      _path(2, 'abcd', heard: const [PathHearer(name: 'Elk', snr: 7)]),
      _path(3, 'cd', heard: const [PathHearer(name: 'Owl', snr: -9)]),
    ];
    List<int> ns(PathFilter f) => [for (final p in filterPaths(items, f)) p.n];
    expect(ns(const PathFilter(heardBy: 'Owl')), [1, 3]);
    expect(ns(const PathFilter(through: 'c')), [2, 3]);
    expect(ns(const PathFilter(length: PathLength.medium)), [2]);
    expect(ns(const PathFilter(order: PathOrder.longest)), [2, 1, 3]);
    final f = PathFacts.of(items);
    expect((f.longest?.n, f.weakest?.n, f.weakest?.name, f.top?.paths), (2, 3, 'Owl', 2));
  });

  test('each path\'s number is on its own line, clear of the others and of the stops', () {
    final slots = pathSlots([1, 2]);
    final legs = sideBySide([for (final p in [_path(1, 'ab'), _path(2, 'abc')]) ...p.legs(slots[p.n]!)]);
    final got = chipSpots(legs, (lat, lon) => (x: (lon + 83.2) * 1000, y: (40.4 - lat) * 1000));
    expect([for (final c in got) c.n], [1, 2]);
    expect((got[0].x - got[1].x).abs() + (got[0].y - got[1].y).abs(), greaterThan(24));
  });

  test('numbers of paths on very short links stand clear of each other', () {
    PathLeg leg(int n) => PathLeg(0, n * 6.0, 4, n * 6.0 + 10, n: n, slot: n - 1);
    final got = chipSpots([for (var n = 1; n <= 5; n++) leg(n)], (lat, lon) => (x: lon, y: lat));
    expect(got, hasLength(5));
    for (final a in got) {
      for (final b in got) {
        if (a.n != b.n) expect((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y), greaterThan(400));
      }
    }
  });

  test('a whole path in words: likely once, and short IDs that match several repeaters in one line', () {
    expect(pathWords(['Likely Scooter', 'Likely Ridge']).names, ['Scooter', 'Ridge']);
    expect(pathWords(['Likely Scooter', 'Likely Ridge']).likely, isTrue);
    expect(pathWords(['Scooter', 'Likely Ridge']), isA<({List<String> names, bool likely, bool unclear})>().having((w) => w.names, 'names', ['Scooter', 'Likely Ridge']).having((w) => w.likely, 'likely', isFalse));
    expect(pathWords(['A, B or 10 more', 'A or 3 more']).unclear, isTrue);
    expect([hopMatches('A, B or 10 more'), hopMatches('A or 3 more'), hopMatches('This or That')], [12, 4, 1]);
  });
}
