// 1.0.10 message deletion, end to end on the real app with the simulated radio (companion frames through the same link,
// MessageSync and ChatService as a real radio): long-press menu with Delete and Select, select mode, the confirm sheet, the
// toast, then the same messages handed to the phone again (a sender's next try / the radio inbox after a dropped link:
// same timestamp and text) must NOT come back. Prints SCREEN <name> for scripts/verify_sim.sh (HARNESS=1) and STEPFAIL on a
// broken check. Debug builds only.
//
//   HARNESS=1 FLOW_TEST=integration_test/message_delete_visual_test.dart scripts/verify_sim.sh <worktree>
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/radio/simulator.dart';
import 'package:meshsonar/ui/app.dart';

import 'screens.dart';

final _hold = Duration(seconds: int.tryParse(Platform.environment['HOLD_SECONDS'] ?? '') ?? 6);

Future<void> hold(WidgetTester t, String name) async {
  await pumpFor(t, const Duration(milliseconds: 900));
  // ignore: avoid_print
  print('SCREEN $name');
  await pumpFor(t, _hold);
}

void check(bool ok, String what) {
  // ignore: avoid_print
  print(ok ? 'CHECK ok $what' : 'STEPFAIL $what');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('delete messages', (t) async {
    await app.main();
    if (await waitFor(t, find.text('Skip'), timeout: const Duration(seconds: 10))) {
      for (var i = 0; i < 4; i++) {
        await t.tap(find.byKey(const Key('onboarding-next')));
        await pumpFor(t, const Duration(milliseconds: 600));
      }
    }
    for (var i = 0; i < 2; i++) {
      final keep = find.byKey(const Key('telemetry-keep'));
      if (await waitFor(t, keep, timeout: const Duration(seconds: 5))) {
        await t.tap(keep);
        await pumpFor(t, const Duration(seconds: 1));
      }
    }
    expect(await waitFor(t, find.byWidgetPredicate((w) => w.key == const Key('shell-tabs') || w.key == const Key('shell-rail'))), isTrue);
    final state = AppScope.of(t.element(find.byType(Scaffold).first));
    final scanner = state.services.simulatorScanner as SimulatedRadioScanner;
    expect(await state.connectSimulator(), isTrue);
    await pumpFor(t, const Duration(seconds: 3));
    if (await waitFor(t, find.byKey(const Key('antenna-sheet')), timeout: const Duration(seconds: 6))) {
      final mount = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('mount-')).first;
      await t.tap(mount);
      await pumpFor(t, const Duration(milliseconds: 500));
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
    final base = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 - 600;
    final lines = [
      ('Maya', 'Net check-in at 8, anyone near the bridge?'),
      ('Sam W8SAM', 'Test 1 2 3'),
      ('Sam W8SAM', 'Test again, ignore'),
      ('Ann KE8ANN', 'Here. Signal is great from the north side tonight.'),
      ('Maya', 'Thanks all. Starting the roll call in 5.'),
    ];
    for (var i = 0; i < lines.length; i++) {
      radio.injectChannelMessage(0, lines[i].$1, lines[i].$2, timestamp: base + i * 30);
      await pumpFor(t, const Duration(milliseconds: 300));
    }
    radio.injectDirectMessage('Ann KE8ANN', 'Are you bringing the long antenna tonight?', timestamp: base + 200);
    radio.injectDirectMessage('Ann KE8ANN', 'wrong chat sorry', timestamp: base + 210);
    await pumpFor(t, const Duration(seconds: 4));

    final ctl = ChatWiring.controller.value!;
    final public = ctl.store.channels.list(ctl.radioId!).firstWhere((c) => c.name == 'Public');
    ChatMessage byText(String conv, String text) => ctl.store.messages.page(conv, limit: 200).messages.firstWhere((m) => m.text == text);
    bool has(String conv, String text) => ctl.store.messages.page(conv, limit: 200).messages.any((m) => m.text == text);

    await t.tap(find.text('Public').first);
    await pumpFor(t, const Duration(seconds: 2));
    await hold(t, 'del-01-thread');

    // Long-press: the iOS context menu with Select and Delete.
    final test1 = byText(public.convKey, 'Test 1 2 3');
    await t.longPress(find.text('Test 1 2 3'));
    await pumpFor(t, const Duration(seconds: 1));
    check(find.byKey(Key('menu-delete-${test1.id}')).evaluate().isNotEmpty, 'long-press menu has Delete');
    check(find.byKey(Key('menu-select-${test1.id}')).evaluate().isNotEmpty, 'long-press menu has Select');
    await hold(t, 'del-02-menu');

    await t.tap(find.byKey(Key('menu-select-${test1.id}')));
    await pumpFor(t, const Duration(seconds: 1));
    final again = byText(public.convKey, 'Test again, ignore');
    await t.tap(find.byKey(Key('select-tick-${again.id}')));
    await pumpFor(t, const Duration(milliseconds: 600));
    check(find.text('2 selected').evaluate().isNotEmpty, 'select mode counts 2');
    await hold(t, 'del-03-select');

    await t.tap(find.byKey(const Key('select-delete')));
    await pumpFor(t, const Duration(seconds: 1));
    check(find.text('Delete 2 messages?').evaluate().isNotEmpty, 'delete asks first');
    await hold(t, 'del-04-confirm');

    await t.tap(find.byKey(const Key('delete-selected-confirm')));
    await pumpFor(t, const Duration(milliseconds: 700));
    check(!has(public.convKey, 'Test 1 2 3') && !has(public.convKey, 'Test again, ignore'), 'both deleted');
    await hold(t, 'del-05-deleted');

    // The same two messages reach the phone again (same sender time and text), as from a dropped link or a retry.
    radio.injectChannelMessage(0, 'Sam W8SAM', 'Test 1 2 3', timestamp: base + 30);
    radio.injectChannelMessage(0, 'Sam W8SAM', 'Test again, ignore', timestamp: base + 60);
    radio.injectChannelMessage(0, 'Maya', 'New one after the delete', timestamp: base + 400);
    await pumpFor(t, const Duration(seconds: 5));
    check(!has(public.convKey, 'Test 1 2 3') && !has(public.convKey, 'Test again, ignore'), 'deleted channel messages stay deleted after the radio hands them out again');
    check(has(public.convKey, 'New one after the delete'), 'a new message still arrives');
    await hold(t, 'del-06-after-redelivery');

    await t.pageBack();
    await pumpFor(t, const Duration(seconds: 1));
    await t.tap(find.text('Ann KE8ANN').first);
    await pumpFor(t, const Duration(seconds: 2));
    final dm = ctl.conversationRows().firstWhere((r) => r.title == 'Ann KE8ANN');
    final wrong = byText(dm.key, 'wrong chat sorry');
    await t.longPress(find.text('wrong chat sorry'));
    await pumpFor(t, const Duration(seconds: 1));
    await hold(t, 'del-07-dm-menu');
    await t.tap(find.byKey(Key('menu-delete-${wrong.id}')));
    await pumpFor(t, const Duration(milliseconds: 700));
    check(!has(dm.key, 'wrong chat sorry'), 'DM deleted');
    await hold(t, 'del-08-dm-deleted');
    radio.injectDirectMessage('Ann KE8ANN', 'wrong chat sorry', timestamp: base + 210); // her radio's next try
    await pumpFor(t, const Duration(seconds: 5));
    check(!has(dm.key, 'wrong chat sorry'), 'deleted DM stays deleted after a retry');
    await hold(t, 'del-09-dm-after-retry');
    // ignore: avoid_print
    print('VERIFY_DONE');
  });
}
