import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/smart_ping.dart';

void main() {
  test('a cell is covered after two pings heard by 2+ repeaters', () {
    final c = SmartPingCells();
    c.record(40.0001, -83.0001, 3);
    expect(c.covered(40.0002, -83.0002), isFalse);
    c.record(40.0003, -83.0003, 1); // weak ping: not counted
    expect(c.covered(40.0002, -83.0002), isFalse);
    c.record(40.0004, -83.0004, 2);
    expect(c.covered(40.0002, -83.0002), isTrue);
    expect(c.covered(40.01, -83.0002), isFalse); // ~1 km north: a new cell
    c.clear();
    expect(c.covered(40.0002, -83.0002), isFalse);
  });

  test('setting defaults on, survives JSON, written only when off', () {
    expect(const Settings().smartPing, isTrue);
    expect(const Settings().toJson().containsKey('smart_ping'), isFalse);
    final off = const Settings().copyWith(smartPing: false);
    expect(Settings.fromJson(off.toJson()).smartPing, isFalse);
  });
}
