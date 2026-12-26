// The Chats tab (messaging plan r2, 4.1; MeshCore One's conversation list): ONE list of people, channels and rooms, the
// filter, the compose menu (New Chat / New Channel), the MeshCore One row, swipes, the long-press menu, search, states,
// layouts; and Contacts > Nodes.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart' show InboundDirectText;
import 'package:meshsonar/ui/app.dart' show AppScope;
import 'package:meshsonar/ui/chat/chat_list_actions.dart' show ChannelDelete, askDeleteChannel;
import 'package:meshsonar/ui/chat/chat_list_extras.dart' show ChatFilter;
import 'package:meshsonar/ui/chat/chat_tab_provider.dart';
import 'package:meshsonar/ui/chat/chats_list_view.dart' show ChatsSkeleton;
import 'package:meshsonar/ui/chat/conversation_screen.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart';
import 'package:meshsonar/ui/design/app_symbols.dart';
import 'package:meshsonar/ui/design/app_widgets.dart' show MemoryTipStore, appTipStore;
import 'package:meshsonar/ui/shell/chat_tab.dart';
import 'package:meshsonar/ui/shell/chat_tab_host.dart';
import 'package:meshsonar/ui/theme.dart';

import '../fakes.dart' show Harness;
import 'chat_kit.dart';
import '../../support/semantics_audit.dart';

const Size phone = Size(393, 852);
const Size se = Size(375, 667);
const Size ipad = Size(1024, 768);
const Size ipadPortrait = Size(744, 1133);

