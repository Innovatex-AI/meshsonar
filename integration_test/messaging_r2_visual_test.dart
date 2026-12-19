// Messaging plan r2 (app 1.0.22) on a real simulator, simulated radio, debug only. One SCREEN per item Andy checks:
// the one Chats list with Pinned / Chats sections, the filter menu, the compose menu, a channel thread (names above,
// avatars beside the last bubble, time inside each bubble, repeat count on mine), a direct message that is delivered
// and one that failed (red bubble with the retry arrow), the long-press sheet, Details, the composer near its limit,
// the "+" menu, the room bottom, Settings > Messages > Chat options and Tools with MeshTrack and the wardrive channel.
//
//   FLOW_TEST=integration_test/messaging_r2_visual_test.dart scripts/verify_sim.sh <worktree>
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/radio/simulator.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';

import 'chat_harness.dart';
import 'screens.dart';

final _hold = Duration(seconds: int.tryParse(Platform.environment['HOLD_SECONDS'] ?? '') ?? 4);

Future<void> hold(WidgetTester t, String name) async {
  await pumpFor(t, const Duration(milliseconds: 900));
  print('SCREEN $name');
  await pumpFor(t, _hold);
}

Future<void> back(WidgetTester t) async {
  await popToRoots(t);
  await toTab(t, AppTab.chat);
  await pumpFor(t, const Duration(seconds: 1));
}

/// Closes the open menu with Escape (the dismiss key every popup and menu route honours), so nothing behind it is tapped,
/// no route but the menu's is popped, and Android's system back never sends the app away. [inside] is an item of the menu;
/// a note says so when the menu is still up afterwards.
Future<void> closeMenu(WidgetTester t, Finder inside) async {
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await pumpFor(t, const Duration(seconds: 1));
  if (inside.hitTestable().evaluate().isNotEmpty) note('menu still open after Escape');
}

Future<void> toTab(WidgetTester t, AppTab tab) async {
  ShellController.active!.select(tab);
  await pumpFor(t, const Duration(seconds: 1));
}

/// Opens a conversation by tapping its row (by key, never a title that may also be in a header).
Future<void> openRow(WidgetTester t, String convKey) async {
  final row = find.byKey(ValueKey('row-$convKey'));
  if (!await waitFor(t, row, timeout: const Duration(seconds: 6))) throw StateError('no row for $convKey');
  await t.ensureVisible(row.first);
  await pumpFor(t, const Duration(milliseconds: 500));
  await t.tap(row.first);
  await pumpFor(t, const Duration(seconds: 3));
  if (find.byKey(const Key('composer-field')).evaluate().isEmpty && find.byKey(const Key('room-bottom-login')).evaluate().isEmpty) {
    throw StateError('the thread for $convKey did not open');
  }
}

