// Banners, the composer (never locked: build 76), and every main screen at phone / iPad
// sizes, text scale 2.5 and dark mode (no overflow, 48 dp targets, labelled targets).
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/chat_controller.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:meshsonar/ui/chat/channel_detail_screen.dart';
import 'package:meshsonar/ui/chat/chat_banner_host.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';

import 'chat_kit.dart';
import '../../support/semantics_audit.dart';

/// The chat streams were made outside the test's fake-async zone: let the real event loop deliver, then build.
Future<void> flush(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
  await tester.pump();
}

void main() {
  late ChatKit kit;
  setUp(() => kit = ChatKit());
  tearDown(() => kit.dispose());

  group('The composer is never locked (build 76)', () {
    testWidgets('typing and sending always work; no lock notice exists', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      await tester.pumpWidget(host(ConversationScreen(controller: kit.controller, convKey: ch.convKey)));
      await tester.pump();
      expect(find.byKey(const Key('composer-field')), findsOneWidget);
      expect(find.byKey(const Key('composer-locked')), findsNothing);
      expect(find.textContaining('car is moving'), findsNothing);
      expect(kit.controller.send(ch.convKey, 'from the road').error, isNull);
    });
  });

  group('Banners', () {
    testWidgets('an incoming message shows a banner that opens the conversation; muted and the open conversation do not', (tester) async {
      setSize(tester);
      final ch = await kit.channel(1, 'Ohio');
      final quiet = await kit.channel(2, 'Quiet');
      kit.service.setNotifyMode(radioA, quiet.convKey, NotifyMode.muted);
      final holder = ValueNotifier<ChatController?>(kit.controller);
      await tester.pumpWidget(host(ChatBannerHost(controllerListenable: holder, visibleFor: const Duration(seconds: 2), child: const Scaffold(body: Center(child: Text('shell'))))));
      kit.incoming(quiet, 'Q', 'muted chatter');
      await flush(tester);
      expect(find.byKey(const Key('chat-banner')), findsNothing);
      kit.incoming(ch, 'Ann', 'hello from Ann');
      await flush(tester);
      expect(find.byKey(const Key('chat-banner')), findsOneWidget);
      expect(find.text('Ann in Ohio'), findsOneWidget);
      await tester.tap(find.byKey(const Key('chat-banner')));
      await tester.pumpAndSettle();
      expect(find.byType(ConversationScreen), findsOneWidget);
      kit.incoming(ch, 'Ann', 'while looking');
      await flush(tester);
      expect(find.byKey(const Key('chat-banner')), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('Layouts: phone, iPad, text scale 2.5, dark', () {
    final configs = <String, (double, double, double, Brightness)>{
      'iPhone light': (390, 844, 1.0, Brightness.light),
      'iPhone 2.5x dark': (390, 844, 2.5, Brightness.dark),
      'iPad light': (820, 1180, 1.0, Brightness.light),
      'iPad landscape 1.5x dark': (1180, 820, 1.5, Brightness.dark),
      // WP14: AX2 (2.0) and AX5 (3.1) at every shipped width.
      '393 AX2': (393, 852, 2.0, Brightness.light),
      '393 AX5': (393, 852, 3.1, Brightness.light),
      '375 AX2': (375, 667, 2.0, Brightness.light),
      '375 AX5': (375, 667, 3.1, Brightness.dark),
      '744 AX2': (744, 1133, 2.0, Brightness.light),
      '744 AX5': (744, 1133, 3.1, Brightness.light),
      '1024 AX2': (1024, 768, 2.0, Brightness.light),
      '1024 AX5': (1024, 768, 3.1, Brightness.dark),
    };

    Future<void> seed() async {
      await kit.connect();
      final ch = await kit.channel(1, 'Ohio');
      final h = await kit.channel(2, '#hamradio', kind: ChannelKind.hashtag);
      kit.bob();
      kit.incoming(ch, 'Ann with a rather long display name', 'A long message that has to wrap over several lines because people write paragraphs on a mesh network too, with https://meshsonar.com/channels in it and an @[Me] mention');
      kit.incoming(h, 'Bo', 'short');
      kit.service.setPinned(radioA, h.convKey, true);
      await kit.store.channels.save(Channel(radioId: radioA, slot: 0, name: '#wardriving', kind: ChannelKind.system), secret: Uint8List0.value);
      kit.service.recordOwnPing(radioA, 0);
      kit.sink.failNext = const RadioRejected('x');
      kit.service.send(radioId: radioA, convKey: ch.convKey, text: 'this one fails');
      await kit.service.pump();
    }

    for (final e in configs.entries) {
      final (w, h, scale, b) = e.value;
      testWidgets('${e.key}: conversation with a failed message and long text', (tester) async {
        setSize(tester, w: w, h: h, scale: scale);
        await seed();
        final ch = kit.store.channels.bySlot(radioA, 1)!;
        // Read, so the thread opens at the newest message (with unread it opens at the first unread, C-U4).
        kit.service.markRead(ch.convKey);
        await tester.pumpWidget(host(ConversationScreen(controller: kit.controller, convKey: ch.convKey), brightness: b));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final failed = kit.service.page(ch.convKey).messages.firstWhere((m) => m.text == 'this one fails');
        expect(find.byKey(Key('retry-${failed.id}')), findsOneWidget, reason: 'the red bubble with its retry arrow');
        final sem = tester.ensureSemantics();
        await tester.pump();
        expectHeader(tester);
        sem.dispose();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      });
      testWidgets('${e.key}: channel info', (tester) async {
        setSize(tester, w: w, h: h, scale: scale);
        await seed();
        final ch = kit.store.channels.bySlot(radioA, 1)!;
        final sem = tester.ensureSemantics();
        await tester.pumpWidget(host(ChannelDetailScreen(controller: kit.controller, channelId: ch.id!), brightness: b));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expectHeader(tester);
        sem.dispose();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      });
    }
  });
}

class Uint8List0 {
  static final value = Uint8List.fromList(List.filled(16, 3));
}
