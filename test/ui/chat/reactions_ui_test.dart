// Build 84 reactions in a conversation: incoming reactions fold into chips under the message they point at (one count per
// sender), never show as messages of their own, and fit a small phone at the largest text (build 89 polish).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/reactions.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';
import 'package:meshsonar/ui/chat/message_menu.dart';

import 'chat_kit.dart';

void main() {
  late ChatKit kit;
  setUp(() {
    kit = ChatKit();
    MessageMenu.useContextMenu = false;
  });
  tearDown(() => kit.dispose());

  Future<(Channel, ChatMessage)> seed() async {
    final ch = await kit.channel(1, 'Ohio', kind: ChannelKind.hashtag);
    kit.incoming(ch, 'Sam', 'Net starts at 8 on the hilltop repeater.');
    final target = kit.service.page(ch.convKey).messages.first;
    kit.clockMs += 1000;
    kit.incoming(ch, 'Dave', encodeReaction(target, '👍'));
    kit.clockMs += 1000;
    kit.incoming(ch, 'Alice', encodeReaction(target, '👍'));
    kit.clockMs += 1000;
    kit.incoming(ch, 'Alice', encodeReaction(target, '👍')); // the same person twice counts once
    kit.clockMs += 1000;
    kit.incoming(ch, 'Bea', encodeReaction(target, '❤️'));
    return (ch, target);
  }

  testWidgets('reactions fold into chips under their message, one count per person, and are not messages of their own', (tester) async {
    setSize(tester);
    final (ch, target) = await seed();
    await tester.pumpWidget(host(ConversationScreen(controller: kit.controller, convKey: ch.convKey)));
    await tester.pump();
    expect(find.byKey(Key('reaction-${target.id}-👍')), findsOneWidget);
    expect(find.text('👍 2'), findsOneWidget);
    expect(find.byKey(Key('reaction-${target.id}-❤️')), findsOneWidget);
    expect(find.textContaining('@['), findsNothing, reason: 'the raw reaction text never shows');
  });

  for (final (w, h) in [(375.0, 667.0), (393.0, 852.0)]) {
    for (final scale in [1.0, 2.0, 3.1]) {
      for (final b in Brightness.values) {
        testWidgets('chips fit ${w.toInt()} wide at text x$scale ${b.name}; each chip is a 44 pt target', (tester) async {
          setSize(tester, w: w, h: h, scale: scale);
          final (ch, target) = await seed();
          await tester.pumpWidget(host(ConversationScreen(controller: kit.controller, convKey: ch.convKey), brightness: b));
          await tester.pump();
          final ex = tester.takeException();
          expect(ex, isNull, reason: ex is FlutterError ? ex.diagnostics.map((n) => n.toStringDeep()).join('\n') : '$ex');
          final chip = find.byKey(Key('reaction-${target.id}-👍'));
          expect(chip, findsOneWidget);
          expect(tester.getSize(chip).height, greaterThanOrEqualTo(44));
          expect(tester.getTopRight(chip).dx, lessThanOrEqualTo(w));
        });
      }
    }
  }
}
