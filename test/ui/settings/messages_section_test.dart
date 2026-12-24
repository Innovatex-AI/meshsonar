// Settings > Messages > Message delivery (MeshCore One: attempts on the path, flood fallback, flood attempts; the radio's
// own direct message acks), the chat rows and Chat options (messaging plan r2), and Storage & diagnostics > Message log
// (shown in the app's time, copied in UTC with secrets hidden).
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
import 'package:meshsonar/ui/tools/tools_host.dart' show ToolsHostScope;

import '../../support/tools_ui_rig.dart';
import '../chat/chat_kit.dart';
import '../fakes.dart';

Widget _rows(Widget child, Harness h) => AppScope(
      state: h.state,
      child: host(Scaffold(body: SettingsAnchors(keys: <String, GlobalKey>{}, highlighted: null, child: SingleChildScrollView(child: child)))),
    );

void main() {
  test('deliveryCaption says the plan in words', () {
    expect(deliveryCaption(DeliverySettings.defaults), '4 on the path, then 4 by flood.');
    expect(deliveryCaption(const DeliverySettings(directTries: 1, floodTries: 2)), '1 on the path, then 2 by flood.');
    expect(deliveryCaption(const DeliverySettings(directTries: 2, floodFallback: false)), '2 on the path, no flood.');
  });

  group('Message delivery rows', () {
    testWidgets('MeshCore One: Attempts on path 1 to 4, Fall back to flood, Flood attempts 1 to 4; saved and read by new messages', (tester) async {
      setSize(tester, h: 1200);
      final kit = ChatKit();
      addTearDown(kit.dispose);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(_rows(DeliveryRows(controller: kit.controller), h));
      Slider slider(String id) => tester.widget<Slider>(find.byKey(Key('$id-slider')));
      expect(slider('delivery-direct').value, 4);
      expect(slider('delivery-flood').value, 4);
      for (final id in ['delivery-direct', 'delivery-flood']) {
        expect(slider(id).min, 1);
        expect(slider(id).max, 4);
      }
      expect(find.byKey(const Key('delivery-fallback')), findsOneWidget);
      expect(find.text('Attempts on path: 4'), findsOneWidget);
      expect(find.text('Flood attempts: 4'), findsOneWidget);
      expect(find.text('New messages: 4 on the path, then 4 by flood. Up to 8 tries in all.'), findsOneWidget);

      slider('delivery-direct').onChanged!(2);
      await tester.pumpAndSettle();
      expect(kit.controller.deliverySettings.directTries, 2);
      expect(DeliverySettingsStore(kit.store.db).load().directTries, 2, reason: 'kept in the chat database');
      slider('delivery-flood').onChanged!(3);
      await tester.pumpAndSettle();
      expect(find.text('New messages: 2 on the path, then 3 by flood. Up to 5 tries in all.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('delivery-fallback')));
      await tester.pumpAndSettle();
      expect(kit.controller.deliverySettings.floodFallback, isFalse);
      expect(kit.controller.deliverySettings.totalTries, 2);
      expect(find.byKey(const Key('delivery-flood')), findsNothing, reason: 'the count shows only with the fallback on');
      expect(find.text('New messages: 2 on the path, no flood. Up to 2 tries in all.'), findsOneWidget);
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
      expect(find.descendant(of: find.byKey(const Key('delivery-confirm-twice')), matching: find.byType(Switch)), findsNothing, reason: '1 or 2, not a switch');
      expect(find.textContaining('Device settings'), findsNothing);
    });

    testWidgets('Direct message acks with a radio: 2 is written and read back; a tap on the one already picked does nothing', (tester) async {
      setSize(tester, h: 1200);
      final (rig, tools) = await connectedRig(tester);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(ToolsHostScope(host: tools, child: _rows(const ConfirmTwiceTile(), h)));
      Set<int> picked() => tester.widget<SegmentedButton<int>>(find.byKey(const Key('delivery-acks-selector'))).selected;
      await settleReal(tester);
      expect(picked(), {1});
      await tester.tap(find.byKey(const Key('delivery-acks-1')));
      await settleReal(tester);
      expect(tester.takeException(), isNull);
      expect(picked(), {1});
      await tester.tap(find.byKey(const Key('delivery-acks-2')));
      await settleReal(tester);
      expect(picked(), {2});
      expect(rig.radio.multiAcks, 1);
      await tester.pump(const Duration(seconds: 10)); // the toast goes
    });

    testWidgets('before a radio has connected once: greyed, with the reason', (tester) async {
      setSize(tester, h: 1200);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(_rows(const DeliveryRows(), h));
      expect(tester.widget<Slider>(find.byKey(const Key('delivery-direct-slider'))).onChanged, isNull);
      expect(tester.widget<Slider>(find.byKey(const Key('delivery-flood-slider'))).onChanged, isNull);
      expect(find.text(chatNotReadyReason), findsNWidgets(3), reason: 'path attempts, flood fallback, flood attempts');
    });
  });

  group('the chat rows', () {
    testWidgets('delivery, Quick messages, Keep screen on; no Return sends, no Load photos, no second haptics switch', (tester) async {
      setSize(tester, h: 1200);
      final kit = ChatKit();
      addTearDown(kit.dispose);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(_rows(MessagesChatRows(controller: kit.controller), h));
      expect(find.byKey(const Key('page-delivery')), findsOneWidget);
      expect(find.text('4 on the path, then 4 by flood.'), findsOneWidget);
      expect(find.textContaining('${defaultQuickReplies.length} saved'), findsOneWidget);
      expect(find.byKey(const Key('chat-haptics')), findsNothing, reason: 'Haptics lives in Map & display only');
      expect(find.byKey(const Key('chat-return-sends')), findsNothing);
      expect(find.byKey(const Key('chat-photos-autoload')), findsNothing);
      expect(loadKeepScreenOn(kit.store), isFalse);
      await tester.tap(find.byKey(const Key('chat-keep-screen-on')));
      await tester.pumpAndSettle();
      expect(loadKeepScreenOn(kit.store), isTrue);
      final ys = [for (final k in ['page-delivery', 'chat-quick-replies', 'chat-keep-screen-on']) tester.getTopLeft(find.byKey(Key(k))).dy];
      expect(ys, [...ys]..sort());
    });

    testWidgets('Chat options: the chips off by default; link previews off by default with the privacy note; on shows the two kinds', (tester) async {
      setSize(tester, h: 1400);
      final kit = ChatKit();
      addTearDown(kit.dispose);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(_rows(Builder(builder: (c) => Column(children: [for (final id in MessagesChatRows.prefRows.keys) MessagesChatRows(controller: kit.controller, only: id)])), h));
      for (final id in ['chat-show-hops', 'chat-show-hash-size', 'chat-link-previews']) {
        expect(find.byKey(Key(id)), findsOneWidget, reason: id);
      }
      expect(loadChatPref(kit.store, ChatPref.showHops), isFalse);
      expect(loadChatPref(kit.store, ChatPref.showPathHashSize), isFalse);
      expect(loadChatPref(kit.store, ChatPref.linkPreviews), isFalse);
      expect(find.byKey(const Key('link-previews-privacy')), findsOneWidget);
      expect(find.byKey(const Key('chat-link-previews-dm')), findsNothing);
      await tester.tap(find.byKey(const Key('chat-link-previews')));
      await tester.pumpAndSettle();
      expect(loadChatPref(kit.store, ChatPref.linkPreviews), isTrue);
      expect(find.byKey(const Key('chat-link-previews-dm')), findsOneWidget);
      expect(find.byKey(const Key('chat-link-previews-channels')), findsOneWidget);
      expect(loadChatPref(kit.store, ChatPref.linkPreviewsDm), isTrue);
      expect(loadChatPref(kit.store, ChatPref.linkPreviewsChannels), isTrue);
      expect(find.byKey(const Key('chat-autofocus')), findsNothing);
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

    testWidgets('a long log: scrolled down, copied, then cleared under the finger, with no error', (tester) async {
      final kit = ChatKit();
      addTearDown(kit.dispose);
      for (var i = 0; i < 200; i++) {
        kit.service.log.addChat('line $i', messageId: 'abcdef123456');
      }
      final h = Harness();
      await h.state.init();
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(AppScope(state: h.state, child: host(MessageLogScreen(controller: kit.controller))));
      await tester.drag(find.byKey(const Key('message-log-lines')), const Offset(0, -1500));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('message-log-copy-button')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(copied.single, contains('line 199'));
      // Clear empties the list while it still glides; the copy button goes with it.
      await tester.tap(find.byKey(const Key('message-log-clear')));
      await tester.fling(find.byKey(const Key('message-log-lines')), const Offset(0, -600), 3000);
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('message-log-empty')), findsOneWidget);
      expect(find.byKey(const Key('message-log-copy-button')), findsNothing);
      await tester.pumpAndSettle();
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
