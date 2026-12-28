// The drive report, the drive's own page and Your progress count the same repeaters.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/personal_progress.dart';
import 'package:meshsonar/core/drive_stats.dart' show DriveStats;
import 'package:meshsonar/core/heard.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/core/map_cells.dart';
import 'package:meshsonar/core/report/report_model.dart';
import 'package:meshsonar/core/units.dart';

final t0 = DateTime.utc(2026, 10, 16, 18);
DrivePing p(String id, int sec, double lat, double lon,
        {List<Echo> echoes = const [], double? speed, PingKind kind = PingKind.tx, Neighbor? neighbor}) =>
    DrivePing(id: id, ts: t0.add(Duration(seconds: sec)), lat: lat, lon: lon, echoes: echoes, speedMps: speed, kind: kind, neighbor: neighbor);

DriveSession ses(String id, {int minutes = 10}) =>
    DriveSession(id: id, startedAt: t0, endedAt: t0.add(Duration(minutes: minutes)));

ReportModel model(List<DrivePing> pings, RepeaterLookup lookup) => ReportModel.build(ReportData(startedAt: t0, pings: pings, lookup: lookup), h3: null, units: Units.metric);

void main() {
  test('cell index matches CMAT (floor of lat/0.002, lon/0.0025), negatives included', () {
    expect(cellIndexOf(40.1261, -82.9301), (20063, -33173));
    expect(cellIndexOf(40.0, -82.0), (20000, -32800));
    expect(cellIndexOf(40.0019, -82.0001), (20000, -32801));
    expect(cellIndexOf(40.002, -82.0), (20001, -32800));
  });

  test('one repeater heard under its 2-byte and its 4-byte id is one row (Discord bug report, Dec 11 2026)', () {
    const bit = RepeaterRef(key: 'a1b2c3d4e5f6', name: 'BIT1', lat: 40.12, lon: -82.93);
    final l = RepeaterLookup([(RepeaterSource.cmat, [bit])]);
    final r = model([
      p('a', 0, 40.1001, -82.9001, echoes: const [Echo(repeater: 'a1b2', snrDb: 2)]),
      p('b', 10, 40.1002, -82.9002, echoes: const [Echo(repeater: 'a1b2', snrDb: 3), Echo(repeater: 'a1b2c3d4', snrDb: 7, hops: 1)]),
      p('c', 20, 40.1031, -82.9001, echoes: const [Echo(repeater: 'a1b2c3d4', snrDb: 4, hops: 1)]),
    ], l);
    expect(r.repeaters, hasLength(1));
    final x = r.repeaters.single;
    expect(x.id, 'a1b2c3d4');
    expect(x.label, 'BIT1');
    expect(x.stats.replies, 3);
    expect(x.stats.bestReplySnr, 7);
  });

  test('the report, the drive page and Your progress count the same repeaters', () {
    final full = 'a1b2${'c' * 60}';
    final l = RepeaterLookup([
      (RepeaterSource.cmat, [
        RepeaterRef(key: full, name: 'BIT1', lat: 40.12, lon: -82.93),
        RepeaterRef(key: 'd4${'1' * 62}', name: 'One', lat: 40.12, lon: -82.93),
        RepeaterRef(key: 'd4${'2' * 62}', name: 'Two', lat: 40.12, lon: -82.93),
      ]),
    ]);
    final pings = [
      p('a', 0, 40.1001, -82.9001, echoes: const [Echo(repeater: 'a1', snrDb: 2), Echo(repeater: 'd4', snrDb: 2)]),
      p('b', 10, 40.1002, -82.9002, echoes: [Echo(repeater: full, snrDb: 3), Echo(repeater: 'd4${'1' * 62}', snrDb: 3)]),
      p('c', 20, 40.1002, -82.9002, echoes: const [Echo(repeater: 'ee', snrDb: 3)]),
      p('d', 30, 40.1002, -82.9002, echoes: const [Echo(repeater: 'ee01', snrDb: 3)]),
    ];
    final report = model(pings, l).repeaters.length;
    expect(report, 4, reason: 'BIT1, One, an ID two repeaters share, and an unknown one under two ID lengths');
    expect(DriveStats.of(ses('s'), pings, lookup: l).repeaters, hasLength(report));
    final all = PersonalProgress.compute([(ses('s'), pings)], lookup: l);
    expect(all.totalRepeaters, report);
    expect(all.drives.single.newRepeaters, report);
  });

  test('a height no road could reach is left out, a real hill stays (drive of Dec 27 2026)', () {
    // about 111 m apart per 0.001 of latitude
    List<DrivePing> line(int n, double step) => [for (var i = 0; i < n; i++) p('$i', i * 20, 40 + i * step, -82.9)];
    Map<String, double> heights(List<double?> h) => {for (final (i, v) in h.indexed) '$i': ?v};
    Map<String, double> kept(double step, List<double?> h) => ReportData(startedAt: t0, pings: line(h.length, step), altM: heights(h)).altM;

    expect(kept(0.002, [225, 223, 0, 223, 222]), heights([225, 223, null, 223, 222]), reason: 'one false 0 in a parking garage');
    expect(kept(0.0001, [223, 0, 0, 0, 223]), heights([223, null, null, null, 223]), reason: 'three in a row');
    expect(kept(0.002, [223, 0, 222, 0, 221]), heights([223, null, 222, null, 221]), reason: 'twice');
    expect(kept(0.01, [200, 320, 440, 320, 200]), heights([200, 320, 440, 320, 200]), reason: 'over a pass: 120 m per 1.1 km');
    expect(kept(0.002, [5, 0, -2, 3]), heights([5, 0, -2, 3]), reason: 'sea level is a real height');
    expect(kept(0.002, [0, 223, 222]), heights([0, 223, 222]), reason: 'nothing before it to judge by');
    expect(kept(0.002, []), isEmpty);
  });
}
