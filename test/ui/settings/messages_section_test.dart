// Build 77 (redesign round 5 S1, S3, M1; round 3 rule 10): Settings > Messages > Message delivery (direct tries, flood
// tries, flood fallback, the radio's own "Confirm delivery twice" switch), the chat rows that were More > Chat
// settings, and Storage & diagnostics > Message log (shown in the app's time, copied in UTC with secrets hidden).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/delivery_settings.dart';
import 'package:meshsonar/chat/message_log.dart';
import 'package:meshsonar/chat/quick_replies.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/settings/diagnostics_section.dart';
import 'package:meshsonar/ui/settings/messages_section.dart';
import 'package:meshsonar/ui/settings/settings_kit.dart';

import '../chat/chat_kit.dart';
import '../fakes.dart';

Widget _rows(Widget child, Harness h) => AppScope(
      state: h.state,
      child: host(Scaffold(body: SettingsAnchors(keys: <String, GlobalKey>{}, highlighted: null, child: SingleChildScrollView(child: child)))),
    );

void main() {
  test('deliveryCaption says the plan in words', () {
    expect(deliveryCaption(DeliverySettings.defaults), '4 direct tries, then 4 by flood.');
    expect(deliveryCaption(const DeliverySettings(directTries: 1, floodTries: 2)), '1 direct try, then 2 by flood.');
    expect(deliveryCaption(const DeliverySettings(directTries: 2, floodTries: 0)), '2 direct tries, no flood.');
    expect(deliveryCaption(const DeliverySettings(directTries: 3, floodTries: 0)), '3 direct tries, no flood.');
  });

  group('Message delivery rows', () {
    testWidgets('defaults 4 / 4; official ranges 0 to 10; a choice is saved in the chat database and read by new messages', (tester) async {
      setSize(tester, h: 1200);
      final kit = ChatKit();
      addTearDown(kit.dispose);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(_rows(DeliveryRows(controller: kit.controller), h));
      Slider slider(String id) => tester.widget<Slider>(find.byKey(Key('$id-slider')));
      expect(slider('delivery-direct').value, 4);
      expect(slider('delivery-flood').value, 4);
      expect(find.byKey(const Key('delivery-fallback')), findsNothing, reason: 'no separate switch: Flood attempts 0 is off, as in the official app');
      expect(find.text('New messages: 4 direct tries, then 4 by flood. Up to 8 tries in all.'), findsOneWidget);
      for (final id in ['delivery-direct', 'delivery-flood']) {
        expect(slider(id).min, 0);
        expect(slider(id).max, 10);
      }
      expect(find.text('Direct message attempts: 4'), findsOneWidget);
      expect(find.text('Flood attempts: 4'), findsOneWidget);

      slider('delivery-direct').onChanged!(2);
      await tester.pumpAndSettle();
      expect(kit.controller.deliverySettings.directTries, 2);
      expect(DeliverySettingsStore(kit.store.db).load().directTries, 2, reason: 'kept in the chat database');
      slider('delivery-flood').onChanged!(10);
      await tester.pumpAndSettle();
      expect(kit.controller.deliverySettings, const DeliverySettings(directTries: 2, floodTries: 10));
      expect(find.text('New messages: 2 direct tries, then 10 by flood. Up to 12 tries in all.'), findsOneWidget);

      slider('delivery-flood').onChanged!(0);
      await tester.pumpAndSettle();
      expect(kit.controller.deliverySettings.floodFallback, isFalse);
      expect(kit.controller.deliverySettings.totalTries, 2);
      expect(find.text('New messages: 2 direct tries, no flood. Up to 2 tries in all.'), findsOneWidget);
    });

    test('a saved "Flood fallback off" from before the overhaul reads as Flood attempts 0', () {
      final kit = ChatKit();
      addTearDown(kit.dispose);
      kit.store.db.putSetting(DeliverySettingsStore.fallbackKey, '0');
      kit.store.db.putSetting(DeliverySettingsStore.floodKey, '3');
      expect(DeliverySettingsStore(kit.store.db).load().floodTries, 0);
    });

    testWidgets('Direct message acks 1 or 2: the radio\'s own setting, off with the reason while no radio is connected', (tester) async {
      setSize(tester, h: 1200);
      final kit = ChatKit();
      addTearDown(kit.dispose);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(_rows(DeliveryRows(controller: kit.controller), h));
      expect(find.descendant(of: find.byKey(const Key('delivery-confirm-twice')), matching: find.textContaining('Connect your radio to change it')), findsOneWidget);
      expect(find.text('Direct message acks'), findsOneWidget);
      expect(tester.widget<SegmentedButton<int>>(find.byKey(const Key('delivery-acks-selector'))).onSelectionChanged, isNull);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('Device settings'), findsNothing);
    });

    testWidgets('before a radio has connected once: greyed, with the reason', (tester) async {
      setSize(tester, h: 1200);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(_rows(const DeliveryRows(), h));
      expect(tester.widget<Slider>(find.byKey(const Key('delivery-direct-slider'))).onChanged, isNull);
      expect(tester.widget<Slider>(find.byKey(const Key('delivery-flood-slider'))).onChanged, isNull);
      expect(find.text(chatNotReadyReason), findsNWidgets(2));
    });
  });

  group('the chat rows (were More > Chat settings)', () {
    testWidgets('quick replies, Return sends and Load photos; no second haptics switch', (tester) async {
      setSize(tester, h: 1200);
      final kit = ChatKit();
      addTearDown(kit.dispose);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(_rows(MessagesChatRows(controller: kit.controller), h));
      expect(find.byKey(const Key('page-delivery')), findsOneWidget);
      expect(find.text('4 direct tries, then 4 by flood.'), findsOneWidget);
      expect(find.textContaining('${defaultQuickReplies.length} saved'), findsOneWidget);
      expect(find.byKey(const Key('chat-haptics')), findsNothing, reason: 'Haptics lives in Map & display only');
      expect(loadReturnSends(kit.store), isFalse);
      await tester.tap(find.byKey(const Key('chat-return-sends')));
      await tester.pumpAndSettle();
      expect(loadReturnSends(kit.store), isTrue);
      // Official app v1.41: keep the screen on in conversations. Off by default.
      expect(loadKeepScreenOn(kit.store), isFalse);
      await tester.tap(find.byKey(const Key('chat-keep-screen-on')));
      await tester.pumpAndSettle();
      expect(loadKeepScreenOn(kit.store), isTrue);
      expect(tester.widget<SwitchListTile>(find.byKey(const Key('chat-photos-autoload'))).onChanged, isNull,
          reason: 'no photo controller in this test: greyed with the reason');
      // The order of S1: delivery, Quick replies, Return sends, Load photos.
      final ys = [for (final k in ['page-delivery', 'chat-quick-replies', 'chat-return-sends', 'chat-keep-screen-on', 'chat-photos-autoload']) tester.getTopLeft(find.byKey(Key(k))).dy];
      expect(ys, [...ys]..sort());
    });
  });

  group('Message log', () {
    testWidgets('lines in the app\'s time; Copy gives UTC with a header and secrets hidden', (tester) async {
      setSize(tester, h: 1200);
      final kit = ChatKit();
      addTearDown(kit.dispose);
      kit.service.log.addChat('try 1 of 8 direct', messageId: 'abcdef123456');
      kit.service.log.addChat('note token=supersecret123456789');
      final h = Harness();
      await h.state.init();
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(AppScope(state: h.state, child: host(MessageLogScreen(controller: kit.controller))));
      expect(find.byKey(const Key('message-log-count')), findsOneWidget);
      final at = MessageLog.lineTime(kit.clockMs);
      expect(find.textContaining('$at  = msg abcdef12 try 1 of 8 direct'), findsOneWidget, reason: 'the app\'s own time on screen');
      await tester.tap(find.byKey(const Key('message-log-copy-button')));
      await tester.pump();
      expect(copied, isNotNull);
      expect(copied, contains('MeshSonar message log'));
      expect(copied, contains('Times in UTC'));
      expect(copied, contains(MessageLog.utcStamp(kit.clockMs)));
      expect(copied, contains('Delivery settings: 4 direct attempts, 4 flood attempts'));
      expect(copied, isNot(contains('supersecret123456789')));
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('no chat yet, or nothing logged: says so, nothing to copy', (tester) async {
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(AppScope(state: h.state, child: host(const MessageLogScreen())));
      expect(find.byKey(const Key('message-log-empty')), findsOneWidget);
      expect(find.textContaining('Connect your radio once'), findsOneWidget);
      expect(tester.widget<IconButton>(find.byKey(const Key('message-log-copy'))).onPressed, isNull);
      final kit = ChatKit();
      addTearDown(kit.dispose);
      await tester.pumpWidget(AppScope(state: h.state, child: host(MessageLogScreen(controller: kit.controller))));
      expect(find.textContaining('Nothing logged yet'), findsOneWidget);
    });
  });
}
