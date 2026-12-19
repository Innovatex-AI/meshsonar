// The conversation (thread) screen's look (Andy, Nov 8: "the messaging screens are ugly"): seen on the iPhone 17 simulator with
// integration_test/chat_thread_look_test.dart, pinned here.
//  * every Text had Flutter's debug fallback style (yellow double underline): CupertinoPageScaffold gives no Material text style;
//  * bubbles stretched to full width (a Container with `alignment` fills its constraints);
//  * the avatar sat beside the LAST bubble of a run and the name above the FIRST, so they drifted apart;
//  * sender names were coloured, and the header avatar used another colour seed than the Chats list.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';
import 'package:meshsonar/ui/design/avatar_style.dart';
import 'package:meshsonar/ui/design/tokens.dart';

import 'chat_kit.dart';

void main() {
  late ChatKit kit;
  setUp(() {
    kit = ChatKit();
  });
  tearDown(() => kit.dispose());

  Future<Channel> thread(WidgetTester tester) async {
    setSize(tester);
    final ch = await kit.channel(1, 'Ohio', kind: ChannelKind.hashtag);
    kit.incoming(ch, 'Sam', 'Copy. Mobile on 33 heading east, listening on the hilltop repeater the whole way.');
    kit.incoming(ch, 'Sam', 'ok');
    await tester.pumpWidget(host(ConversationScreen(controller: kit.controller, convKey: ch.convKey)));
    await tester.pump();
    return ch;
  }

  List<ChatMessage> msgs(Channel ch) => kit.service.page(ch.convKey).messages.reversed.toList(); // oldest first

  testWidgets('message text never gets the debug fallback style (no yellow underline)', (tester) async {
    final ch = await thread(tester);
    for (final m in msgs(ch)) {
      final ctx = tester.element(find.byKey(Key('bubble-${m.id}')));
      final style = DefaultTextStyle.of(ctx).style;
      expect(style.decoration, anyOf(isNull, TextDecoration.none), reason: 'bubble ${m.text}');
    }
    final sender = tester.element(find.byKey(Key('sender-${msgs(ch).first.id}')));
    expect(DefaultTextStyle.of(sender).style.decoration, anyOf(isNull, TextDecoration.none));
  });

  testWidgets('a bubble hugs its text: "ok" is short, a long message is wide', (tester) async {
    final ch = await thread(tester);
    final m = msgs(ch);
    final short = tester.getSize(find.byKey(Key('bubble-${m[1].id}'))).width;
    final long = tester.getSize(find.byKey(Key('bubble-${m[0].id}'))).width;
    // The time sits inside the bubble (plan r2, thread look), so even "ok" carries it; still far narrower than a long line.
    expect(short, lessThan(130));
    expect(long, greaterThan(200));
    expect(short, lessThan(long / 2));
  });

  testWidgets('like MeshCore One: the name above the first bubble of a run in the sender\'s colour, the avatar beside the last', (tester) async {
    final ch = await thread(tester);
    final m = msgs(ch);
    expect(find.byKey(Key('sender-${m[0].id}')), findsOneWidget);
    expect(find.byKey(Key('sender-${m[1].id}')), findsNothing, reason: 'one name per run, above its first bubble');
    expect(find.byKey(Key('avatar-${m[1].id}')), findsOneWidget);
    expect(find.byKey(Key('avatar-${m[0].id}')), findsNothing, reason: 'one avatar per run, beside its last bubble');
    final avatarBottom = tester.getBottomLeft(find.byKey(Key('avatar-${m[1].id}'))).dy;
    final bubbleBottom = tester.getBottomLeft(find.byKey(Key('bubble-${m[1].id}'))).dy;
    expect((avatarBottom - bubbleBottom).abs(), lessThan(4), reason: 'bottom-aligned with the last bubble');
    final name = tester.widget<Text>(find.byKey(Key('sender-${m[0].id}')));
    final c = AppColors.of(tester.element(find.byKey(Key('sender-${m[0].id}'))));
    final want = avatarStyle(m[0].senderPrefix ?? m[0].senderName!, c);
    expect(name.style?.color, want.name, reason: 'the name is coloured from the sender, as the avatar is');
  });

  testWidgets('the header avatar has the same colour as the conversation\'s row in the Chats list', (tester) async {
    final ch = await thread(tester);
    final c = AppColors.of(tester.element(find.byType(ConversationScreen)));
    // A channel: orange in the Chats list and in the header (rule D8, overhaul 12-13), never a wheel hue.
    expect(ch.id, isNotNull);
    final want = c.bubbleOut;
    final boxes = tester.widgetList<Container>(find.byType(Container)).where((w) => w.decoration is BoxDecoration && (w.decoration as BoxDecoration).color == want);
    expect(boxes, isNotEmpty);
  });
}
