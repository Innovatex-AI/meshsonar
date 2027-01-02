// A channel message to its sender: the menu, each action, several people with the name, nobody found, block with Undo; the
// advert ahead of the first direct message; blocked people hidden everywhere.
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:meshsonar/chat/sender_resolver.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';
import 'package:meshsonar/ui/contacts/found_person.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart' show dismissAppToast;

import '../../chat/contact_support.dart' show FakeRadioPort, keyN;
import 'chat_kit.dart';

void main() {
  late ChatKit kit;
  late FakeRadioPort port;
  late Channel ch;
  setUp(() {
    kit = ChatKit();
    port = FakeRadioPort();
    kit.service.contacts.attach(port);
  });
  tearDown(() {
    debugSiteSearch = null;
    dismissAppToast();
    kit.dispose();
  });

  Future<void> open(WidgetTester tester, {double scale = 1, double h = 844, String text = 'Anyone near the lake today?'}) async {
    setSize(tester, h: h, scale: scale);
    ch = await kit.channel(1, 'Public');
    kit.incoming(ch, 'Ann', text);
    await tester.pumpWidget(host(ConversationScreen(controller: kit.controller, convKey: ch.convKey)));
    await tester.pump();
    await tester.pump();
  }

  ChatMessage last() => kit.service.page(ch.convKey).messages.first;
  Future<void> sheet(WidgetTester tester, [ChatMessage? m]) async {
    final box = tester.getRect(find.byKey(Key('bubble-${(m ?? last()).id}')));
    await tester.tapAt(box.topLeft + const Offset(30, 12)); // at large text the composer can cover the middle
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sender-sheet')), findsOneWidget);
  }

  Future<void> act(WidgetTester tester, String id) async {
    await tester.ensureVisible(find.byKey(Key('sender-$id')));
    await tester.tap(find.byKey(Key('sender-$id')));
    await tester.pumpAndSettle();
  }

  String typed(WidgetTester tester) => tester.widget<CupertinoTextField>(find.byKey(const Key('composer-field'))).controller!.text;
  void advert(int n, {int at = 1000, String name = 'Ann'}) => kit.store.adverts
      .noteHeard(AdvertSeen(radioId: radioA, publicKey: keyN(n), type: ContactType.companion, name: name, firstTsMs: at, lastTsMs: at));

  testWidgets('Mention, Reply and Copy', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await open(tester);
    await sheet(tester);
    await act(tester, 'mention');
    expect(typed(tester), '@[Ann] ');
    await sheet(tester);
    await act(tester, 'copy');
    expect(copied, 'Anyone near the lake today?');
    await tester.pump(const Duration(seconds: 5));
    await sheet(tester);
    await act(tester, 'info');
    expect(find.byKey(const Key('sender-sheet')), findsNothing);
  });

  testWidgets('Add contact: the key comes from an advert that was heard, and the radio gets it', (tester) async {
    advert(1);
    await open(tester);
    await sheet(tester);
    await act(tester, 'add');
    expect(port.written.single.publicKey, keyN(1));
    expect(port.written.single.name, 'Ann');
    expect(find.text('Added Ann.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await sheet(tester);
    expect(find.text('Contact'), findsOneWidget, reason: 'a contact now');
  });

  testWidgets('Message: added, then the chat with them opens; our advert goes ahead of the first message only', (tester) async {
    debugSiteSearch = (q) async => [SenderMatch(publicKey: keyN(7), name: 'Ann', source: SenderSource.site)];
    var adverts = 0;
    kit.service.sendOwnAdvert = () async {
      adverts++;
      return true;
    };
    await open(tester);
    await sheet(tester);
    await act(tester, 'message');
    expect(port.table.containsKey(keyN(7)), isTrue);
    final dm = ConvKey.dm(keyN(7));
    expect(tester.widget<ConversationScreen>(find.byType(ConversationScreen).last).convKey, dm);
    expect(adverts, 0, reason: 'only with a message');
    final m = kit.service.send(radioId: radioA, convKey: dm, text: 'Hi Ann');
    await tester.runAsync(() => kit.service.pump());
    await settle(tester);
    expect(adverts, 1);
    expect(find.byKey(Key('bubble-${m.id}')), findsOneWidget);
    expect(kit.sink.directs, isEmpty, reason: 'the message waits behind the advert');
    expect(find.byKey(Key('intro-${m.id}')), findsOneWidget);
    kit.clockMs += 7000;
    await tester.runAsync(() => kit.service.pump());
    expect(kit.sink.directs.single.text, 'Hi Ann');
    kit.service.send(radioId: radioA, convKey: dm, text: 'Second');
    kit.clockMs += 60000;
    await tester.runAsync(() => kit.service.pump());
    await tester.pump();
    expect(adverts, 1);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('several people with the name: the person picks', (tester) async {
    advert(1, at: kit.clockMs - 3600000);
    advert(2, at: kit.clockMs - 60000);
    await open(tester);
    await sheet(tester);
    await act(tester, 'add');
    expect(find.text('Which Ann?'), findsOneWidget);
    expect(port.written, isEmpty);
    final a = find.byKey(Key('choose-${keyN(1).substring(0, 8)}')), b = find.byKey(Key('choose-${keyN(2).substring(0, 8)}'));
    expect(tester.getTopLeft(b).dy, lessThan(tester.getTopLeft(a).dy), reason: 'the newest first');
    expect(find.textContaining('key\u00a0${keyN(1).substring(0, 8)}'), findsOneWidget);
    await tester.tap(a);
    await tester.pumpAndSettle();
    expect(port.written.single.publicKey, keyN(1));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('nobody: says so and puts the question in the message box without sending it', (tester) async {
    debugSiteSearch = (q) async => const [];
    await open(tester);
    await sheet(tester);
    await act(tester, 'message');
    expect(find.text('Ann was not found'), findsOneWidget);
    expect(find.textContaining('could not be reached'), findsNothing);
    await act(tester, 'ask');
    expect(typed(tester), '@[Ann] please send an advert');
    await tester.runAsync(() => kit.service.pump());
    expect(kit.sink.channels, isEmpty);
  });

  testWidgets('the website away: says that, and Look again asks it again', (tester) async {
    var n = 0;
    debugSiteSearch = (q) async {
      if (n++ == 0) throw StateError('offline');
      return [SenderMatch(publicKey: keyN(7), name: 'Ann', source: SenderSource.site)];
    };
    await open(tester);
    await sheet(tester);
    await act(tester, 'add');
    expect(find.textContaining('could not be reached'), findsOneWidget);
    await act(tester, 'back');
    expect(port.written.single.publicKey, keyN(7));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a nickname shows in the thread and on the sheet; what goes on air keeps the real name', (tester) async {
    advert(1);
    kit.service.contacts.rename(keyN(1), 'Sis');
    await open(tester);
    expect(find.text('Sis'), findsWidgets);
    await sheet(tester);
    expect(tester.widget<Text>(find.byKey(const Key('sender-name'))).data, 'Sis');
    await act(tester, 'mention');
    expect(typed(tester), '@[Ann] ');
  });

  testWidgets('Block hides their channel and direct messages and the row; Undo brings them back', (tester) async {
    kit.store.contacts.upsert(Contact(radioId: radioA, publicKey: keyN(1), type: ContactType.companion, name: 'Ann'));
    await open(tester);
    kit.service.handleInbound(InboundDirectText(radioId: radioA, senderPrefix: keyN(1).substring(0, 12), timestamp: kit.clockMs ~/ 1000, text: 'private', snr: 6, pathLen: 1));
    expect(kit.controller.conversationRows().any((r) => r.key == ConvKey.dm(keyN(1))), isTrue);
    await sheet(tester);
    await act(tester, 'block');
    expect(find.textContaining('near the lake'), findsNothing);
    expect(kit.service.people.isBlocked(keyN(1)), isTrue);
    expect(kit.controller.conversationRows().any((r) => r.key == ConvKey.dm(keyN(1))), isFalse);
    expect(kit.service.search('private'), isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('near the lake', findRichText: true), findsOneWidget);
    expect(kit.controller.conversationRows().any((r) => r.key == ConvKey.dm(keyN(1))), isTrue);
  });

  for (final scale in [1.0, 2.0, 3.1]) {
    testWidgets('the sheet fits at text x$scale', (tester) async {
      debugSiteSearch = (q) async => const [];
      await open(tester, scale: scale, h: scale > 3 ? 1194 : 844, text: 'Hi');
      await sheet(tester);
      expect(tester.takeException(), isNull);
      await act(tester, 'message');
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('sender-none')), findsOneWidget);
    });
  }
}
