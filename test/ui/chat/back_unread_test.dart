// Official MeshCore app v1.52: inside a conversation the back button shows the unread count of the other conversations.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';

import 'chat_kit.dart';

Future<void> flush(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
  await tester.pump();
}

void main() {
  late ChatKit kit;
  setUp(() => kit = ChatKit());
  tearDown(() => kit.dispose());

  testWidgets('the back button counts unread messages waiting in other chats, not this one', (tester) async {
    setSize(tester);
    final ohio = await kit.channel(1, 'Ohio');
    final other = await kit.channel(2, 'Other');
    await tester.pumpWidget(host(Builder(
      builder: (ctx) => Scaffold(
        body: TextButton(
          key: const Key('open'),
          onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => ConversationScreen(controller: kit.controller, convKey: ohio.convKey))),
          child: const Text('open'),
        ),
      ),
    )));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('conv-back')), matching: find.text('2')), findsNothing);
    kit.incoming(other, 'Bo', 'one');
    kit.incoming(other, 'Bo', 'two');
    kit.incoming(ohio, 'Ann', 'here, read at once');
    await flush(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.descendant(of: find.byKey(const Key('conv-back')), matching: find.text('2')), findsOneWidget);
    expect(find.bySemanticsLabel('Back, 2 unread'), findsOneWidget);
  });
}
