// CR4 (chat + radio round): hop names with ambiguity and the roster fallback, the route a sent DM actually used, the info card
// under a long-pressed bubble, the details sheet's repeats, and the path map.
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Route;
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/hop_resolver.dart';
import 'package:meshsonar/chat/message_info.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:meshsonar/ui/chat/message_info_card.dart';
import 'package:meshsonar/ui/contacts/message_details.dart';

import 'chat_kit.dart';

Contact rep(String key, String name, {double? lat, double? lon, ContactType type = ContactType.repeater}) =>
    Contact(radioId: radioA, publicKey: key.padRight(64, '0'), type: type, name: name, lat: lat, lon: lon);

ChatMessage msg({bool out = false, ConvKind kind = ConvKind.dm, String? sentPath, int? sentHashSize, int? pathLen, String? pathHashes, int repeats = 0, Route? route}) =>
    ChatMessage(
      id: 'x',
      radioId: radioA,
      convKind: kind,
      convKey: kind == ConvKind.channel ? 'c:1' : 'd:bob',
      direction: out ? Direction.outgoing : Direction.incoming,
      senderName: out ? null : 'Ann',
      tsSender: 1000,
      tsLocalMs: 1000000,
      text: 'hi',
      state: out ? MessageState.sent : MessageState.received,
      dedupeKey: 'k',
      sentPath: sentPath,
      sentHashSize: sentHashSize,
      pathLen: pathLen,
      pathHashes: pathHashes,
      repeatsHeard: repeats,
      route: route,
    );

