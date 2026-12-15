// The composer's "+" (messaging plan r2, 4.5 rule 5; MeshCore One ChatShareMenu minus Pixel Paint): Share location (with
// MeshTrack in the build), Share contact, Share my info, Quick messages. Each puts text in the box; nothing sends by itself.
// Not in rooms. Photo, Share Channel and Share Location from Map are gone (D4, R13, R17).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/mesh_links.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';

import 'chat_kit.dart';
import '../../support/composer_plus.dart';

void main() {
  late ChatKit kit;
  setUp(() => kit = ChatKit());
  tearDown(() => kit.dispose());

  String field(WidgetTester t) => t.widget<EditableText>(find.descendant(of: find.byKey(const Key('composer-field')), matching: find.byType(EditableText))).controller.text;

  Future<void> open(WidgetTester tester, String convKey) async {
    setSize(tester);
    await tester.pumpWidget(host(ConversationScreen(controller: kit.controller, convKey: convKey)));
    await tester.pump();
  }

  testWidgets('the items in order; Share my info puts my contact link in and nothing is sent', (tester) async {
    kit.bob();
    await open(tester, ConvKey.dm(bobKey));
    await openPlus(tester);
    final labels = ['Share contact', 'Share my info', 'Quick messages'];
    final ys = [for (final l in labels) tester.getCenter(find.text(l)).dy];
    expect(ys, [...ys]..sort());
    for (final gone in ['Photo', 'Share Channel', 'Share Location from Map', 'My Contact Info']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    await tester.tap(find.byKey(const Key('composer-my-info')));
    await tester.pumpAndSettle();
    final link = MeshLinks.parse(field(tester));
    expect(link, isA<ContactLink>());
    expect((link as ContactLink).publicKey, radioA);
    expect(link.name, 'Me');
    expect(kit.sink.directs, isEmpty);
  });

  testWidgets('Share contact picks one contact and puts its link in', (tester) async {
    kit.bob();
    final ch = await kit.channel(2, 'Crew');
    await open(tester, ch.convKey);
    await plusItem(tester, 'composer-share-contact');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('share-contact-sheet')), findsOneWidget);
    await tester.tap(find.byKey(Key('share-contact-${bobKey.substring(0, 8)}')));
    await tester.pumpAndSettle();
    final c = MeshLinks.parse(field(tester));
    expect(c, isA<ContactLink>());
    expect((c as ContactLink).publicKey, bobKey);
    expect(kit.sink.channels, isEmpty);
  });

  testWidgets('a link after a long text goes in whole: nothing is cut, the counter says it is over', (tester) async {
    kit.bob();
    await open(tester, ConvKey.dm(bobKey));
    final long = 'x' * 120;
    await tester.enterText(find.byKey(const Key('composer-field')), long);
    await tester.pump();
    await plusItem(tester, 'composer-my-info');
    await tester.pumpAndSettle();
    expect(field(tester), startsWith('$long meshcore://contact/add?'));
    expect(find.byKey(const Key('composer-counter')), findsOneWidget);
  });

  testWidgets('no "+" in a room', (tester) async {
    kit.store.contacts.upsert(const Contact(radioId: radioA, publicKey: 'e0e0000000000000000000000000000000000000000000000000000000000001', type: ContactType.room, name: 'North room'));
    await open(tester, ConvKey.room('e0e000000000'));
    expect(find.byKey(const Key('composer-plus')), findsNothing);
  });
}