Future<void> longPress(WidgetTester t, Finder f) async {
  final g = await t.startGesture(t.getCenter(f));
  await pumpFor(t, const Duration(milliseconds: 1200));
  await g.up();
  await pumpFor(t, const Duration(seconds: 1));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('messaging r2 screens', (t) async {
    await runHarness('messaging-r2', () async {
      await app.main();
      if (await waitFor(t, find.text('Skip'), timeout: const Duration(seconds: 10))) {
        for (var i = 0; i < 4; i++) {
          await t.tap(find.byKey(const Key('onboarding-next')));
          await pumpFor(t, const Duration(milliseconds: 600));
        }
      }
      if (await waitFor(t, find.byKey(const Key('telemetry-keep')), timeout: const Duration(seconds: 6))) {
        await t.tap(find.byKey(const Key('telemetry-keep')));
        await pumpFor(t, const Duration(seconds: 1));
      }
      expect(await waitFor(t, find.byWidgetPredicate((w) => w.key == const Key('shell-tabs') || w.key == const Key('shell-rail'))), isTrue);
      final state = AppScope.of(t.element(find.byType(Scaffold).first));
      final scanner = state.services.simulatorScanner as SimulatedRadioScanner;
      expect(await state.connectSimulator(), isTrue);
      await pumpFor(t, const Duration(seconds: 3));
      await closeAntennaSheet(t);
      // The first connect of a radio opens "Set up MeshSonar": Not now.
      if (await waitFor(t, find.byKey(const Key('setup-later')), timeout: const Duration(seconds: 8))) {
        await t.tap(find.byKey(const Key('setup-later')));
        await pumpFor(t, const Duration(seconds: 2));
      }
      await closeAntennaSheet(t, wait: const Duration(seconds: 2));
      await toTab(t, AppTab.chat);
      await pumpFor(t, const Duration(seconds: 2));

      final radio = scanner.lastTransport!;
      final ctl = ChatWiring.controller.value!;
      final rid = ctl.radioId!;

      // Traffic: a channel conversation, two people, a room advert.
      radio.injectChannelMessage(0, 'Ann KE8ANN', 'Anyone near the water tower?', pathLen: 0);
      await pumpFor(t, const Duration(seconds: 2));
      radio.injectChannelMessage(0, 'Ann KE8ANN', 'Heading there in ten minutes.', pathLen: 0);
      await pumpFor(t, const Duration(seconds: 2));
      radio.injectChannelMessage(0, 'Bob W8BOB', 'Heard you via the hospital repeater', pathLen: 2);
      await pumpFor(t, const Duration(seconds: 2));
      radio.injectChannelMessage(0, 'Cleo N8CLO', '@[Ann KE8ANN] see https://meshsonar.com for the map', pathLen: 3);
      await pumpFor(t, const Duration(seconds: 2));
      radio.injectDirectMessage('Bob W8BOB', 'Are you on the net tonight?');
      await pumpFor(t, const Duration(seconds: 2));
      radio.injectNewAdvert('Lounge', type: 3, lat: 40.1, lon: -83.0);
      await pumpFor(t, const Duration(seconds: 3));

      // Pin the person so the list shows both sections.
      final dan = ctl.conversationRows().firstWhere((r) => r.title == 'Bob W8BOB');
      ctl.service.setPinned(rid, dan.key, true);
      await pumpFor(t, const Duration(seconds: 2));
      await hold(t, 'chats-list');

      // Filter menu and compose menu.
      if (await tapFirstOf(t, ['chat-filter'])) {
        await hold(t, 'chats-filter-menu');
        await closeMenu(t, find.text('Unread'));
      } else {
        note('no chat-filter button');
      }
      if (await tapFirstOf(t, ['chat-new'])) {
        await hold(t, 'chats-compose-menu');
        await closeMenu(t, find.byKey(const Key('compose-new-chat')));
      } else {
        note('no compose button');
      }
      await popToRoots(t);
      await toTab(t, AppTab.chat);

      // Channel thread; then one of mine with a repeat heard.
      final pub = ctl.conversationRows().firstWhere((r) => r.title == 'Public');
      await openRow(t, pub.key);
      await pumpFor(t, const Duration(seconds: 3));
      await hideKeyboard(t);
      await hold(t, 'channel-thread');
      await t.enterText(find.byKey(const Key('composer-field')), 'On my way, 10 minutes out.');
      await pumpFor(t, const Duration(milliseconds: 600));
      await t.tap(find.byKey(const Key('composer-send')));
      await answerAlertsPrePrompt(t);
      await hideKeyboard(t);
      final repeats = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('repeats-'));
      if (!await waitFor(t, repeats, timeout: const Duration(seconds: 12))) note('no repeat chip on my channel message (no simulated repeater heard it)');
      await hold(t, 'channel-thread-mine');

      // The composer near its limit: the counter shows.
      await t.tap(find.byKey(const Key('composer-field')));
      await pumpFor(t, const Duration(milliseconds: 600));
      await t.enterText(find.byKey(const Key('composer-field')), 'Testing the counter ' * 6);
      await pumpFor(t, const Duration(seconds: 1));
      final counter = find.byKey(const Key('composer-counter'));
      note(counter.evaluate().isEmpty ? 'counter NOT shown' : 'counter shows ${(t.widget<Text>(counter)).data}');
      await hold(t, 'composer-counter');
      await t.enterText(find.byKey(const Key('composer-field')), 'Testing the counter ' * 8);
      await pumpFor(t, const Duration(seconds: 1));
      note(counter.evaluate().isEmpty ? 'over: counter NOT shown' : 'over: counter shows ${(t.widget<Text>(counter)).data}');
      await hold(t, 'composer-over-limit');
      await t.enterText(find.byKey(const Key('composer-field')), '');
      await hideKeyboard(t);

      // "+" menu.
      if (await tapFirstOf(t, ['composer-plus'])) {
        await hold(t, 'composer-plus-menu');
        await closeMenu(t, find.byKey(const Key('composer-quick')));
      }

      // Long-press sheet, then Details.
      final bubble = find.text('Heard you via the hospital repeater');
      if (bubble.evaluate().isNotEmpty) {
        await longPress(t, bubble.first);
        await hold(t, 'message-sheet');
        if (await tapFirstOf(t, ['act-details'])) {
          await pumpFor(t, const Duration(seconds: 2));
          await hold(t, 'message-details');
        }
      } else {
        print('STEPFAIL message-sheet: the bubble was not on screen');
      }
      await back(t);

      // Direct message: one delivered, one that fails.
      await openRow(t, dan.key);
      await pumpFor(t, const Duration(seconds: 2));
      await t.enterText(find.byKey(const Key('composer-field')), 'Yes, at 8.');
      await pumpFor(t, const Duration(milliseconds: 600));
      await t.tap(find.byKey(const Key('composer-send')));
      await pumpFor(t, const Duration(seconds: 8));
      radio.dropAcks = true;
      final failId = ctl.send(dan.key, 'Bringing the spare antenna.');
      var failed = false;
      for (var i = 0; i < 360 && !failed; i++) {
        await pumpFor(t, const Duration(milliseconds: 500));
        failed = ctl.store.messages.page(dan.key, limit: 5).messages.any((m) => m.isOutgoing && m.state == MessageState.failed);
      }
      radio.dropAcks = false;
      print('DM_FAILED $failed id=$failId');
      await hideKeyboard(t);
      await hold(t, 'dm-thread-delivered-and-failed');
      await back(t);
      await hold(t, 'chats-list-failed-mark');

      // Room: the row says Tap to log in; the thread's bottom offers Log in.
      // A room with no messages yet has no Chats row (rows are conversations); open it the way the Contacts tab does.
      final lounge = ctl.store.contacts.list(rid).where((c) => c.displayName == 'Lounge').firstOrNull;
      if (lounge != null) {
        unawaited(ConversationScreen.open(t.element(find.byKey(const Key('chat-new'))),
            controller: ctl, convKey: ConvKey.room(lounge.prefix), title: lounge.displayName));
        await pumpFor(t, const Duration(seconds: 2));
        if (!await waitFor(t, find.byKey(const Key('room-bottom-login')), timeout: const Duration(seconds: 6))) {
          note('room thread shows no Log in bottom');
        }
        await hold(t, 'room-thread-login');
        await back(t);
      } else {
        note('no Lounge contact (the simulated advert did not make a contact)');
      }

      // Settings > Messages > Chat options.
      await toTab(t, AppTab.more);
      await pumpFor(t, const Duration(seconds: 1));
      // Settings lists its sections; Messages (id notifications) opens a page with Chat options on it.
      if (!await tapFirstOf(t, ['section-nav-notifications'])) throw StateError('Settings has no Messages section');
      await pumpFor(t, const Duration(seconds: 1));
      await hold(t, 'settings-messages');
      final opts = find.byKey(const Key('page-chat-options'));
      for (var i = 0; i < 25 && opts.hitTestable().evaluate().isEmpty; i++) {
        await t.dragFrom(const Offset(200, 600), const Offset(0, -300));
        await pumpFor(t, const Duration(milliseconds: 500));
      }
      if (opts.evaluate().isEmpty) throw StateError('Settings has no Chat options row');
      await t.ensureVisible(opts);
      await pumpFor(t, const Duration(milliseconds: 500));
      await t.tap(opts);
      await pumpFor(t, const Duration(seconds: 2));
      await hold(t, 'settings-chat-options');
      await popToRoots(t);

      // Tools: MeshTrack and the wardrive channel rows.
      await toTab(t, AppTab.tools);
      await pumpFor(t, const Duration(seconds: 1));
      final wd = find.byKey(const Key('tools-wardrive-traffic'));
      if (await waitFor(t, wd, timeout: const Duration(seconds: 4))) await t.ensureVisible(wd);
      await hold(t, 'tools-rows');
    });
  });
}
