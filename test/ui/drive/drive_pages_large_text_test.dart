// Drives list, drive page, ping log and report at 1.35x and the largest text on an iPhone SE: nothing overflows (the overview
// card used to squeeze "2 drives" to one letter a line), and a drive without pings says so once.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/ui/drive_detail_screen.dart';
import 'package:meshsonar/ui/ping_log_screen.dart';

import '../fakes.dart';

final _t0 = DateTime.utc(2026, 10, 16, 14);

Harness _seeded() {
  final h = Harness()..approveKey();
  h.cache.items = const [RepeaterRef(key: 'a1b2c3d4', name: 'Westerville North', lat: 40.1, lon: -82.93)];
  h.store.seed(DriveSession(id: 'd1', startedAt: _t0, endedAt: _t0.add(const Duration(minutes: 9)), label: 'Polaris loop'), [
    for (var i = 0; i < 8; i++)
      DrivePing(
          id: 'p$i',
          ts: _t0.add(Duration(minutes: i)),
          lat: 40.1 + i * 0.004,
          lon: -82.93,
          echoes: i.isOdd ? const [] : [Echo(repeater: 'a1b2', snrDb: 8.0 - i, hops: 1)]),
  ]);
  h.store.seed(DriveSession(id: 'empty', startedAt: _t0.subtract(const Duration(days: 1)), endedAt: _t0.subtract(const Duration(hours: 23))), const []);
  return h;
}

void main() {
  for (final scale in [1.35, 3.1]) {
    testWidgets('drives, drive page and ping log fit an iPhone SE at ${scale}x', (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final h = _seeded();
      await h.pumpApp(tester);
      await openDrivesTab(tester);
      await settleLive(tester);
      expect(tester.getSize(find.byKey(const Key('overview-unsynced'))).width, greaterThan(150), reason: 'the words have room');
      expect(tester.takeException(), isNull);
      openDriveDetail(tester.element(find.byType(Scaffold).last), 'd1');
      await settleLive(tester);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byKey(const Key('detail-scroll')), const Offset(0, -900));
      await settleLive(tester);
      await tester.drag(find.byKey(const Key('detail-scroll')), const Offset(0, -900));
      await settleLive(tester);
      expect(tester.takeException(), isNull, reason: 'badge and Upload button, headings and ping rows');
      openPingLog(tester.element(find.byType(Scaffold).last), sessionId: 'd1');
      await settleLive(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a drive without pings says so once: no map, tiles or share row', (tester) async {
    final h = _seeded();
    await h.pumpApp(tester);
    await openDrivesTab(tester);
    await settleLive(tester);
    openDriveDetail(tester.element(find.byType(Scaffold).last), 'empty');
    await settleLive(tester);
    expect(find.byKey(const Key('detail-empty')), findsOneWidget);
    expect(find.text('No pings recorded'), findsOneWidget);
    expect(find.byKey(const Key('detail-report')), findsNothing);
    expect(find.byKey(const Key('detail-more')), findsOneWidget, reason: 'rename and delete stay in the menu');
  });
}
