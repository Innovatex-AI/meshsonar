// The real shell with the real chat provider: the Chats tab (one list), the unread badge (the Drive tab has no chat entry).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/ui/chat/chat_tab_provider.dart';
import 'package:meshsonar/ui/shell/chat_tab_host.dart';

import '../fakes.dart' show Harness;
import 'chat_integration_helpers.dart';
import 'chat_kit.dart';

void main() {
  late ChatKit kit;
  setUp(() {
    kit = ChatKit();
    ChatWiring.controller.value = kit.controller;
    ChatTabHost.provider.value = ChatTabProviderImpl(kit.controller);
  });
  tearDown(() {
    ChatWiring.controller.value = null;
    ChatTabHost.provider.value = null;
    kit.dispose();
  });

  testWidgets('Chats tab: one list with channels in it, the Contacts tab is a real list, the badge counts unread messages, search filters', (tester) async {
    setSize(tester);
    final ch = await kit.channel(1, 'Ohio');
    kit.bob();
    final h = Harness();
    await h.pumpApp(tester);
    kit.incoming(ch, 'Ann', 'morning all');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
    expect(find.byKey(const Key('chat-badge')), findsOneWidget);
    await tapTab(tester, 'Chats');
    expect(find.byKey(const Key('chat-segments')), findsNothing);
    await tester.pump(const Duration(seconds: 7)); // the banner has gone
    expect(find.text('Ohio'), findsOneWidget, reason: 'one list: the channel is in it (messaging plan r2)');
    await tapTab(tester, 'Contacts');
    expect(find.text('Bob'), findsOneWidget, reason: 'the Contacts tab is a real list, not a placeholder');
    await tapTab(tester, 'Chats');
    await tester.enterText(find.byKey(const Key('chat-search-field')), 'zzzz');
    await tester.pump();
    expect(find.text('Ohio'), findsNothing);
  });

  testWidgets('Drive tab has no Messages entry: messaging lives only in the Chat tab', (tester) async {
    setSize(tester);
    final ch = await kit.channel(1, 'Ohio');
    kit.incoming(ch, 'Ann', 'road closed ahead');
    final h = Harness()..approveKey();
    await h.pumpApp(tester);
    await tester.pump();
    expect(find.byKey(const Key('drive-chat')), findsNothing);
    expect(find.textContaining('Messages'), findsNothing);
  });

  testWidgets('iPad landscape: two columns, a tapped conversation opens in the right pane', (tester) async {
    setSize(tester, w: 1194, h: 834);
    final ch = await kit.channel(1, 'Ohio');
    kit.incoming(ch, 'Ann', 'morning all');
    final h = Harness();
    await h.pumpApp(tester);
    await tester.tap(find.descendant(of: find.byKey(const Key('shell-rail')), matching: find.text('Chats')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-pane-empty')), findsOneWidget);
    await tester.tap(find.text('Ohio'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-pane-empty')), findsNothing);
    expect(find.byKey(const Key('composer-field')), findsOneWidget, reason: 'the conversation is in the pane');
    expect(find.byKey(const Key('chat-scroll')), findsOneWidget, reason: 'the list is still on screen beside it');
    // Another radio is connected: its list stands on the left, and the first radio's chat is gone from the pane (real tablet, 12-26).
    kit.controller.debugUseRadio('another-radio');
    await tester.pumpAndSettle();
    expect(find.text('Ohio'), findsNothing);
    expect(find.byKey(const Key('chat-pane-empty')), findsOneWidget);
    expect(kit.controller.send(ch.convKey, 'hello').error, anyOf(contains('another radio'), contains('not connected')));
    await tester.pump(const Duration(seconds: 7));
  });
}
