// Stopping a drive: the report opens as soon as the drive is saved, whatever the upload does; pings the phone could not save
// go to the drive they belong to, never to the next one.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/ui/drive/dock_strip.dart';

import '../fakes.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Lets toasts time out so no timers are left pending.
Future<void> drain(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('Stop and view report opens the report while the upload still hangs', (tester) async {
    useTallScreen(tester);
    final h = Harness()..approveKey();
    await h.pumpApp(tester);
    await openDriveTab(tester);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    h.engines.single.emit(silentPing('p1'));
    await settleLive(tester);
    final upload = Completer<void>();
    h.sync.hold = upload.future;
    await tester.tap(find.byKey(const Key('start-stop')));
    await settleLive(tester);
    await tester.tap(find.byKey(const Key('stop-drive-report')));
    await settleLive(tester);
    expect(h.sync.syncedSessions, hasLength(1), reason: 'the upload runs and has not answered');
    expect(find.byKey(const Key('drive-report')), findsOneWidget);
    upload.complete();
    await settleLive(tester);
    await drain(tester);
  });

  testWidgets('the stop sheet counts sent pings, not overheard packets', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    await h.pumpApp(tester);
    await openDriveTab(tester);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    DrivePing rx(String id) => DrivePing(
        id: id, ts: DateTime.utc(2026, 10, 16, 14), lat: 40, lon: -83, kind: PingKind.rx, echoes: const [Echo(repeater: 'a1b2', snrDb: 4)]);
    h.engines.single.emit(rx('r1'));
    h.engines.single.emit(rx('r2'));
    await settleLive(tester);
    await tester.tap(find.byKey(const Key('start-stop')));
    await settleLive(tester);
    expect(find.textContaining('will be empty'), findsNothing);
    expect(find.textContaining('2 packets heard so far'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stop-drive-keep')));
    await settleLive(tester);
    h.engines.single.emit(silentPing('p1'));
    await settleLive(tester);
    await tester.tap(find.byKey(const Key('start-stop')));
    await settleLive(tester);
    expect(find.textContaining('1 ping so far'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stop-drive-keep')));
    await settleLive(tester);
    await h.state.stopDrive();
    await drain(tester);
  });

  testWidgets('pings a full phone refused go to their own drive, not to the next one', (tester) async {
    final h = Harness();
    await h.pumpApp(tester);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    final first = h.state.currentSession!.id;
    h.store.failAppend = true;
    h.engines.last.emit(silentPing('p1'));
    await settle(tester);
    await h.state.stopDrive();
    expect(h.state.unsavedCount, 1);
    final strip = stripFor(h.state, h.state.gpsHealth.value)!;
    expect((strip.text, strip.actionLabel), ('1 ping not saved yet', 'Try again'));

    await h.state.startDrive();
    final second = h.state.currentSession!.id;
    h.store.failAppend = false;
    h.engines.last.emit(silentPing('p2'));
    await settle(tester);
    expect(h.state.unsavedCount, 0);
    expect(h.store.pingsBySession[first]!.map((p) => p.id), ['p1']);
    expect(h.store.pingsBySession[second]!.map((p) => p.id), ['p2']);
    await h.state.stopDrive();
    await drain(tester);
  });

  testWidgets('Try again on the idle strip saves what waited', (tester) async {
    final h = Harness();
    await h.pumpApp(tester);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    h.store.failAppend = true;
    h.engines.last.emit(silentPing('p1'));
    await settle(tester);
    await h.state.stopDrive();
    h.store.failAppend = false;
    stripFor(h.state, h.state.gpsHealth.value)!.action!();
    await settle(tester);
    expect(h.state.unsavedCount, 0);
    expect(h.store.pingsBySession.values.single.map((p) => p.id), ['p1']);
    await drain(tester);
  });
}
