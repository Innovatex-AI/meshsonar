// The composer's + menu (official MeshCore order): My Contact Info, Share Contact, Share Channel and Share Location from
// Map put a link or position in the field (never send by themselves); Quick Messages toggles the strip.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/chat/mesh_links.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/ui/chat/composer_plus.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';
import 'package:meshsonar/ui/chat/message_menu.dart';

import 'chat_kit.dart';
import '../../support/composer_plus.dart';

void main() {
  late ChatKit kit;
  setUp(() {
    kit = ChatKit();
    MessageMenu.useContextMenu = false;
  });
  tearDown(() => kit.dispose());

  String field(WidgetTester t) => t.widget<EditableText>(find.descendant(of: find.byKey(const Key('composer-field')), matching: find.byType(EditableText))).controller.text;

  Future<void> open(WidgetTester tester, String convKey) async {
    setSize(tester);
    await tester.pumpWidget(host(ConversationScreen(controller: kit.controller, convKey: convKey)));
    await tester.pump();
  }

  testWidgets('the menu lists the official items in order, and nothing is sent by picking one', (tester) async {
    kit.bob();
    await open(tester, ConvKey.dm(bobKey));
    await openPlus(tester);
    final labels = ['My Contact Info', 'Share Channel', 'Share Contact', 'Share Location from Map', 'Quick Messages'];
    final ys = [for (final l in labels) tester.getCenter(find.text(l)).dy];
    expect(ys, [...ys]..sort(), reason: 'official order');
    await tester.tap(find.byKey(const Key('composer-my-contact')));
    await tester.pumpAndSettle();
    final link = MeshLinks.parse(field(tester));
    expect(link, isA<ContactLink>());
    expect((link as ContactLink).publicKey, radioA);
    expect(link.name, 'Me');
    expect(kit.sink.directs, isEmpty);
  });

  testWidgets('Share Contact picks one contact and puts its link in; Share Channel puts the channel link in', (tester) async {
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

    await tester.enterText(find.byKey(const Key('composer-field')), '');
    await plusItem(tester, 'composer-share-channel');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('share-channel-2')));
    await tester.pumpAndSettle();
    final l = MeshLinks.parse(field(tester));
    expect(l, isA<ChannelLink>());
    expect((l as ChannelLink).name, 'Crew');
    expect(l.secret, List.filled(16, 3));
    expect(kit.sink.channels, isEmpty);
  });

  testWidgets('a link that does not fit after the text says so and leaves the text alone', (tester) async {
    kit.bob();
    await open(tester, ConvKey.dm(bobKey));
    final long = 'x' * 120;
    await tester.enterText(find.byKey(const Key('composer-field')), long);
    await tester.pump();
    await plusItem(tester, 'composer-my-contact');
    await tester.pumpAndSettle();
    expect(field(tester), long);
    expect(find.textContaining('Shorten the message by'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Share Location from Map: pan under the cross, Share this spot puts the position in', (tester) async {
    setSize(tester);
    LatLng? got;
    await tester.pumpWidget(host(Builder(
      builder: (context) => TextButton(onPressed: () async => got = await pickMapSpot(context, start: const LatLng(40.0, -83.0), tiles: false), child: const Text('go')),
    )));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('map-spot-crosshair')), findsOneWidget);
    await tester.tap(find.byKey(const Key('map-spot-share')));
    await tester.pumpAndSettle();
    expect(got!.latitude, closeTo(40.0, 1e-6));
    expect(mapSpotText(got!), 'Location: 40.00000, -83.00000');
  });
}
