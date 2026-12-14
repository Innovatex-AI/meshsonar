// Channel details > Keep messages: per-channel retention (official app). Older messages leave this phone at once.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/chat/channel_detail_screen.dart';

import 'chat_kit.dart';

void main() {
  late ChatKit kit;
  setUp(() => kit = ChatKit());
  tearDown(() => kit.dispose());

  testWidgets('Keep messages 7 days deletes older ones and shows the choice', (tester) async {
    setSize(tester, w: 390, h: 2400);
    final ch = await kit.channel(1, 'Ohio');
    kit.incoming(ch, 'Ann', 'old news');
    kit.clockMs += 10 * 86400000;
    kit.incoming(ch, 'Ann', 'fresh');
    expect(kit.store.messages.page(ch.convKey).messages, hasLength(2));
    await tester.pumpWidget(host(ChannelDetailScreen(controller: kit.controller, channelId: ch.id!)));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('retention-row')), matching: find.text('Forever')), findsOneWidget);
    await tester.tap(find.byKey(const Key('retention-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('retention-7')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('retention-row')), matching: find.text('7 days')), findsOneWidget);
    expect(kit.store.messages.page(ch.convKey).messages.map((m) => m.text), ['fresh']);
  });
}
