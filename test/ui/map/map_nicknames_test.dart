// A nickname shows on the map in place of the repeater's name, and never goes to a radio as a name.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/nicknames.dart';
import 'package:meshsonar/core/repeater_points.dart' show MapRepeaterRow;
import 'package:meshsonar/ui/map/layers/app_repeater_feed.dart';

void main() {
  tearDown(() {
    setNicknames(const {});
    knownOwnName = (key) => null;
  });
  final a = 'ab' * 32, b = 'cd' * 32;
  final rows = [MapRepeaterRow(key: a, name: 'KE8XX-R1', lat: 1, lon: 2, band: 3), MapRepeaterRow(key: b, name: 'Other', lat: 1, lon: 2)];

  test('the nickname stands on the map, everything else of the row stays', () {
    expect(identical(withNicknames(rows), rows), isTrue);
    setNicknames({'ab' * 6: 'Water tower'});
    final r = withNicknames(rows);
    expect([for (final x in r) x.name], ['Water tower', 'Other']);
    expect((r.first.key, r.first.band, r.first.lat), (a, 3, 1));
  });

  test('a radio gets the node\'s own name, or none', () {
    setNicknames({'ab' * 6: 'Water tower'});
    expect(nameForRadio(a, 'Water tower'), '');
    knownOwnName = (key) => 'KE8XX-R1';
    expect(nameForRadio(a, 'Water tower'), 'KE8XX-R1');
    expect(nameForRadio(b, 'Other'), 'Other');
  });
}
