// The thread (messaging plan r2, 4.2 to 4.9; MeshCore One's ChatConversationView), widget by widget:
//   header, bubbles and their time, the sender-clock rule, status icons and the red failed bubble, taps, the message sheet,
//   the "New messages" line and the opening position, the scroll button, the read rule, the composer (limits, offline,
//   "+", quick messages, Return), the room bottom, reactions on display, link previews.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/app/room_sessions.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/quick_replies.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:meshsonar/chat/reactions.dart' show reactionHash;
import 'package:meshsonar/core/link_preview_fetch.dart';
import 'package:meshsonar/radio/claim_radio.dart' show RemoteLogin;
import 'package:meshsonar/ui/chat/composer.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';
import 'package:meshsonar/ui/chat/link_preview.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart' show dismissAppToast;

import 'chat_kit.dart';

const roomKey = 'e0e0000000000000000000000000000000000000000000000000000000000001';

void main() {
  late ChatKit kit;
  setUp(() => kit = ChatKit());
  tearDown(() {
    dismissAppToast();
    LinkPreviews.instance.reset();
    kit.dispose();
  });

  Future<void> open(WidgetTester tester, String convKey, {RoomSessions? rooms, String? anchor, TargetPlatform platform = TargetPlatform.iOS}) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.light().copyWith(platform: platform),
      home: ConversationScreen(controller: kit.controller, convKey: convKey, rooms: rooms, anchorMessageId: anchor),
    ));
    await tester.pump();
    await tester.pump();
  }

  void dmFromBob(String text, {int? ts}) => kit.service.handleInbound(
      InboundDirectText(radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: ts ?? kit.clockMs ~/ 1000, text: text, snr: 6, pathLen: 1));

  ChatMessage newest(String convKey) => kit.service.page(convKey).messages.first;

  // ------------------------------------------------------------------ header

  group('header', () {
    testWidgets('a DM: name and the route line ("Flood", "Direct", "Direct · 2 hops"); one Search button; no menu', (tester) async {
      setSize(tester);
      kit.bob();
      final key = ConvKey.dm(bobKey);
      await open(tester, key);
      expect(tester.widget<Text>(find.byKey(const Key('conv-subtitle'))).data, 'Flood');
      expect(find.byKey(const Key('conv-search-button')), findsOneWidget);
      expect(find.byKey(const Key('conv-menu-button')), findsNothing, reason: 'Mute, Pin and Delete live in Info and on the list row');
      kit.store.contacts.upsert(kit.store.contacts.get(radioA, bobKey)!.copyWith(outPathLen: 0));
      kit.controller.refresh();
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('conv-subtitle'))).data, 'Direct');
      kit.store.contacts.upsert(kit.store.contacts.get(radioA, bobKey)!.copyWith(outPathLen: 2));
      kit.controller.refresh();
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('conv-subtitle'))).data, 'Direct · 2 hops');
      expect(tester.getSize(find.byKey(const Key('conv-title'))).height, greaterThanOrEqualTo(44));
    });

    testWidgets('a channel shows its region, or nothing', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio', region: 'us-oh');
      await open(tester, ch.convKey);
      expect(tester.widget<Text>(find.byKey(const Key('conv-subtitle'))).data, 'us-oh');
      final plain = await kit.channel(2, 'Plain');
      await open(tester, plain.convKey);
      expect(find.byKey(const Key('conv-subtitle')), findsNothing);
    });

    testWidgets('Search replaces the bar with a field; a hit lands on its message', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      for (var i = 0; i < 60; i++) {
        kit.clockMs += 1000;
        kit.incoming(ch, 'Ann', i == 5 ? 'the needle' : 'hay $i', ts: kit.clockMs ~/ 1000);
      }
      await open(tester, ch.convKey);
      await tester.tap(find.byKey(const Key('conv-search-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('conv-search-field')), 'needle');
      await tester.pumpAndSettle();
      final hit = kit.store.messages.search('needle').single;
      await tester.tap(find.byKey(Key('conv-result-${hit.id}')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(Key('bubble-${hit.id}')), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });
  });

  // ------------------------------------------------------------------ bubbles and time

  group('bubbles', () {
    testWidgets('no tail: radius 16 on every corner; the time is inside the bubble; the name above the first of a run', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'good morning everyone');
      kit.clockMs += 60000;
      kit.incoming(ch, 'Ann', 'anyone on 910?');
      await open(tester, ch.convKey);
      final msgs = kit.service.page(ch.convKey).messages;
      final box = tester.widget<Container>(find.byKey(Key('bubble-${msgs.first.id}')));
      expect((box.decoration! as BoxDecoration).borderRadius, BorderRadius.circular(16));
      expect(find.descendant(of: find.byKey(Key('bubble-${msgs.first.id}')), matching: find.byKey(Key('time-${msgs.first.id}'))), findsOneWidget);
      expect(find.text('Ann'), findsOneWidget, reason: 'one name per run');
      expect(find.byKey(Key('avatar-${msgs.first.id}')), findsOneWidget, reason: 'the avatar beside the last bubble of the run');
      expect(find.byKey(Key('avatar-${msgs.last.id}')), findsNothing);
      expect(find.byKey(const Key('day-line')), findsOneWidget);
      expect(find.byKey(const Key('info-strip')), findsNothing);
    });

    testWidgets('the sender\'s time is shown; a clearly wrong clock shows the receive time with the adjusted icon', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      final sentAt = DateTime.fromMillisecondsSinceEpoch(kit.clockMs - 40 * 60000);
      kit.incoming(ch, 'Ann', 'from the past hour', ts: sentAt.millisecondsSinceEpoch ~/ 1000);
      kit.clockMs += 1000;
      kit.incoming(ch, 'Bob', 'clock in 1970', ts: 1000);
      await open(tester, ch.convKey);
      final msgs = kit.service.page(ch.convKey).messages;
      final good = msgs.firstWhere((m) => m.text == 'from the past hour');
      final bad = msgs.firstWhere((m) => m.text == 'clock in 1970');
      final t = tester.widget<Text>(find.byKey(Key('time-${good.id}'))).data!;
      expect(t, contains(sentAt.minute.toString().padLeft(2, '0')), reason: 'the sender time, 40 minutes before arrival');
      expect(find.byKey(Key('adjusted-${good.id}')), findsNothing);
      expect(find.byKey(Key('adjusted-${bad.id}')), findsOneWidget);
    });

    testWidgets('a tap on a bubble does nothing', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'hello');
      await open(tester, ch.convKey);
      await tester.tap(find.byKey(Key('bubble-${newest(ch.convKey).id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('message-sheet')), findsNothing);
      expect(find.byKey(const Key('info-strip')), findsNothing);
    });

    testWidgets('links and mentions render; a mention of me is highlighted; links are their own focus nodes', (tester) async {
      setSize(tester);
      final handle = tester.ensureSemantics();
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'see https://meshsonar.com/channels and @[Me] hi');
      await open(tester, ch.convKey);
      expect(find.textContaining('@Me', findRichText: true), findsOneWidget);
      expect(find.textContaining('https://meshsonar.com/channels', findRichText: true), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Link, https://meshsonar.com/channels')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Ann, see https')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a received MeshSonar photo link is a plain link, not a picture (D4)', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'look https://meshsonar.com/p/k3Xq9TzA');
      await open(tester, ch.convKey);
      expect(find.textContaining('https://meshsonar.com/p/k3Xq9TzA', findRichText: true), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('reactions others sent: up to 3 pills, then "+n"; a reaction is never a text bubble', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'Hello mesh', ts: 1733400000);
      final target = newest(ch.convKey);
      final h = reactionHash(target.text, target.tsSender);
      var who = 0;
      for (final e in ['👍', '❤️', '😂', '😮', '🙏']) {
        kit.clockMs += 1000;
        kit.incoming(ch, 'P${who++}', '@[Ann]$e\n$h');
      }
      await open(tester, ch.convKey);
      expect(find.byKey(Key('reaction-${target.id}-👍')), findsOneWidget);
      expect(find.byKey(Key('reaction-${target.id}-😂')), findsOneWidget);
      expect(find.byKey(Key('reaction-${target.id}-😮')), findsNothing);
      expect(find.byKey(Key('reaction-more-${target.id}')), findsOneWidget);
      expect(find.text('+2'), findsOneWidget);
      expect(find.textContaining(h, findRichText: true), findsNothing);
    });
  });

  // ------------------------------------------------------------------ status and the failed bubble

  group('status icons', () {
    testWidgets('a DM: spinner while sending, "n/m" on a later try, a tick when delivered; no words in the thread', (tester) async {
      setSize(tester);
      kit.bob();
      await kit.connect();
      final key = ConvKey.dm(bobKey);
      final m = kit.service.send(radioId: radioA, convKey: key, text: 'hi');
      await open(tester, key);
      expect(find.descendant(of: find.byKey(Key('status-${m.id}')), matching: find.byType(CupertinoActivityIndicator)), findsOneWidget);
      expect(find.textContaining('Waiting'), findsNothing);
      expect(find.text('Sending'), findsNothing, reason: 'icons only; the words are for VoiceOver');
      await tester.runAsync(() => kit.service.pump());
      kit.clockMs += 6000;
      await tester.runAsync(() => kit.service.pump());
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(Key('tries-${m.id}'))).data, '2/8');
      kit.service.handleInbound(InboundAck(radioId: radioA, ackCode: kit.store.messages.get(m.id)!.expectedAck!));
      await tester.pump();
      expect(find.byKey(Key('tries-${m.id}')), findsNothing);
      expect(find.byKey(Key('status-${m.id}')), findsOneWidget);
      expect(find.descendant(of: find.byKey(Key('status-${m.id}')), matching: find.byType(CupertinoActivityIndicator)), findsNothing);
    });

    testWidgets('a channel message: a tick once the radio took it, and the repeat chip with the count', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      await kit.connect();
      final m = kit.service.send(radioId: radioA, convKey: ch.convKey, text: 'net at 8');
      await tester.runAsync(() => kit.service.pump());
      kit.store.messages.update(m.id, state: MessageState.heard, repeatsHeard: 3);
      await open(tester, ch.convKey);
      expect(find.byKey(Key('status-${m.id}')), findsOneWidget);
      expect(find.byKey(Key('repeats-${m.id}')), findsOneWidget);
      expect(find.descendant(of: find.byKey(Key('repeats-${m.id}')), matching: find.text('3')), findsOneWidget);
    });

    testWidgets('failed: a red bubble with the retry arrow; offline it is refused; online it is the same bubble sent again', (tester) async {
      setSize(tester);
      kit.bob();
      final key = ConvKey.dm(bobKey);
      await kit.connect();
      final m = kit.service.send(radioId: radioA, convKey: key, text: 'hi');
      kit.service.cancel(m.id);
      kit.store.messages.update(m.id, state: MessageState.failed, failReason: FailReason.noAck);
      await open(tester, key);
      final box = tester.widget<Container>(find.byKey(Key('bubble-${m.id}')));
      expect((box.decoration! as BoxDecoration).color!.a, closeTo(0.8, 0.01));
      expect(find.byKey(Key('retry-${m.id}')), findsOneWidget);
      kit.sink.connected = false;
      await tester.tap(find.byKey(Key('retry-${m.id}')));
      await tester.pump();
      expect(kit.store.messages.get(m.id)!.state, MessageState.failed, reason: 'refused while the radio is not connected');
      kit.sink.connected = true;
      await tester.tap(find.byKey(Key('retry-${m.id}')));
      await tester.pump();
      expect(kit.store.messages.get(m.id)!.state, MessageState.queued);
      expect(kit.service.page(key).messages, hasLength(1), reason: 'the same bubble');
      await tester.pump(const Duration(seconds: 4)); // the toast
    });
  });

  // ------------------------------------------------------------------ the message sheet

  group('message sheet', () {
    Future<List<String>> itemsFor(WidgetTester tester, ChatMessage m) async {
      await tester.longPress(find.byKey(Key('bubble-${m.id}')));
      await settle(tester);
      final out = [
        for (final id in ['reply', 'sendAgain', 'cancel', 'copy', 'details', 'block', 'delete', 'react', 'select', 'pathMap'])
          if (find.byKey(Key('act-$id')).evaluate().isNotEmpty) id,
      ];
      await tester.tap(find.text('Cancel').last);
      await settle(tester);
      return out;
    }

    testWidgets('a received DM: Reply, Copy, Details, Delete (no React, no Select)', (tester) async {
      setSize(tester);
      kit.bob();
      dmFromBob('hello there');
      final key = ConvKey.dm(bobKey);
      await open(tester, key);
      expect(await itemsFor(tester, newest(key)), ['reply', 'copy', 'details', 'delete']);
    });

    testWidgets('a received channel message opens who wrote it; a sent one: Send again, Copy, Details, Delete', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'hello');
      await kit.connect();
      final mine = kit.service.send(radioId: radioA, convKey: ch.convKey, text: 'mine');
      await tester.runAsync(() => kit.service.pump());
      await open(tester, ch.convKey);
      final theirs = kit.service.page(ch.convKey).messages.firstWhere((m) => !m.isOutgoing);
      await tester.longPress(find.byKey(Key('bubble-${theirs.id}')));
      await settle(tester);
      for (final id in ['message', 'add', 'mention', 'reply', 'copy', 'map', 'info', 'block', 'delete']) {
        expect(find.byKey(Key('sender-$id')), findsOneWidget, reason: id);
      }
      Navigator.of(tester.element(find.byKey(const Key('sender-sheet')))).pop();
      await settle(tester);
      expect(await itemsFor(tester, kit.store.messages.get(mine.id)!), ['sendAgain', 'copy', 'details', 'delete']);
    });

    testWidgets('a DM still being tried: Cancel sending, not Send again', (tester) async {
      setSize(tester);
      kit.bob();
      await kit.connect();
      final key = ConvKey.dm(bobKey);
      final m = kit.service.send(radioId: radioA, convKey: key, text: 'hi');
      await tester.runAsync(() => kit.service.pump());
      await open(tester, key);
      await tester.longPress(find.byKey(Key('bubble-${m.id}')));
      await settle(tester);
      expect(find.byKey(const Key('act-cancel')), findsOneWidget);
      expect(find.byKey(const Key('act-sendAgain')), findsNothing);
      await tester.tap(find.byKey(const Key('act-cancel')));
      await settle(tester, 40);
      expect(kit.store.messages.get(m.id)!.failReason, FailReason.cancelled);
    });

    testWidgets('Reply puts @[Name] and the start of the message in the box; Block hides them and Undo brings them back', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'hello');
      await open(tester, ch.convKey);
      await tester.longPress(find.byKey(Key('bubble-${newest(ch.convKey).id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sender-reply')));
      await tester.pumpAndSettle();
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('composer-field'))).controller!.text, '@[Ann] “hello” ');
      await tester.longPress(find.byKey(Key('bubble-${newest(ch.convKey).id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sender-block')));
      await tester.pumpAndSettle();
      expect(kit.service.blockedSenders.isBlocked('Ann'), isTrue);
      expect(find.text('hello'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(kit.service.blockedSenders.isBlocked('Ann'), isFalse);
      expect(find.text('hello'), findsOneWidget);
    });
  });

  // ------------------------------------------------------------------ opening, the New messages line, the scroll button

  group('opening and scrolling', () {
    testWidgets('no unread: opens at the bottom (the newest message on screen)', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      for (var i = 0; i < 60; i++) {
        kit.clockMs += 1000;
        kit.incoming(ch, 'Ann', 'line $i', ts: kit.clockMs ~/ 1000);
      }
      kit.service.markRead(ch.convKey);
      await open(tester, ch.convKey);
      await tester.pump();
      expect(find.textContaining('line 59', findRichText: true), findsOneWidget);
      final y = tester.getBottomLeft(find.textContaining('line 59', findRichText: true)).dy;
      expect(y, lessThan(844));
      expect(find.byKey(const Key('unread-marker')), findsNothing);
      expect(find.byKey(const Key('conv-jump')), findsNothing);
    });

    for (final (unread, tall) in [(3, false), (40, false), (40, true)]) {
      testWidgets('$unread unread${tall ? ' (long rows)' : ''}: opens with the "New messages" line on screen, above the first unread', (tester) async {
        setSize(tester);
        final ch = await kit.channel(1, 'Ohio');
        for (var i = 0; i < 80; i++) {
          kit.clockMs += 1000;
          kit.incoming(ch, 'Ann', tall ? 'read $i ${'long words ' * 20}' : 'read $i', ts: kit.clockMs ~/ 1000);
        }
        kit.service.markRead(ch.convKey);
        for (var i = 0; i < unread; i++) {
          kit.clockMs += 1000;
          kit.incoming(ch, 'Bob', tall ? 'new $i ${'long words ' * 20}' : 'new $i', ts: kit.clockMs ~/ 1000);
        }
        await open(tester, ch.convKey);
        await tester.pump();
        final line = find.byKey(const Key('unread-marker'));
        expect(line, findsOneWidget);
        final y = tester.getTopLeft(line).dy;
        expect(y, inInclusiveRange(0, 844), reason: 'the line is on screen');
        final first = find.textContaining(RegExp(r'^new 0\b'), findRichText: true);
        expect(first, findsOneWidget, reason: 'the first unread is right below it');
        expect(tester.getTopLeft(first).dy, greaterThan(y));
        expect(kit.service.conversation(ch.convKey)!.unread, 0, reason: 'opening marks it read');
      });
    }

    testWidgets('a short chat with unread, all of it on screen: no button to the newest message (real iPhone, build 144)', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      for (var i = 0; i < 4; i++) {
        kit.clockMs += 1000;
        kit.incoming(ch, 'Ann', 'read $i', ts: kit.clockMs ~/ 1000);
      }
      kit.service.markRead(ch.convKey);
      kit.clockMs += 1000;
      kit.incoming(ch, 'Ann', 'the only new one', ts: kit.clockMs ~/ 1000);
      await open(tester, ch.convKey);
      await tester.pumpAndSettle();
      expect(find.textContaining('the only new one', findRichText: true), findsOneWidget);
      expect(find.byKey(const Key('conv-jump')), findsNothing);
    });

    testWidgets('opened at unread, the newest on screen: the keyboard does not hide it (real iPhone, build 144)', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      for (var i = 0; i < 30; i++) {
        kit.clockMs += 1000;
        kit.incoming(ch, 'Ann', 'read $i', ts: kit.clockMs ~/ 1000);
      }
      kit.service.markRead(ch.convKey);
      kit.clockMs += 1000;
      kit.incoming(ch, 'Ann', 'the only new one', ts: kit.clockMs ~/ 1000);
      await open(tester, ch.convKey);
      await tester.pumpAndSettle();
      final newest = find.textContaining('the only new one', findRichText: true);
      expect(newest, findsOneWidget);
      tester.view.viewInsets = FakeViewPadding(bottom: 336 * tester.view.devicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(newest).dy, lessThan(tester.getTopLeft(find.byType(Composer)).dy + 1));
    });

    testWidgets('a message arriving while reading older ones does not move the view; the button counts it and goes to the bottom', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      for (var i = 0; i < 80; i++) {
        kit.clockMs += 1000;
        kit.incoming(ch, 'Ann', 'line $i', ts: kit.clockMs ~/ 1000);
      }
      kit.service.markRead(ch.convKey);
      await open(tester, ch.convKey);
      await tester.drag(find.byKey(const Key('conv-list')), const Offset(0, 1500));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('conv-jump')), findsOneWidget);
      final visible = find.textContaining(RegExp(r'^line \d+$'), findRichText: true).evaluate().map((e) => (e.widget as RichText).text.toPlainText()).toList();
      final anchor = visible[visible.length ~/ 2];
      final before = tester.getTopLeft(find.textContaining(anchor, findRichText: true).first).dy;
      kit.clockMs += 1000;
      kit.incoming(ch, 'Bob', 'brand new');
      await tester.pump();
      await tester.pump();
      expect(tester.getTopLeft(find.textContaining(anchor, findRichText: true).first).dy, before, reason: 'the view did not move');
      expect(find.byKey(const Key('conv-jump-count')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('conv-jump-count')), matching: find.text('1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('conv-jump')));
      await tester.pumpAndSettle();
      expect(find.textContaining('brand new', findRichText: true), findsOneWidget);
      expect(find.byKey(const Key('conv-jump')), findsNothing);
    });

    testWidgets('a message that fails while it is the newest stays in full above the text box (real Android tablet, 12-26)', (tester) async {
      setSize(tester);
      kit.bob();
      final key = ConvKey.dm(bobKey);
      await kit.connect();
      late ChatMessage m;
      for (var i = 0; i < 30; i++) {
        kit.clockMs += 1000;
        m = kit.service.send(radioId: radioA, convKey: key, text: 'line $i');
        kit.service.cancel(m.id);
        kit.store.messages.update(m.id, state: MessageState.acked);
      }
      await open(tester, key);
      await tester.pumpAndSettle();
      final p = tester.state<ScrollableState>(find.descendant(of: find.byKey(const Key('conv-list')), matching: find.byType(Scrollable)).first).position;
      expect(p.pixels, p.maxScrollExtent);
      final before = p.maxScrollExtent;
      kit.clockMs += 1000;
      final last = kit.service.send(radioId: radioA, convKey: key, text: 'the last one');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // The keyboard is open and everything has settled: the radio gives up on a message long after it was sent.
      tester.view.viewInsets = FakeViewPadding(bottom: 336 * tester.view.devicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      final sent = p.maxScrollExtent;
      expect(sent, greaterThan(before));
      expect(p.pixels, sent);
      kit.service.cancel(last.id);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(Key('retry-${last.id}')), findsOneWidget);
      expect(p.maxScrollExtent, greaterThan(sent), reason: 'the retry button makes the bubble taller');
      expect(p.pixels, p.maxScrollExtent);
      await tester.pump(const Duration(seconds: 5));
    });

    for (final keyboard in [false, true]) {
      testWidgets('a message written on the radio itself comes into view${keyboard ? ', keyboard open' : ''} (real iPhone, 12-26)', (tester) async {
        setSize(tester);
        final ch = await kit.channel(1, 'Ohio');
        for (var i = 0; i < 40; i++) {
          kit.clockMs += 1000;
          kit.incoming(ch, 'Ann', 'line $i', ts: kit.clockMs ~/ 1000);
        }
        kit.service.markRead(ch.convKey);
        await open(tester, ch.convKey);
        if (keyboard) {
          tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
        }
        await tester.pumpAndSettle();
        // From here on new messages grow the list downwards.
        kit.clockMs += 1000;
        kit.incoming(ch, 'Ann', 'while it is open', ts: kit.clockMs ~/ 1000);
        await tester.pumpAndSettle();
        final p = tester.state<ScrollableState>(find.descendant(of: find.byKey(const Key('conv-list')), matching: find.byType(Scrollable)).first).position;
        expect(p.pixels, p.maxScrollExtent);
        // The radio's history puts it straight into the store and says "read this chat again".
        kit.clockMs += 1000;
        final last = newest(ch.convKey);
        final mine = ChatMessage(
          id: 'written-on-the-radio',
          seq: last.seq + 1,
          radioId: last.radioId,
          convKind: last.convKind,
          convKey: last.convKey,
          direction: Direction.outgoing,
          tsSender: kit.clockMs ~/ 1000,
          tsLocalMs: kit.clockMs,
          text: 'from the radio',
          state: MessageState.sent,
          dedupeKey: 'written-on-the-radio',
        );
        kit.service.restoreMessages([mine]);
        await tester.pump();
        await tester.pumpAndSettle();
        final row = find.textContaining('from the radio', findRichText: true);
        expect(row, findsOneWidget);
        expect(p.pixels, p.maxScrollExtent, reason: 'at the newest message before, at the newest one after');
      });
    }

    testWidgets('deleting and restoring a message far back leaves the chat where it is', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      for (var i = 0; i < 200; i++) {
        kit.clockMs += 1000;
        kit.incoming(ch, 'Ann', 'line $i', ts: kit.clockMs ~/ 1000);
      }
      final all = kit.store.messages.page(ch.convKey, limit: 500).messages;
      ChatMessage at(String t) => all.firstWhere((m) => m.text == t);
      await open(tester, ch.convKey, anchor: at('line 50').id);
      await tester.pumpAndSettle();
      Finder row(String t) => find.textContaining(RegExp('^$t\$'), findRichText: true);
      expect(row('line 50'), findsOneWidget);
      final gone = kit.store.messages.get(at('line 49').id)!;
      expect(row('line 49'), findsOneWidget);
      kit.service.deleteMessage(gone.id);
      await tester.pump();
      await tester.pump();
      expect(row('line 49'), findsNothing);
      expect(row('line 50'), findsOneWidget, reason: 'still there, not the newest page');
      kit.service.restoreMessages([gone]);
      await tester.pump();
      await tester.pump();
      expect(row('line 49'), findsOneWidget);
      expect(row('line 50'), findsOneWidget);
    });

    testWidgets('opened at a search hit with newer messages after it: the button reloads the newest', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      for (var i = 0; i < 120; i++) {
        kit.clockMs += 1000;
        kit.incoming(ch, 'Ann', i == 10 ? 'anchor text' : 'filler $i', ts: kit.clockMs ~/ 1000);
      }
      final anchor = kit.store.messages.page(ch.convKey, limit: 500).messages.firstWhere((m) => m.text == 'anchor text');
      await open(tester, ch.convKey, anchor: anchor.id);
      expect(find.textContaining('anchor text', findRichText: true), findsOneWidget);
      expect(find.byKey(const Key('conv-jump')), findsOneWidget);
      await tester.tap(find.byKey(const Key('conv-jump')));
      await tester.pumpAndSettle();
      expect(find.textContaining('filler 119', findRichText: true), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  // ------------------------------------------------------------------ the read rule

  group('read rule', () {
    testWidgets('app in the background with the thread open: a new message stays unread; back in front it is read and gets the line', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'first');
      await open(tester, ch.convKey);
      expect(kit.service.conversation(ch.convKey)!.unread, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(kit.controller.activeConversation, isNull);
      kit.clockMs += 1000;
      kit.incoming(ch, 'Ann', 'while you were away');
      await tester.pump();
      expect(kit.service.conversation(ch.convKey)!.unread, 1, reason: 'not looking: unread');
      expect(kit.controller.unreadMessages, 1, reason: 'the badge counts it');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(kit.service.conversation(ch.convKey)!.unread, 0, reason: 'back in front: read');
      expect(find.byKey(const Key('unread-marker')), findsOneWidget);
    });

    testWidgets('another page on top of the thread (Info): a new message stays unread until the thread is on top again', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      await open(tester, ch.convKey);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('info page')))));
      await tester.pumpAndSettle();
      expect(kit.controller.activeConversation, isNull);
      kit.incoming(ch, 'Ann', 'while covered');
      await tester.pump();
      expect(kit.service.conversation(ch.convKey)!.unread, 1);
      nav.pop();
      await tester.pumpAndSettle();
      expect(kit.controller.activeConversation, ch.convKey);
      expect(kit.service.conversation(ch.convKey)!.unread, 0);
    });

    testWidgets('a tab that is not in front (iPad): not looking', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      await tester.pumpWidget(MaterialApp(home: TickerMode(enabled: false, child: ConversationScreen(controller: kit.controller, convKey: ch.convKey))));
      await tester.pump();
      kit.incoming(ch, 'Ann', 'hidden tab');
      await tester.pump();
      expect(kit.service.conversation(ch.convKey)!.unread, 1);
    });
  });

  // ------------------------------------------------------------------ the composer

  group('composer', () {
    String fieldText(WidgetTester tester) => tester.widget<CupertinoTextField>(find.byKey(const Key('composer-field'))).controller!.text;
    bool sendOn(WidgetTester tester) =>
        tester.widget<Semantics>(find.descendant(of: find.byKey(const Key('composer-send')), matching: find.byType(Semantics)).first).properties.enabled ?? false;

    testWidgets('the counter shows within 20 bytes and reads used/limit; over the limit Send is off and nothing is cut', (tester) async {
      setSize(tester);
      kit.bob();
      await kit.connect();
      final key = ConvKey.dm(bobKey);
      await open(tester, key);
      await tester.enterText(find.byKey(const Key('composer-field')), 'a' * 129);
      await tester.pump();
      expect(find.byKey(const Key('composer-counter')), findsNothing);
      await tester.enterText(find.byKey(const Key('composer-field')), 'a' * 135);
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('composer-counter'))).data, '135/150');
      expect(sendOn(tester), isTrue);
      final long = '${'a' * 145} middle é😀';
      await tester.enterText(find.byKey(const Key('composer-field')), long);
      await tester.pump();
      expect(fieldText(tester), long, reason: 'nothing is ever cut');
      expect(tester.widget<Text>(find.byKey(const Key('composer-counter'))).data, '${utf8.encode(long).length}/150');
      expect(sendOn(tester), isFalse);
      await tester.tap(find.byKey(const Key('composer-send')));
      await tester.pump();
      expect(kit.service.page(key).messages, isEmpty);
      expect(fieldText(tester), long);
    });

    testWidgets('a paste over the limit stays whole, with the counter', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      await kit.connect();
      await open(tester, ch.convKey);
      final max = kit.service.maxTextBytes(ch.convKey);
      expect(max, 139 - 2 - 2);
      final pasted = 'p' * (max + 30);
      await tester.enterText(find.byKey(const Key('composer-field')), pasted);
      await tester.pump();
      expect(fieldText(tester), pasted);
      expect(tester.widget<Text>(find.byKey(const Key('composer-counter'))).data, '${max + 30}/$max');
      expect(find.textContaining('cut off'), findsNothing);
    });

    testWidgets('radio not connected: "Radio not connected." with Connect, Send greyed, nothing stored, the text kept in the box and the draft', (tester) async {
      setSize(tester);
      kit.bob();
      final key = ConvKey.dm(bobKey);
      await open(tester, key);
      expect(find.text('Radio not connected.'), findsOneWidget);
      expect(find.byKey(const Key('composer-connect')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('composer-field')), 'typed with the radio off');
      await tester.pump();
      expect(sendOn(tester), isFalse);
      await tester.tap(find.byKey(const Key('composer-send')));
      await tester.pump();
      expect(kit.service.page(key).messages, isEmpty, reason: 'nothing stored');
      expect(kit.store.outbox.count(), 0);
      expect(fieldText(tester), 'typed with the radio off');
      // Leave and come back: the draft is there.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await open(tester, key);
      expect(fieldText(tester), 'typed with the radio off');
    });

    testWidgets('connected: Send sends and clears the box; then 1 s before the next send', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      await kit.connect();
      await open(tester, ch.convKey);
      await tester.enterText(find.byKey(const Key('composer-field')), 'hello all');
      await tester.pump();
      await tester.tap(find.byKey(const Key('composer-send')));
      await tester.pump();
      expect(kit.service.page(ch.convKey).messages.single.text, 'hello all');
      expect(fieldText(tester), '');
      await tester.enterText(find.byKey(const Key('composer-field')), 'second');
      await tester.pump();
      expect(sendOn(tester), isFalse, reason: 'within 1 s of the last send');
      await settle(tester, 12);
      expect(sendOn(tester), isTrue);
    });

    testWidgets('a hardware Return sends; the screen keyboard\'s Return is a new line; no focus on open', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      await kit.connect();
      await open(tester, ch.convKey);
      final field = tester.widget<CupertinoTextField>(find.byKey(const Key('composer-field')));
      expect(field.focusNode!.hasFocus, isFalse);
      expect(field.textInputAction, TextInputAction.newline);
      await tester.tap(find.byKey(const Key('composer-field')));
      await tester.enterText(find.byKey(const Key('composer-field')), 'by keyboard');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(kit.service.page(ch.convKey).messages.single.text, 'by keyboard');
    });

    testWidgets('"+" (iOS pull-down): Share contact, Share my info, Quick messages; a quick message fills the box', (tester) async {
      setSize(tester);
      kit.bob();
      final ch = await kit.channel(1, 'Ohio');
      await kit.connect();
      await open(tester, ch.convKey);
      await tester.tap(find.byKey(const Key('composer-plus')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('composer-share-contact')), findsOneWidget);
      expect(find.byKey(const Key('composer-quick')), findsOneWidget);
      expect(find.text('Photo'), findsNothing);
      expect(find.text('Share Channel'), findsNothing);
      expect(find.text('Share Location from Map'), findsNothing);
      await tester.tap(find.byKey(const Key('composer-quick')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quick-sheet')), findsOneWidget);
      await tester.tap(find.byKey(Key('quick-${defaultQuickReplies[1]}')));
      await tester.pumpAndSettle();
      expect(fieldText(tester), defaultQuickReplies[1]);
      expect(kit.service.page(ch.convKey).messages, isEmpty, reason: 'nothing sends by itself');
    });

    testWidgets('"+" on Android is a small bottom sheet', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      await kit.connect();
      await open(tester, ch.convKey, platform: TargetPlatform.android);
      await tester.tap(find.byKey(const Key('composer-plus')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('composer-plus-sheet')), findsOneWidget);
      expect(find.byKey(const Key('composer-quick')), findsOneWidget);
    });

    testWidgets('typing "@" in a channel offers recent names; picking one inserts @[Name]', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Annabel', 'hi');
      await kit.connect();
      await open(tester, ch.convKey);
      await tester.enterText(find.byKey(const Key('composer-field')), 'hey @An');
      await tester.pump();
      expect(find.byKey(const Key('mention-list')), findsOneWidget);
      await tester.tap(find.byKey(const Key('mention-Annabel')));
      await tester.pump();
      expect(fieldText(tester), 'hey @[Annabel] ');
    });

    testWidgets('placeholders: a DM "Message", Public "Public channel", private "Private channel"', (tester) async {
      setSize(tester);
      kit.bob();
      await open(tester, ConvKey.dm(bobKey));
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('composer-field'))).placeholder, 'Message');
      final pub = await kit.channel(1, 'Public', kind: ChannelKind.public);
      await open(tester, pub.convKey);
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('composer-field'))).placeholder, 'Public channel');
      final priv = await kit.channel(2, 'Family');
      await open(tester, priv.convKey);
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('composer-field'))).placeholder, 'Private channel');
    });
  });

  // ------------------------------------------------------------------ rooms

  group('room bottom', () {
    testWidgets('exactly one of: not logged in bar, the composer, the view-only bar; the subtitle follows', (tester) async {
      setSize(tester);
      kit.store.contacts.upsert(const Contact(radioId: radioA, publicKey: roomKey, type: ContactType.room, name: 'North room'));
      final rooms = RoomSessions();
      final key = ConvKey.room(roomKey.substring(0, 12));
      await open(tester, key, rooms: rooms);
      expect(find.byKey(const Key('room-bottom-login')), findsOneWidget);
      expect(find.text('Not logged in. Tap to log in.'), findsOneWidget);
      expect(find.byKey(const Key('composer-field')), findsNothing);
      expect(tester.widget<Text>(find.byKey(const Key('conv-subtitle'))).data, 'Not logged in');
      rooms.set(roomKey, const RemoteLogin(isAdmin: false, aclPermissions: 1));
      await tester.pump();
      expect(find.byKey(const Key('room-bottom-viewonly')), findsOneWidget);
      expect(find.text('View only. Log in as a member to post.'), findsOneWidget);
      expect(find.byKey(const Key('composer-field')), findsNothing);
      expect(tester.widget<Text>(find.byKey(const Key('conv-subtitle'))).data, 'Guest');
      rooms.set(roomKey, const RemoteLogin(isAdmin: false, aclPermissions: 2));
      await tester.pump();
      expect(find.byKey(const Key('room-bottom-composer')), findsOneWidget);
      expect(find.byKey(const Key('composer-field')), findsOneWidget);
      expect(find.byKey(const Key('composer-plus')), findsNothing, reason: 'no "+" in rooms');
      expect(tester.widget<Text>(find.byKey(const Key('conv-subtitle'))).data, 'Member');
      rooms.onSession(null, null); // the link dropped
      await tester.pump();
      expect(find.byKey(const Key('room-bottom-login')), findsOneWidget);
    });
  });

  // ------------------------------------------------------------------ link previews

  group('link previews', () {
    late List<http.BaseRequest> requests;
    setUp(() {
      requests = [];
      LinkPreviews.instance.fetcher = LinkPreviewFetcher(
        client: () => MockClient.streaming((r, b) async {
          requests.add(r);
          return http.StreamedResponse(Stream.value(utf8.encode('<title>The Example Page</title>')), 200, headers: {'content-type': 'text/html'});
        }),
        resolver: (h) async => [InternetAddress('93.184.216.34')],
      );
      LinkPreviews.instance.shrink = (b) async => null;
    });

    testWidgets('off by default: no card and no request', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'read https://example.com/page');
      await open(tester, ch.convKey);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(requests, isEmpty);
      expect(LinkPreviews.instance.requests, 0);
      expect(find.text('The Example Page'), findsNothing);
    });

    testWidgets('on: the card under the bubble with the title and domain; the first link only', (tester) async {
      setSize(tester);
      saveChatPref(kit.store, ChatPref.linkPreviews, true);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'read https://example.com/page and https://example.com/other');
      await open(tester, ch.convKey);
      expect(find.byKey(const Key('link-loading')), findsOneWidget);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(find.text('The Example Page'), findsOneWidget);
      expect(find.text('example.com'), findsOneWidget);
      expect(requests.map((r) => r.url.path), ['/page']);
    });

    testWidgets('on, but off for channels: "Tap to load preview"; a tap loads that one', (tester) async {
      setSize(tester);
      saveChatPref(kit.store, ChatPref.linkPreviews, true);
      saveChatPref(kit.store, ChatPref.linkPreviewsChannels, false);
      final ch = await kit.channel(1, 'Ohio');
      kit.incoming(ch, 'Ann', 'read https://example.com/page');
      await open(tester, ch.convKey);
      expect(find.byKey(const Key('link-tap-to-load')), findsOneWidget);
      expect(requests, isEmpty);
      await tester.tap(find.byKey(const Key('link-tap-to-load')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(find.text('The Example Page'), findsOneWidget);
    });

    testWidgets('never in rooms', (tester) async {
      setSize(tester);
      saveChatPref(kit.store, ChatPref.linkPreviews, true);
      kit.store.contacts.upsert(const Contact(radioId: radioA, publicKey: roomKey, type: ContactType.room, name: 'North room'));
      kit.service.handleInbound(InboundDirectText(
          radioId: radioA, senderPrefix: roomKey.substring(0, 12), timestamp: kit.clockMs ~/ 1000, text: 'https://example.com/page', signerPrefix: 'aabbccdd'));
      await open(tester, ConvKey.room(roomKey.substring(0, 12)), rooms: RoomSessions());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(requests, isEmpty);
    });
  });
}