void main() {
  late ChatKit kit;
  late Harness h;
  ChatTabProviderImpl? provider;

  setUp(() {
    kit = ChatKit();
    h = Harness();
    RedesignedChatTabState.resetSession();
    appTipStore = MemoryTipStore();
    ChatWiring.controller.value = kit.controller;
    provider = ChatTabProviderImpl(kit.controller);
    ChatTabHost.provider.value = provider;
  });
  tearDown(() {
    ChatTabHost.provider.value = null;
    ChatWiring.controller.value = null;
    provider?.dispose();
    kit.dispose();
    dismissAppToast();
  });

  Future<void> pumpTab(WidgetTester tester, {Size size = phone, double scale = 1.0, Brightness brightness = Brightness.light, Widget? home}) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await h.state.init();
    await tester.pumpWidget(AppScope(
      state: h.state,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: meshSonarTheme(brightness).copyWith(platform: TargetPlatform.iOS),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: home ?? const Scaffold(body: ChatTab()),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// Ohio (channel, incoming, unread), Bob (DM, own last message).
  Future<void> seed() async {
    final ch = await kit.channel(1, 'Ohio', kind: ChannelKind.hashtag);
    kit.bob();
    kit.clockMs += 1000;
    kit.incoming(ch, 'Dave', 'net starts at 8');
    kit.clockMs += 1000;
    final m = kit.service.send(radioId: radioA, convKey: ConvKey.dm(bobKey), text: 'on my way');
    // Delivered, so no spinner keeps the frame busy (pumpAndSettle).
    kit.store.messages.update(m.id, state: MessageState.acked);
    kit.store.outbox.remove(m.id);
  }

  group('shell', () {
    testWidgets('one list: people and channels together, newest first; no segments, no Mark all read, no tips, no banner', (tester) async {
      await seed();
      await pumpTab(tester);
      expect(find.byKey(const Key('chat-segments')), findsNothing);
      expect(find.byKey(const Key('chat-mark-all-read')), findsNothing);
      expect(find.byKey(const Key('chat-unread-filter')), findsNothing);
      expect(find.byKey(const Key('chat-status-banner')), findsNothing, reason: 'MeshCore One: no banner in the list');
      expect(find.textContaining('Swipe a chat'), findsNothing);
      expect(find.text('Ohio'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Bob')).dy, lessThan(tester.getTopLeft(find.text('Ohio')).dy), reason: 'Bob\'s message is newer');
      expect(find.byKey(const Key('section-pinned')), findsNothing, reason: 'no headers when nothing is pinned');
      await tester.tap(find.byKey(Key('conv-${ConvKey.dm(bobKey)}')));
      await tester.pumpAndSettle();
      expect(find.byType(ConversationScreen), findsOneWidget, reason: 'one tap from the list to the conversation');
    });

    testWidgets('pinned chats sit under "Pinned", the rest under "Chats"', (tester) async {
      await seed();
      kit.service.setPinned(radioA, 'c:1', true);
      await pumpTab(tester);
      expect(find.byKey(const Key('section-pinned')), findsOneWidget);
      expect(find.byKey(const Key('section-chats')), findsOneWidget);
      expect(tester.getTopLeft(find.text('Ohio')).dy, lessThan(tester.getTopLeft(find.text('Bob')).dy));
    });

    testWidgets('the compose icon (44 pt) has New Chat and New Channel', (tester) async {
      await seed();
      await pumpTab(tester);
      final sz = tester.getSize(find.byKey(const Key('chat-new')));
      expect(sz.width, greaterThanOrEqualTo(44));
      expect(sz.height, greaterThanOrEqualTo(44));
      await tester.tap(find.byKey(const Key('chat-new')));
      await tester.pumpAndSettle();
      expect(find.text('New Chat'), findsOneWidget);
      expect(find.text('New Channel'), findsOneWidget);
      await tester.tap(find.text('New Channel'));
      await tester.pumpAndSettle();
      for (final k in ['add-create', 'add-paste', 'add-scan', 'add-public', 'add-hashtag']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      expect(find.byKey(const Key('add-meshtrack')), findsNothing, reason: 'MeshTrack is in Tools now');
      expect(find.byKey(const Key('new-message')), findsNothing);
      await tester.tap(find.byKey(const Key('new-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New Chat'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-to')), findsOneWidget);
      expect(find.byKey(Key('new-person-${bobKey.substring(0, 12)}')), findsWidgets);
      expect(find.byKey(const Key('add-hashtag')), findsNothing, reason: 'channels are under New Channel');
      await tester.tap(find.byKey(Key('new-person-${bobKey.substring(0, 12)}')).last);
      await tester.pumpAndSettle();
      expect(find.byType(ConversationScreen), findsOneWidget);
    });

    testWidgets('the filter: All, Unread, DMs, Channels, Rooms; each empty state has Clear filter', (tester) async {
      await seed();
      await pumpTab(tester);
      Future<void> pick(String label) async {
        await tester.tap(find.byKey(const Key('chat-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await pick('Unread');
      expect(find.text('Ohio'), findsOneWidget);
      expect(find.text('Bob'), findsNothing, reason: 'nothing unread from Bob');
      await pick('Direct messages');
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('Ohio'), findsNothing);
      await pick('Channels');
      expect(find.text('Ohio'), findsOneWidget);
      expect(find.text('Bob'), findsNothing);
      await pick('Rooms');
      expect(find.byKey(const Key('chats-empty-rooms')), findsOneWidget);
      expect(find.text('No rooms'), findsOneWidget);
      await tester.tap(find.text('Clear filter'));
      await tester.pumpAndSettle();
      expect(find.text('Ohio'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      kit.service.markRead('c:1');
      await pick('Unread');
      expect(find.text('No unread messages'), findsOneWidget);
      expect(find.text('You\'re all caught up.'), findsOneWidget);
    });

    testWidgets('channels by name: Public first, then A to Z without the #; remembered; off again is newest first', (tester) async {
      final chans = [
        await kit.channel(1, '#zanesville', kind: ChannelKind.hashtag),
        await kit.channel(2, 'Public', kind: ChannelKind.public),
        await kit.channel(3, 'columbus'),
        await kit.channel(4, '#Athens', kind: ChannelKind.hashtag),
      ];
      kit.bob();
      for (final c in [chans[3], chans[1], chans[2], chans[0]]) {
        kit.clockMs += 1000;
        kit.incoming(c, 'Dave', 'hi');
      }
      await pumpTab(tester);
      List<String> order() {
        final names = [for (final c in chans) c.name];
        return names..sort((a, b) => tester.getTopLeft(find.text(a)).dy.compareTo(tester.getTopLeft(find.text(b)).dy));
      }

      expect(order(), ['#zanesville', 'columbus', 'Public', '#Athens'], reason: 'newest first');
      Future<void> toggle() async {
        await tester.tap(find.byKey(const Key('chat-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sort channels by name'));
        await tester.pumpAndSettle();
      }

      await toggle();
      expect(provider!.filter.value, ChatFilter.channels, reason: 'the order shows where it applies');
      await tester.tap(find.byKey(const Key('chat-filter')));
      await tester.pumpAndSettle();
      Finder ticked(String k) => find.descendant(
          of: find.byKey(Key(k)), matching: find.byWidgetPredicate((w) => w is AppSymbolIcon && w.symbol == AppSymbols.checkmark));
      expect(ticked('chat-filter-channels'), findsOneWidget, reason: 'the menu shows what is on');
      expect(ticked('chat-channels-by-name'), findsOneWidget);
      expect(ticked('chat-filter-all'), findsNothing);
      await tester.tapAt(const Offset(20, 800));
      await tester.pumpAndSettle();
      expect(order(), ['Public', '#Athens', 'columbus', '#zanesville']);
      expect(ChatTabProviderImpl(kit.controller).channelsByName, isTrue, reason: 'kept for the next start');
      kit.service.setPinned(radioA, 'c:1', true);
      await tester.pumpAndSettle();
      expect(order().first, '#zanesville', reason: 'a pinned channel stays on top');
      kit.service.setPinned(radioA, 'c:1', false);
      await toggle();
      expect(order(), ['#zanesville', 'columbus', 'Public', '#Athens']);
    });

    testWidgets('a removed contact\'s chat stays under the name and opens', (tester) async {
      await seed();
      kit.store.contacts.delete(radioA, bobKey);
      await pumpTab(tester);
      expect(find.text('Bob'), findsOneWidget);
      await tester.tap(find.text('Bob'));
      await tester.pumpAndSettle();
      expect(find.byType(ConversationScreen), findsOneWidget);
      expect(find.text('on my way'), findsOneWidget);
      expect(find.text('Bob'), findsWidgets);
    });

    testWidgets('Unread leaves muted chats out', (tester) async {
      await seed();
      kit.service.setNotifyMode(radioA, 'c:1', NotifyMode.muted);
      await pumpTab(tester);
      await tester.tap(find.byKey(const Key('chat-filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unread').last);
      await tester.pumpAndSettle();
      expect(find.text('Ohio'), findsNothing);
    });

    testWidgets('the radio button stays in the bar', (tester) async {
      await seed();
      await pumpTab(tester);
      expect(find.byKey(const Key('radio-bar-button')), findsOneWidget);
    });
  });

  // Every width the app ships on at AX2 (2.0) and AX5 (3.1): no overflow, tap targets, labelled targets.
  group('AX2 / AX5 matrix', () {
    for (final (name, size) in [('393', phone), ('375', se), ('744', ipadPortrait), ('1024', ipad)]) {
      for (final scale in [2.0, 3.1]) {
        testWidgets('Chats list at $name wide, text ${scale}x', (tester) async {
          await seed();
          final sem = tester.ensureSemantics();
          await pumpTab(tester, size: size, scale: scale);
          final ex = tester.takeException();
          expect(ex, isNull, reason: ex is FlutterError ? ex.diagnostics.map((n) => n.toStringDeep()).join('\n') : '$ex');
          expectHeader(tester);
          sem.dispose();
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        });
      }
    }
  });

  group('layouts', () {
    for (final (name, size, scale) in [('iPhone 17 Pro', phone, 1.0), ('iPhone SE', se, 1.0), ('SE AX3', se, 2.35), ('17 Pro AX3', phone, 2.35)]) {
      testWidgets('Chats list at $name: no overflow, targets 44 pt', (tester) async {
        await seed();
        await pumpTab(tester, size: size, scale: scale);
        final ex = tester.takeException();
        expect(ex, isNull, reason: ex is FlutterError ? ex.diagnostics.map((n) => n.toStringDeep()).join('\n') : '$ex');
        await tester.scrollUntilVisible(find.byKey(Key('conv-${ConvKey.dm(bobKey)}')), 200, scrollable: find.byType(Scrollable).first);
        expect(find.byKey(Key('conv-${ConvKey.dm(bobKey)}')), findsOneWidget);
        expect(tester.getSize(find.byKey(const Key('chat-new'))).height, greaterThanOrEqualTo(44));
        expect(tester.getSize(find.byKey(const Key('chat-filter'))).height, greaterThanOrEqualTo(44));
        final row = tester.getSize(find.byKey(Key('conv-${ConvKey.dm(bobKey)}')));
        expect(row.height, greaterThanOrEqualTo(64));
        expect(row.width, size.width);
        await pumpTab(tester, size: size, scale: scale, brightness: Brightness.dark);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('iPad 1024x768: sidebar plus detail placeholder; a tap shows the conversation in the pane and highlights the row', (tester) async {
      await seed();
      await pumpTab(tester, size: ipad);
      expect(find.byKey(const Key('chat-pane-empty')), findsOneWidget);
      final sidebar = tester.getSize(find.byKey(const Key('chat-scroll')));
      expect(sidebar.width, 380);
      await tester.tap(find.byKey(Key('conv-${ConvKey.dm(bobKey)}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat-pane-empty')), findsNothing);
      expect(find.byType(ConversationScreen), findsOneWidget);
      final tile = tester.widget<Semantics>(find.descendant(of: find.byKey(Key('conv-${ConvKey.dm(bobKey)}')), matching: find.byType(Semantics)).first);
      expect(tile.properties.selected, isTrue);
    });
  });

  group('rows (MeshCore One ConversationRow)', () {
    testWidgets('no delivery words or glyphs; the last text, the time, the unread count; no sender prefix', (tester) async {
      await seed();
      kit.clockMs += 1000;
      final ch = kit.store.channels.list(radioA).first;
      kit.incoming(ch, 'Dave', 'second one');
      await pumpTab(tester);
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel(RegExp(r'^Bob,.*\. on my way$')), findsOneWidget);
      expect(find.textContaining('Waiting to send'), findsNothing);
      expect(find.textContaining('Not delivered'), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'^Ohio, 2 unread.*\. second one$')), findsOneWidget);
      expect(find.byKey(const Key('preview-c:1')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('preview-c:1'))).data, 'second one');
      expect(find.byKey(const Key('unread-pill')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a failed send not seen yet: the red disc; opening the chat clears it', (tester) async {
      await seed();
      final m = kit.service.page(ConvKey.dm(bobKey)).messages.first;
      kit.store.messages.update(m.id, state: MessageState.failed, failReason: FailReason.noAck);
      kit.controller.refresh();
      await pumpTab(tester);
      final key = ConvKey.dm(bobKey);
      expect(find.byKey(Key('failed-disc-$key')), findsOneWidget);
      await tester.tap(find.byKey(Key('conv-$key')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(Key('failed-disc-$key')), findsNothing);
    });

    testWidgets('an unread mention: the "@" disc; mentions only: the "@" mark and a grey count', (tester) async {
      await seed();
      kit.clockMs += 1000;
      kit.incoming(kit.store.channels.list(radioA).first, 'Dave', '@[Me] you there?');
      kit.service.setNotifyMode(radioA, 'c:1', NotifyMode.mentionsOnly);
      await pumpTab(tester);
      expect(find.byKey(const Key('mention-disc-c:1')), findsOneWidget);
      expect(find.byKey(const Key('mentions-only-c:1')), findsOneWidget);
    });

    testWidgets('a draft does not change the preview (MeshCore One)', (tester) async {
      await seed();
      kit.service.saveDraft(ConvKey.dm(bobKey), 'are you still at the');
      await pumpTab(tester);
      expect(find.textContaining('Draft: ', findRichText: true), findsNothing);
      expect(tester.widget<Text>(find.byKey(Key('preview-${ConvKey.dm(bobKey)}'))).data, 'on my way');
    });

    testWidgets('muted rows show the bell-slash; no pin mark on a pinned row', (tester) async {
      await seed();
      kit.service.setPinned(radioA, ConvKey.dm(bobKey), true);
      kit.service.setNotifyMode(radioA, 'c:1', NotifyMode.muted);
      await pumpTab(tester);
      expect(find.byKey(const Key('muted-c:1')), findsOneWidget);
      final bob = find.byKey(Key('conv-${ConvKey.dm(bobKey)}'));
      expect(find.descendant(of: bob, matching: find.byIcon(CupertinoIcons.pin_fill)), findsNothing);
    });

    testWidgets('the wardrive channel is not in Chats', (tester) async {
      await seed();
      await kit.store.channels.save(const Channel(radioId: radioA, slot: 7, name: '#wardriving', kind: ChannelKind.system), secret: null);
      await pumpTab(tester);
      expect(find.text('#wardriving'), findsNothing);
      expect(find.text('SYSTEM'), findsNothing);
    });

    testWidgets('a room row says its login state on line 2', (tester) async {
      kit.store.contacts.upsert(const Contact(radioId: radioA, publicKey: 'e0e0000000000000000000000000000000000000000000000000000000000001', type: ContactType.room, name: 'North room'));
      kit.service.handleInbound(InboundDirectText(
          radioId: radioA, senderPrefix: 'e0e000000000', timestamp: kit.clockMs ~/ 1000, text: 'welcome', signerPrefix: 'aabbccdd'));
      kit.controller.rooms.reset();
      kit.controller.refresh();
      await pumpTab(tester);
      expect(find.text('Logged in'), findsOneWidget, reason: 'a post just arrived from it');
      kit.controller.rooms.loggedOut('e0e0000000000000000000000000000000000000000000000000000000000001');
      await tester.pump();
      expect(find.text('Tap to log in'), findsOneWidget);
      kit.controller.rooms.reset();
    });
  });

  group('swipe and menus', () {
    testWidgets('swiping right reveals the read toggle and Pin; Pin pins', (tester) async {
      await seed();
      await pumpTab(tester);
      final key = ConvKey.dm(bobKey);
      await tester.drag(find.byKey(Key('conv-$key')), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('swipe-unread-$key')), findsOneWidget);
      expect(find.byKey(Key('swipe-pin-$key')), findsOneWidget);
      await tester.tap(find.byKey(Key('swipe-pin-$key')));
      await tester.pumpAndSettle();
      expect(kit.service.conversation(key)!.pinned, isTrue);
    });

    testWidgets('swiping left reveals Delete and Mute; Mute is on or off, no durations', (tester) async {
      await seed();
      await pumpTab(tester);
      final key = ConvKey.dm(bobKey);
      await tester.drag(find.byKey(Key('conv-$key')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('swipe-mute-$key')), findsOneWidget);
      expect(find.byKey(Key('swipe-delete-$key')), findsOneWidget);
      await tester.tap(find.byKey(Key('swipe-mute-$key')));
      await tester.pumpAndSettle();
      expect(find.text('For 8 hours'), findsNothing);
      final s = kit.service.conversation(key)!;
      expect(s.isMutedAt(kit.clockMs), isTrue);
      expect(s.mutedUntilMs, isNull);
    });

    testWidgets('an existing timed mute from an older build counts as muted until it runs out', (tester) async {
      await seed();
      kit.service.setNotifyMode(radioA, 'c:1', NotifyMode.muted, muteFor: const Duration(hours: 1));
      await pumpTab(tester);
      expect(find.byKey(const Key('muted-c:1')), findsOneWidget);
      kit.clockMs += const Duration(hours: 2).inMilliseconds;
      kit.controller.refresh();
      await tester.pump();
      expect(find.byKey(const Key('muted-c:1')), findsNothing);
    });

    testWidgets('swiping a second row closes the first', (tester) async {
      await seed();
      await pumpTab(tester);
      final key = ConvKey.dm(bobKey);
      await tester.drag(find.byKey(Key('conv-$key')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(const Key('conv-c:1')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('swipe-delete-c:1')), findsOneWidget);
      expect(find.byKey(Key('swipe-delete-$key')), findsNothing);
    });

    testWidgets('Delete of a DM clears the history with an Undo that puts it back', (tester) async {
      await seed();
      await pumpTab(tester);
      final key = ConvKey.dm(bobKey);
      await tester.drag(find.byKey(Key('conv-$key')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('swipe-delete-$key')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(kit.service.conversation(key)!.lastTsMs, isNull, reason: 'history cleared');
      expect(kit.store.contacts.get(radioA, bobKey), isNotNull, reason: 'the contact stays');
      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(kit.service.page(key).messages.length, 1);
    });

    testWidgets('Delete of a channel asks first; Cancel does nothing', (tester) async {
      await seed();
      await pumpTab(tester);
      await tester.drag(find.byKey(const Key('conv-c:1')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('swipe-delete-c:1')));
      await tester.pumpAndSettle();
      expect(find.text('Delete channel, keep messages'), findsOneWidget);
      expect(find.text('Delete channel and messages'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(kit.store.channels.list(radioA).length, 1);
    });

    testWidgets('Delete of a channel offers to keep the messages only when there are some and it is on the radio', (tester) async {
      await seed();
      final full = kit.store.channels.list(radioA).single;
      Future<List<bool>> offers(Channel ch, bool hasMessages) async {
        final answer = askDeleteChannel(tester.element(find.byType(ChatTab)), ch, hasMessages: hasMessages);
        await tester.pumpAndSettle();
        final keep = find.byKey(const Key('delete-channel-keep')).evaluate().isNotEmpty;
        final both = find.text('Delete channel and messages').evaluate().isNotEmpty;
        await tester.tap(keep ? find.byKey(const Key('delete-channel-keep')) : find.byKey(const Key('delete-channel-confirm')));
        await tester.pumpAndSettle();
        expect(await answer, keep ? ChannelDelete.keepMessages : ChannelDelete.everything);
        return [keep, both];
      }

      await pumpTab(tester);
      expect(await offers(full, true), [true, true]);
      expect(await offers(full, false), [false, false]);
      expect(await offers(full.copyWith(clearSlot: true), true), [false, true]);
    });

    testWidgets('a channel deleted with its messages kept stays in the list and opens', (tester) async {
      await seed();
      await kit.store.channels.save(kit.store.channels.list(radioA).single.copyWith(clearSlot: true)); // what the delete leaves
      await pumpTab(tester);
      await tester.tap(find.text('Ohio'));
      await tester.pumpAndSettle();
      expect(find.text('net starts at 8'), findsOneWidget);
    });

    testWidgets('long-press (iOS): read toggle, Mentions only (channels), Mute, Pin, Delete', (tester) async {
      await seed();
      await pumpTab(tester);
      final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('conv-c:1'))));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      await g.up();
      await tester.pumpAndSettle();
      for (final id in ['markUnread', 'mentionsOnly', 'mute', 'pin', 'delete']) {
        expect(find.byKey(Key('menu-$id-c:1')), findsOneWidget, reason: id);
      }
      expect(find.byKey(const Key('chat-preview')), findsWidgets);
      await tester.tap(find.byKey(const Key('menu-mentionsOnly-c:1')));
      await tester.pumpAndSettle();
      expect(kit.service.conversation('c:1')!.notifyMode, NotifyMode.mentionsOnly);
    });

    testWidgets('long-press (Android): the same items in a bottom sheet; a DM has no Mentions only', (tester) async {
      await seed();
      tester.view.physicalSize = phone * 3;
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await h.state.init();
      await tester.pumpWidget(AppScope(
        state: h.state,
        child: MaterialApp(theme: meshSonarTheme(Brightness.light).copyWith(platform: TargetPlatform.android), home: const Scaffold(body: ChatTab())),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      final key = ConvKey.dm(bobKey);
      await tester.longPress(find.byKey(Key('conv-$key')));
      await tester.pumpAndSettle();
      for (final id in ['markUnread', 'mute', 'pin', 'delete']) {
        expect(find.byKey(Key('sheet-$id-$key')), findsOneWidget, reason: id);
      }
      expect(find.byKey(Key('sheet-mentionsOnly-$key')), findsNothing);
      await tester.tap(find.byKey(Key('sheet-pin-$key')));
      await tester.pumpAndSettle();
      expect(kit.service.conversation(key)!.pinned, isTrue);
    });

    testWidgets('screen readers get the read toggle, Pin, Mute and Delete as custom actions', (tester) async {
      await seed();
      await pumpTab(tester);
      final handle = tester.ensureSemantics();
      final node = tester.getSemantics(find.byKey(Key('conv-${ConvKey.dm(bobKey)}')));
      final labels = node.getSemanticsData().customSemanticsActionIds!.map((id) => CustomSemanticsAction.getAction(id)!.label).toSet();
      expect(labels, containsAll(['Mark unread', 'Pin', 'Mute', 'Delete']));
      handle.dispose();
    });
  });

  group('search', () {
    testWidgets('typing finds chat names and message text in two groups; no match offers message search', (tester) async {
      await seed();
      await pumpTab(tester);
      expect(tester.widget<CupertinoSearchTextField>(find.byKey(const Key('chat-search-field'))).placeholder, 'Search conversations');
      await tester.enterText(find.byKey(const Key('chat-search-field')), 'Ohio');
      await tester.pump();
      expect(find.text('Conversations'), findsOneWidget);
      expect(find.byKey(const Key('conv-c:1')), findsOneWidget);
      expect(find.byKey(Key('conv-${ConvKey.dm(bobKey)}')), findsNothing);
      await tester.enterText(find.byKey(const Key('chat-search-field')), 'zzzqq');
      await tester.pump();
      expect(find.byKey(const Key('chats-no-results')), findsOneWidget);
      expect(find.text('Search every message'), findsOneWidget);
    });

    testWidgets('a message result opens its chat at that message', (tester) async {
      await seed();
      await pumpTab(tester);
      await tester.enterText(find.byKey(const Key('chat-search-field')), 'starts');
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Messages'), findsOneWidget);
      expect(find.byKey(const Key('chats-message-hits')), findsOneWidget);
      await tester.tap(find.descendant(of: find.byKey(const Key('chats-message-hits')), matching: find.textContaining('net starts at 8')));
      await tester.pumpAndSettle();
      final screen = tester.widget<ConversationScreen>(find.byType(ConversationScreen));
      expect(screen.convKey, 'c:1');
      expect(screen.anchorMessageId, isNotNull);
    });
  });

  group('states', () {
    testWidgets('no radio ever: the hero with Connect radio', (tester) async {
      kit.dispose();
      kit = ChatKit(knownRadio: false);
      ChatWiring.controller.value = kit.controller;
      provider?.dispose();
      provider = ChatTabProviderImpl(kit.controller);
      ChatTabHost.provider.value = provider;
      await pumpTab(tester);
      expect(find.byKey(const Key('chats-empty-no-radio')), findsOneWidget);
      expect(find.text('Connect a radio to start chatting'), findsOneWidget);
      expect(find.text('Connect radio'), findsOneWidget);
    });

    testWidgets('radio known, nothing yet: No conversations', (tester) async {
      await pumpTab(tester);
      expect(find.byKey(const Key('chats-empty')), findsOneWidget);
      expect(find.text('No conversations'), findsOneWidget);
    });

    testWidgets('connected, nothing yet: Join the Public channel', (tester) async {
      await kit.connect();
      await pumpTab(tester);
      expect(find.text('Join the Public channel'), findsOneWidget);
    });

    testWidgets('syncing placeholder is distinct from empty and reads aloud', (tester) async {
      await pumpTab(tester);
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ChatsSkeletonHost())));
      expect(find.byKey(const Key('chats-skeleton')), findsOneWidget);
      expect(find.textContaining('Reading channels from your radio'), findsOneWidget);
    });
  });

  group('Contacts › Nodes (More › Radio until build 83)', () {
    testWidgets('lists repeaters, rooms and sensors, five per section with Show all', (tester) async {
      for (var i = 0; i < 7; i++) {
        kit.store.contacts.upsert(Contact(
            radioId: radioA, publicKey: 'c${i}c0000000000000000000000000000000000000000000000000000000000000'.substring(0, 64), type: ContactType.repeater, name: 'Ridge $i', lastHeardMs: kit.clockMs - i * 60000));
      }
      kit.store.contacts.upsert(Contact(radioId: radioA, publicKey: 'd0d0000000000000000000000000000000000000000000000000000000000001', type: ContactType.sensor, name: 'Garage temp'));
      kit.store.contacts.upsert(Contact(radioId: radioA, publicKey: 'e0e0000000000000000000000000000000000000000000000000000000000001', type: ContactType.room, name: 'North room'));
      await pumpTab(tester, home: const Scaffold(body: ChatTab(kind: ChatTabKind.contacts)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('segment-nodes')));
      await tester.pumpAndSettle();
      expect(find.text('REPEATERS'), findsOneWidget);
      expect(find.byKey(const Key('network-radio-card')), findsOneWidget);
      expect(find.text('Ridge 0'), findsOneWidget);
      expect(find.text('Ridge 4'), findsOneWidget);
      expect(find.text('Ridge 5'), findsNothing);
      expect(find.text('Show all 7'), findsOneWidget);
      expect(find.byKey(const Key('network-showall-repeater')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('network-showall-repeater')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('network-showall-repeater')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Ridge 6'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Ridge 6'), findsOneWidget);
      expect(find.text('Show fewer'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('SENSORS'), 300, scrollable: find.byType(Scrollable).first);
      await tester.scrollUntilVisible(find.text('Garage temp'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Garage temp'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('ROOMS'), -300, scrollable: find.byType(Scrollable).first);
      expect(find.text('North room'), findsOneWidget);
    });
  });
}

/// Test host for the skeleton (the state needs a syncing ContactManager, which only a live radio produces).
class ChatsSkeletonHost extends StatelessWidget {
  const ChatsSkeletonHost({super.key});
  @override
  Widget build(BuildContext context) => const ChatsSkeleton();
}
