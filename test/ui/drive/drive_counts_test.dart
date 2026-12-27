// "N of M pings heard" counts sent pings on both sides: a drive also records packets it only overheard, and those used to
// be in M but not in the percentage. Overheard packets also gave the "ping heard" tap and sound.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alerts_runtime.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/core/drive_analysis.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/platform/drive_live_activity.dart';
import 'package:meshsonar/ui/drive/drive_counts.dart';

import '../fakes.dart';

class _LockScreen implements DriveActivitySink {
  DriveActivityState? last;
  @override
  Future<void> start(DateTime startedAt, DriveActivityState s) async => last = s;
  @override
  Future<void> update(DriveActivityState s) async => last = s;
  @override
  Future<void> end() async {}
}

void main() {
  testWidgets('overheard packets are not counted as pings, in the panel, the mini bar and the finished row', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    await h.pumpApp(tester);
    await openDriveTab(tester);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    final lock = _LockScreen();
    h.state.driveActivity = lock;
    await h.state.startDrive();
    await settleLive(tester);
    DrivePing p(String id, PingKind k, List<Echo> e) => DrivePing(id: id, ts: h.clockNow, lat: 40, lon: -83, kind: k, echoes: e);
    h.state.debugOnPing(p('a', PingKind.tx, const [Echo(repeater: 'aa', snrDb: 5, hops: 1)]));
    h.state.debugOnPing(p('b', PingKind.tx, const []));
    for (var i = 0; i < 6; i++) {
      h.state.debugOnPing(p('rx$i', PingKind.rx, const [Echo(repeater: 'bb', snrDb: 1, hops: 1)]));
    }
    await settleLive(tester);
    expect(driveRatioLine(h.state), '1 of 2 pings heard (50%)');
    expect(newestDrivePing(h.state)?.id, 'b', reason: 'the newest ping, not the newest packet');
    await openDrivePanel(tester);
    expect(tester.widget<Text>(find.byKey(const Key('medium-ratio'))).data, '1 of 2 pings heard (50%)');
    // The same two pings wherever a drive is told: the ping log, CarPlay and Siri, the Lock Screen, the report's tables.
    expect(pingLogLine(h.state), '2 pings, 6 packets heard');
    expect(pingsAndPacketsOf(h.state.drivePings), '2 pings, 6 packets heard');
    final car = AlertsRuntime.driveStatus(h.state);
    expect([car['pings'], car['heard'], car['heardPercent'], car['lastPingRepeaters']], [2, 1, 50, 0]);
    expect([lock.last?.pings, lock.last?.heard], [2, 1]);
    await h.state.stopDrive();
    await settleLive(tester);
    expect(driveCountsLine(h.state), '2 pings, 1 heard');
  });

  testWidgets('a nearby check nobody answered counts as a ping sent and as driven, like in the drive report, and stays off the map', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    await h.pumpApp(tester);
    await openDriveTab(tester);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    await settleLive(tester);
    DrivePing p(int i, {List<Echo> echoes = const [], bool missed = false}) =>
        DrivePing(id: '$i', ts: h.clockNow.add(Duration(seconds: i)), lat: 40 + i * 0.01, lon: -83, echoes: echoes, noAnswer: missed);
    final all = [p(0, echoes: const [Echo(repeater: 'aa', snrDb: 5, hops: 1)]), p(1, missed: true), p(2), p(3, missed: true)];
    all.forEach(h.state.debugOnPing);
    await settleLive(tester);
    final report = DriveAnalysis.compute(pings: all);
    expect(driveRatioLine(h.state), '${report.all.answered} of ${report.all.sent} pings heard (${report.all.percent}%)');
    expect(driveRatioLine(h.state), '1 of 4 pings heard (25%)');
    expect(h.state.driveDistanceM, closeTo(report.distanceM, 0.001));
    expect(h.state.drivePings.length, 2, reason: 'the map');
    expect(pingsAndPacketsOf(h.state.loggedPings), '4 pings');
    expect(h.state.lastPingAnswered, isFalse);
    await h.state.stopDrive();
    await settleLive(tester);
    expect(driveCountsLine(h.state), '4 pings, 1 heard');
    final saved = h.state.sessions.first;
    expect((saved.txCount, saved.heardCount), (4, 1));
  });

  testWidgets('a listen-only drive counts packets', (tester) async {
    final h = Harness();
    h.settings.saved = h.settings.saved.copyWith(discoveryMode: true);
    await h.pumpApp(tester);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    await settleLive(tester);
    expect(driveRatioLine(h.state), 'No pings yet');
    h.state.debugOnPing(DrivePing(id: 'r', ts: h.clockNow, lat: 40, lon: -83, kind: PingKind.rx, echoes: const [Echo(repeater: 'bb', hops: 1)]));
    expect(driveRatioLine(h.state), '1 packet heard');
    expect(newestDrivePing(h.state)?.id, 'r');
    await h.state.stopDrive();
    await settleLive(tester);
  });
}