void main() {
  group('HopResolver', () {
    test('radio contact first; roster fills the name and position the radio lacks; ambiguity and unknown are explicit', () {
      final r = HopResolver(
        contacts: [rep('a1', 'Ridge'), rep('b2aa', 'Hill'), rep('b2bb', 'Hollow'), rep('c3', 'Not a repeater', type: ContactType.companion)],
        roster: const [
          RosterNode(key: 'a1000000', name: 'Ridge (roster)', lat: 40.0, lon: -83.0),
          RosterNode(key: 'd4cc', name: 'Tower', lat: 39.9, lon: -82.9),
          RosterNode(key: 'e5aa', name: 'East A', lat: 1, lon: 1),
          RosterNode(key: 'e5bb', name: 'East B', lat: 2, lon: 2),
        ],
      );
      final ridge = r.resolve('A1');
      expect((ridge.name, ridge.source, ridge.ambiguous), ('Ridge', HopSource.radio, false));
      expect(r.resolve('b2').ambiguous, isTrue);
      expect(r.resolve('b2').candidates, ['Hill', 'Hollow']);
      expect(r.resolve('b2').label, 'Hill or Hollow');
      final tower = r.resolve('d4');
      expect((tower.name, tower.source, tower.lat), ('Tower', HopSource.roster, 39.9));
      expect(r.resolve('e5').description, 'East A or East B');
      expect(r.resolve('c3').known, isFalse, reason: 'only repeaters and rooms name a hop');
      expect(r.resolve('ff').description, 'Unknown repeater');
    });
  });

  group('messageInfo', () {
    final res = HopResolver(contacts: [rep('01', 'One'), rep('02', 'Two'), rep('09', 'Nine')]);
    final bob = Contact(radioId: radioA, publicKey: bobKey, type: ContactType.companion, name: 'Bob', outPath: Uint8List.fromList([9]), outPathLen: 1);

    test('a sent DM shows the route it used, not the contact route of today', () {
      final i = messageInfo(msg(out: true, sentPath: '0102', sentHashSize: 1, route: Route.direct), resolver: res, contact: bob, peer: 'Bob');
      expect(i.hops, ['One', 'Two']);
      expect(i.routeIsActual, isTrue);
      expect(i.chips, ['You', 'One', 'Two', 'Bob']);
    });

    test('a sent DM from before routes were recorded falls back to the saved route, marked as such', () {
      final i = messageInfo(msg(out: true, route: Route.direct), resolver: res, contact: bob, peer: 'Bob');
      expect(i.hops, ['Nine']);
      expect(i.routeIsActual, isFalse);
    });

    test('a sent channel message says how many repeaters heard it', () {
      expect(messageInfo(msg(out: true, kind: ConvKind.channel)).routeWord, 'Sent by flood');
      expect(messageInfo(msg(out: true, kind: ConvKind.channel, repeats: 2)).routeWord, 'Heard by 2 repeaters');
    });

    test('relayedBySummary: distinct, first heard first, capped', () {
      MessageRepeat r(String p) => MessageRepeat(messageId: 'x', heardMs: 0, pathHashes: p, hashSize: 1, hops: p.length ~/ 2);
      final v = repeatViews(msg(out: true, kind: ConvKind.channel), [r('01'), r('0102'), r('02'), r('09')], res);
      expect(relayedBySummary(v), 'One, Two +1');
    });
  });

  group('widgets', () {
    late ChatKit kit;
    setUp(() {
      kit = ChatKit();
      MessagePathMapScreen.mapBuilder = (context, paths) =>
          Text('MAP ${[for (final p in paths.drawn) '${p.n}:${p.names.join('>')}'].join(' ')}', key: const Key('fake-map'));
    });
    tearDown(() {
      kit.dispose();
      MessagePathMapScreen.mapBuilder = null;
    });

    Future<(Channel, ChatMessage)> sentWithRepeats(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      kit.store.contacts.upsert(rep('a1', 'Ridge', lat: 40.0, lon: -83.0));
      kit.store.contacts.upsert(rep('b2', 'Hill'));
      final ch = await kit.channel(1, 'Ohio');
      kit.sink.connected = true;
      final m = kit.service.send(radioId: radioA, convKey: ch.convKey, text: 'on my way');
      await kit.service.pump();
      final ts = kit.store.messages.get(m.id)!.tsSender;
      kit.service.handleInbound(InboundRepeatHeard(radioId: radioA, channelSlot: 1, timestamp: ts, text: 'Me: on my way', pathHashes: 'a1', hops: 1, snr: 6.5, rssi: -92));
      kit.service.handleInbound(InboundRepeatHeard(radioId: radioA, channelSlot: 1, timestamp: ts, text: 'Me: on my way', pathHashes: 'b2a1', hops: 2, snr: -3, rssi: -110));
      return (ch, kit.store.messages.get(m.id)!);
    }

    testWidgets('details of a sent channel message: the map has each path it took, and a row opens one alone (the map is inside Details, R4)', (tester) async {
      final (_, m) = await sentWithRepeats(tester);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: MessageDetails(chat: kit.service, messageId: m.id))));
      await tester.pumpAndSettle();
      expect(find.text('Heard'), findsOneWidget);
      expect(find.text('Heard by 2 repeaters'), findsOneWidget);
      await tester.tap(find.byKey(const Key('details-map')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('path-map-screen')), findsOneWidget);
      expect(find.text('MAP 1:Ridge 2:Hill>Ridge'), findsOneWidget);
      expect(find.text('Paths it took'), findsOneWidget);
      expect(find.byKey(const Key('path-row-1')), findsOneWidget, reason: 'both paths are listed under the map');
      await tester.tap(find.byKey(const Key('path-row-1')));
      await tester.pumpAndSettle();
      expect(find.text('MAP 2:Hill>Ridge'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('repeat-1')));
      await tester.tap(find.byKey(const Key('repeat-1')));
      await tester.pumpAndSettle();
      expect(find.text('MAP 2:Hill>Ridge'), findsOneWidget, reason: 'a row opens its own path alone');
    });

    testWidgets('details of a received message with known hops: the chain sender › hops › you, Hops, hash size, signal, the times', (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      kit.store.contacts.upsert(rep('a1', 'Ridge'));
      final ch = await kit.channel(1, 'Ohio');
      kit.service.handleInbound(InboundChannelText(radioId: radioA, channelSlot: 1, timestamp: kit.clockMs ~/ 1000 - 60, text: 'Ann: hello', snr: 4.25, pathLen: 1, pathHashes: 'a1', hashSize: 1, rssi: -97));
      final m = kit.store.messages.page(ch.convKey).messages.single;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: MessageDetails(chat: kit.service, messageId: m.id))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hop-chain')), findsOneWidget);
      expect(find.textContaining('SNR 4.3 dB · RSSI -97 dBm'), findsOneWidget);
      for (final label in ['Hops', 'Path hash size', 'Signal', 'Sent', 'Received']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('1-byte'), findsOneWidget);
      expect(find.text('Original send time'), findsNothing, reason: 'only when the sender clock was adjusted');
      expect(find.text('Their clock'), findsNothing);
    });

    testWidgets('details of a message from a clearly wrong clock: Sent is marked Adjusted, with the original send time', (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final ch = await kit.channel(1, 'Ohio');
      kit.service.handleInbound(InboundChannelText(radioId: radioA, channelSlot: 1, timestamp: 1000, text: 'Ann: from 1970'));
      final m = kit.store.messages.page(ch.convKey).messages.single;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: MessageDetails(chat: kit.service, messageId: m.id))));
      await tester.pumpAndSettle();
      expect(find.textContaining('· Adjusted'), findsOneWidget);
      expect(find.text('Original send time'), findsOneWidget);
    });

    testWidgets('details lists every repeat with who relayed it, the path, signal and delay', (tester) async {
      final (_, m) = await sentWithRepeats(tester);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: MessageDetails(chat: kit.service, messageId: m.id))));
      await tester.pumpAndSettle();
      expect(find.text('REPEATS (2)'), findsOneWidget);
      expect(find.text('Relayed by Ridge'), findsOneWidget);
      expect(find.text('Relayed by Hill'), findsOneWidget);
      expect(find.textContaining('SNR 6.5 · RSSI -92'), findsOneWidget);
      expect(find.byKey(const Key('details-map')), findsOneWidget);
    });
  });
}
