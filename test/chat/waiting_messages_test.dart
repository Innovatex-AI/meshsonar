// Messages that waited on the radio while the phone was away: where they show in an open chat and how they alert.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alert_coordinator.dart';
import 'package:meshsonar/alerts/alert_prefs.dart';
import 'package:meshsonar/alerts/radio_queue_watch.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:meshsonar/chat/radio_history_book.dart';
import 'package:meshsonar/platform/local_notifications.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';

import '../alerts/fakes.dart';
import '../ui/chat/chat_kit.dart' show ChatKit, setSize;
import 'support.dart';

void main() {
  group('alerts', () {
    late Harness h;
    late FakeLocalNotifications n;
    late AlertCoordinator c;
    late DateTime now;
    Future<void> settle() => Future<void>.delayed(Duration.zero);
    Future<void> start({required bool foreground}) async {
      h = Harness();
      h.bob();
      n = FakeLocalNotifications(state: NotificationPermission.granted);
      now = DateTime(2026, 12, 24, 14);
      c = AlertCoordinator(notifications: n, prefs: AlertPrefs(), clock: () => now);
      await c.init();
      c.attachChat(h.service);
      c.setForeground(foreground);
      await settle();
    }

    Future<void> dm(int i, {bool backlog = true}) async {
      final s = h.clock.ms ~/ 1000;
      h.service.handleInbound(InboundDirectText(
          radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: s - 600 + i, text: 'm$i', linkUpMs: h.clock.ms - 1000, backlog: backlog));
      await settle();
    }

    test('thirty waiting messages: one sound, every one in the notification', () async {
      await start(foreground: false);
      for (var i = 0; i < 30; i++) {
        await dm(i);
      }
      expect(n.shown, hasLength(30));
      expect(n.shown.where((x) => !x.silent), hasLength(1));
      expect(n.shown.first.silent, isFalse);
      now = now.add(const Duration(minutes: 1));
      await dm(31, backlog: false);
      expect(n.shown.last.silent, isFalse, reason: 'a live message sounds as before');
    });

    test('in the app: one banner per conversation', () async {
      await start(foreground: true);
      for (var i = 0; i < 10; i++) {
        await dm(i);
      }
      expect(c.bannersShown, 1);
      await dm(11, backlog: false);
      expect(c.bannersShown, 2);
    });
  });

  test('a radio that hands over many more than 16 messages has the large queue: 60 waiting is no overflow', () {
    final q = RadioQueueWatch()..onDrained(60);
    expect(q.risk, QueueRisk.ok);
    expect((RadioQueueWatch()..onDrained(16)).risk, QueueRisk.overflowLikely);
  });

  group('a stored message from a slow clock', () {
    InboundDirectText waited(Harness h, int secsAgo, String text) => InboundDirectText(
        radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: h.clock.ms ~/ 1000 - secsAgo, text: text, linkUpMs: h.clock.ms - 1000, backlog: true);

    test('is not filed before the phone last left the radio, and keeps the queue order', () {
      final h = Harness()..bob();
      final left = h.clock.ms - 3600000;
      h.store.db.putSetting('link_end:$radioA', '$left');
      h.service.handleInbound(waited(h, 600, 'ten minutes ago'));
      h.service.handleInbound(waited(h, 2 * 86400, 'clock two days slow'));
      final msgs = h.store.messages.page(h.bobConv).messages;
      expect(msgs.map((m) => m.text), ['clock two days slow', 'ten minutes ago']);
      expect(msgs.first.tsLocalMs, greaterThanOrEqualTo(left));
      expect(msgs.first.tsSender, h.clock.ms ~/ 1000 - 2 * 86400, reason: 'the sender time is kept for Details');
    });

    test('nor before the last message that came in live (the app was closed without an end)', () {
      final h = Harness()..bob();
      final s = h.clock.ms ~/ 1000;
      h.service.handleInbound(InboundDirectText(radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: s, text: 'live'));
      h.clock.ms += 3600000;
      h.service.handleInbound(waited(h, 86400, 'slow'));
      expect(h.store.messages.page(h.bobConv).messages.map((m) => m.text), ['slow', 'live']);
    });
  });

  test('the same person over a second radio: the chat is in both lists and both badges', () {
    final h = Harness()..bob();
    final other = 'bb' * 32;
    InboundDirectText from(String radio, String text) =>
        InboundDirectText(radioId: radio, senderPrefix: bobKey.substring(0, 12), timestamp: h.clock.ms ~/ 1000, text: text);
    h.service.handleInbound(from(radioA, 'over A'));
    final msgs = h.store.messages;
    expect(msgs.conversations(radioId: other), isEmpty);
    expect(msgs.unreadMessageCount(radioId: other, nowMs: h.clock.ms), 0);
    h.service.handleInbound(from(other, 'over B'));
    for (final r in [radioA, other]) {
      expect(msgs.conversations(radioId: r).single.title, 'Bob', reason: r);
      expect(msgs.unreadConversationCount(radioId: r, nowMs: h.clock.ms), 1);
      expect(msgs.unreadMessageCount(radioId: r, nowMs: h.clock.ms), 2);
    }
    expect(msgs.markAllRead(other), [h.bobConv]);
    expect(msgs.unreadMessageCount(radioId: radioA, nowMs: h.clock.ms), 0);
  });

  test('a signed text from a sender not in the contacts yet is a room post', () {
    final h = Harness();
    h.service.handleInbound(InboundDirectText(
        radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: h.clock.ms ~/ 1000, text: 'welcome', txtType: 2, signerPrefix: 'a1b2c3d4'));
    final m = h.store.messages.page(ConvKey.room(bobKey.substring(0, 12))).messages.single;
    expect(m.convKind, ConvKind.room);
    expect(m.senderName, 'a1b2c3d4');
  });

  test('erasing all chats keeps the place in the radio history, so nothing comes back', () async {
    final h = Harness();
    h.store.db.putSetting('${ChatHistoryBook.settingPrefix}$radioA', '{"store":5,"high":9,"first":false,"pending":[],"read":{}}');
    await h.service.wipeAll();
    final b = h.service.historyBook(radioA);
    expect((b.storeId, await b.place()), (5, 10));
  });

  testWidgets('an open chat shows a waiting message where its time puts it', (tester) async {
    setSize(tester);
    final kit = ChatKit();
    kit.bob();
    void dm(String text, int secondsAgo, bool backlog) => kit.service.handleInbound(InboundDirectText(
        radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: kit.clockMs ~/ 1000 - secondsAgo, text: text, linkUpMs: kit.clockMs - 1000, backlog: backlog));
    dm('sent at noon', 3600, true);
    dm('live', 0, false);
    await tester.pumpWidget(MaterialApp(home: ConversationScreen(controller: kit.controller, convKey: ConvKey.dm(bobKey.substring(0, 12)))));
    await tester.pump();
    await tester.pump();
    dm('sent half an hour ago', 1800, true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    double y(String t) => tester.getTopLeft(find.textContaining(t, findRichText: true).first).dy;
    expect(y('sent at noon'), lessThan(y('sent half an hour ago')));
    expect(y('sent half an hour ago'), lessThan(y('live')));
    await tester.pumpWidget(const SizedBox());
    kit.dispose();
  });
}
