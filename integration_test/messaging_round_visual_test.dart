// Messaging round screenshots (Dec 12 2026, app 1.0.13): channel messages with "Direct" / "via N repeaters" under them
// (official MeshCore app v1.51 shows the hop count), and a DM that fails after all its tries: the in-app
// "Not delivered" banner while another screen is open, then the failed bubble with Try again. Simulated radio, debug only.
//
//   flutter test integration_test/messaging_round_visual_test.dart -d <udid>   (screenshot on each "SCREEN <name>")
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/radio/simulator.dart';
import 'package:meshsonar/ui/app.dart';

import 'chat_harness.dart';
import 'screens.dart';

final _hold = Duration(seconds: int.tryParse(Platform.environment['HOLD_SECONDS'] ?? '') ?? 25);

Future<void> hold(WidgetTester t, String name) async {
  await pumpFor(t, const Duration(milliseconds: 800));
  // ignore: avoid_print
  print('SCREEN $name');
  await pumpFor(t, _hold);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('messaging round screens', (t) async {
    await app.main();
    if (await waitFor(t, find.text('Skip'), timeout: const Duration(seconds: 10))) {
      for (var i = 0; i < 4; i++) {
        await t.tap(find.byKey(const Key('onboarding-next')));
        await pumpFor(t, const Duration(milliseconds: 600));
      }
    }
    // Build 77 (round 5 O1): the intro ends on "What MeshSonar collects"; Keep sharing closes it.
    if (await waitFor(t, find.byKey(const Key('telemetry-keep')), timeout: const Duration(seconds: 6))) {
      await t.tap(find.byKey(const Key('telemetry-keep')));
      await pumpFor(t, const Duration(seconds: 1));
    }
    expect(await waitFor(t, find.byWidgetPredicate((w) => w.key == const Key('shell-tabs') || w.key == const Key('shell-rail'))), isTrue);
    final keep = find.byKey(const Key('telemetry-keep'));
    if (await waitFor(t, keep, timeout: const Duration(seconds: 4))) {
      await t.tap(keep);
      await pumpFor(t, const Duration(seconds: 1));
    }
    final state = AppScope.of(t.element(find.byType(Scaffold).first));
    final scanner = state.services.simulatorScanner as SimulatedRadioScanner;
    expect(await state.connectSimulator(), isTrue);
    await pumpFor(t, const Duration(seconds: 3));
    // First connect of a radio asks for its antenna: keep the default and save.
    if (await waitFor(t, find.byKey(const Key('antenna-sheet')), timeout: const Duration(seconds: 6))) {
      final mount = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('mount-')).first;
      await t.tap(mount);
      await pumpFor(t, const Duration(milliseconds: 500));
      // Fill only what the form shows (a fresh install and a known radio differ).
      final height = find.byKey(const Key('antenna-height-field'));
      if (height.evaluate().isNotEmpty) {
        await t.ensureVisible(height);
        await t.enterText(height, '3');
      }
      final unknown = find.byKey(const Key('antenna-gain-unknown'));
      if (unknown.evaluate().isNotEmpty) {
        await t.ensureVisible(unknown);
        await t.tap(unknown);
        await pumpFor(t, const Duration(milliseconds: 500));
      }
      final save = find.byKey(const Key('antenna-save'));
      if (save.evaluate().isNotEmpty) {
        await t.ensureVisible(save);
        await t.tap(save);
        await pumpFor(t, const Duration(seconds: 1));
      }
    }
    while (find.byType(BottomSheet).evaluate().isNotEmpty) {
      await t.tapAt(const Offset(2, 2));
      await pumpFor(t, const Duration(seconds: 1));
    }
    await openShellTab(t, 'Chat');
    await pumpFor(t, const Duration(seconds: 2));

    final radio = scanner.lastTransport!;
    final ctl = ChatWiring.controller.value!;
    // 1. Channel with hop counts under incoming messages.
    radio.injectChannelMessage(0, 'Ann KE8ANN', 'Anyone near the water tower?', pathLen: 0);
    await pumpFor(t, const Duration(seconds: 2));
    radio.injectChannelMessage(0, 'Bob W8BOB', 'Heard you via the hospital repeater', pathLen: 2);
    await pumpFor(t, const Duration(seconds: 2));
    radio.injectChannelMessage(0, 'Cleo N8CLO', 'Same here, 3 hops out in Dublin', pathLen: 3);
    await pumpFor(t, const Duration(seconds: 4));
    final ch = ctl.conversationRows().firstWhere((r) => r.key.startsWith('c:'));
    await t.tap(find.text(ch.title).first);
    await pumpFor(t, const Duration(seconds: 3));
    await hideKeyboard(t);
    await hold(t, 'channel-hops');
    await popToRoots(t);
    await openShellTab(t, 'Chat');
    await pumpFor(t, const Duration(seconds: 2));

    // 2. DM that is never confirmed: all tries, then Not delivered.
    radio.injectDirectMessage('Ann KE8ANN', 'Where u putting it?');
    await pumpFor(t, const Duration(seconds: 4));
    final dm = ctl.conversationRows().firstWhere((r) => r.title == 'Ann KE8ANN');
    radio.dropAcks = true;
    final id = ctl.send(dm.key, 'On the water tower, north side.');
    await pumpFor(t, const Duration(seconds: 2));
    // stay on the chat list so the banner shows
    var failed = false;
    for (var i = 0; i < 300 && !failed; i++) {
      await pumpFor(t, const Duration(milliseconds: 500));
      failed = ctl.store.messages.page(dm.key, limit: 5).messages.any((m) => m.isOutgoing && m.state.name == 'failed');
      if (failed) break;
    }
    // ignore: avoid_print
    print('DM_FAILED $failed id=$id');
    await pumpFor(t, const Duration(milliseconds: 600));
    // ignore: avoid_print
    print('SCREEN dm-not-delivered-banner');
    await pumpFor(t, const Duration(seconds: 4));
    await t.tap(find.text('Ann KE8ANN').first);
    await pumpFor(t, const Duration(seconds: 3));
    await hideKeyboard(t);
    await hold(t, 'dm-failed-try-again');
    // ignore: avoid_print
    print('VERIFY_DONE');
  });
}
