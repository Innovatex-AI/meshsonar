// Build 86 Channel info > People heard here: who wrote lately, most active first; hiding someone drops their channel
// messages everywhere and the row says Blocked; showing them again brings them back.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/ui/chat/channel_detail_screen.dart';

import 'chat_kit.dart';

void main() {
  late ChatKit kit;
  setUp(() => kit = ChatKit());
  tearDown(() => kit.dispose());

  testWidgets('most active first; hide and show again from the row', (tester) async {
    setSize(tester, w: 375, h: 667);
    final ch = await kit.channel(1, 'Ohio', kind: ChannelKind.hashtag);
    kit.incoming(ch, 'Bo', 'one');
    kit.clockMs += 1000;
    kit.incoming(ch, 'Ann', 'two');
    kit.clockMs += 1000;
    kit.incoming(ch, 'Ann', 'three');
    await tester.pumpWidget(host(ChannelDetailScreen(controller: kit.controller, channelId: ch.id!)));
    await tester.pumpAndSettle();
    final ann = find.byKey(const Key('person-Ann'));
    final bo = find.byKey(const Key('person-Bo'));
    await tester.scrollUntilVisible(bo, 200, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(ann), alignment: 0.4);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(ann).dy, lessThan(tester.getTopLeft(bo).dy), reason: 'Ann wrote more');
    expect(find.text('2 messages'), findsOneWidget);
    await tester.tap(ann);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('person-toggle')));
    await tester.pumpAndSettle();
    expect(kit.service.blockedSenders.isBlocked('Ann'), isTrue);
    expect(find.descendant(of: ann, matching: find.text('Blocked')), findsOneWidget);
    kit.incoming(ch, 'Ann', 'you should not see this');
    expect(kit.service.page(ch.convKey).messages.any((m) => m.text.contains('should not')), isFalse);
    await tester.tap(ann);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('person-toggle')));
    await tester.pumpAndSettle();
    expect(kit.service.blockedSenders.isBlocked('Ann'), isFalse);
  });
}
