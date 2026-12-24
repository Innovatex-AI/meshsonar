// The chat bridge for Siri and CarPlay (lib/platform/car_messaging.dart): what the car list and Siri get, that message
// text never goes into the car list, sending and marking read go through the same path as a notification reply, and the
// list refresh is throttled.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alert_coordinator.dart';
import 'package:meshsonar/alerts/alert_prefs.dart';
import 'package:meshsonar/chat/chat_service.dart' show ChatService;
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/quick_replies.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:meshsonar/platform/car_messaging.dart';
import 'package:meshsonar/platform/local_notifications.dart';

import '../alerts/fakes.dart';
import '../chat/support.dart';

InboundDirectText _dm(int ts, String text) => InboundDirectText(radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: ts, text: text);
InboundChannelText _ch(int slot, int ts, String text) =>
    InboundChannelText(radioId: radioA, channelSlot: slot, timestamp: ts, text: text, snr: 4, pathLen: 1);

Future<void> _settle() => Future<void>.delayed(Duration.zero);

class _Rig {
  final h = Harness();
  final n = FakeLocalNotifications(state: NotificationPermission.granted);
  late final AlertCoordinator alerts = AlertCoordinator(notifications: n, prefs: AlertPrefs());
  late final CarMessaging car = CarMessaging(alerts, channel: const MethodChannel('test/messaging'));

  Future<void> start({bool radio = true}) async {
    h.bob();
    await h.channel(1, 'Columbus Mesh', ChannelKind.hashtag);
    if (radio) h.store.db.putSetting(ChatService.lastRadioSetting, radioA);
    await alerts.init();
    alerts.attachChat(h.service);
    await _settle();
  }

  Future<List<Map>> call(String method, [Map<String, Object?> args = const {}]) async => ((await car.handle(method, args)) as List).cast<Map>();
}

ConversationSummary _conv(String key, String title) => ConversationSummary(key: key, kind: ConvKind.channel, radioId: radioA, title: title);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the car list has names, kinds and unread counts, never message text', () async {
    final r = _Rig();
    await r.start();
    r.h.service.handleInbound(_dm(100, 'meet at the tower'));
    r.h.clock.advance(1000);
    r.h.service.handleInbound(_ch(1, 101, 'Ann: repeater is up'));
    await _settle();

    final rows = await r.call('conversations');
    final bob = rows.firstWhere((m) => m['key'] == r.h.bobConv);
    expect(bob['title'], 'Bob');
    expect(bob['kind'], 'dm');
    expect(bob['unread'], 1);
    final chan = rows.firstWhere((m) => m['title'] == 'Columbus Mesh');
    expect(chan['kind'], 'channel');
    expect(rows.first['title'], 'Columbus Mesh', reason: 'newest first');
    expect(rows.toString(), isNot(contains('tower')), reason: 'the car screen never shows message text');
    expect(rows.toString(), isNot(contains('repeater is up')));
  });

  test('Siri reads unread messages oldest first, with the sender, then marking them read clears the count and notification', () async {
    final r = _Rig();
    await r.start();
    r.h.service.handleInbound(_dm(100, 'first'));
    r.h.clock.advance(1000);
    r.h.service.handleInbound(_ch(1, 101, 'Ann: second'));
    r.h.clock.advance(1000);
    r.h.service.handleInbound(_dm(102, 'third'));
    await _settle();

    final all = await r.call('unread');
    expect(all.map((m) => m['text']), ['first', 'second', 'third']);
    expect(all[1]['sender'], 'Ann');
    expect(all[1]['conversation'], 'Columbus Mesh');
    expect(all[0]['sender'], 'Bob');

    final bobOnly = await r.call('unread', {'key': r.h.bobConv});
    expect(bobOnly.map((m) => m['text']), ['first', 'third']);

    await r.car.handle('markRead', {
      'keys': [r.h.bobConv]
    });
    expect(r.h.service.conversation(r.h.bobConv)!.unread, 0);
    expect(r.n.cancelled, contains(notificationIdFor(r.h.bobConv)));
    expect((await r.call('unread')).map((m) => m['text']), ['second']);
  });

  test('send queues the message like a notification reply; without a radio it says so', () async {
    final r = _Rig();
    await r.start();
    final ok = await r.car.handle('send', {'key': r.h.bobConv, 'text': ' on my way '}) as Map;
    expect(ok['ok'], isTrue, reason: 'Bob is in the contact book with no conversation yet');
    final out = r.h.service.page(r.h.bobConv, limit: 5).messages.where((m) => m.isOutgoing).toList();
    expect(out.single.text, 'on my way');

    expect((await r.car.handle('send', {'key': 'd:000000000000', 'text': 'hi'}) as Map)['ok'], isFalse);
    expect((await r.car.handle('send', {'key': r.h.bobConv, 'text': '  '}) as Map)['ok'], isFalse);

    final none = _Rig();
    await none.start(radio: false);
    final res = await none.car.handle('send', {'key': none.h.bobConv, 'text': 'hi'}) as Map;
    expect(res, {'ok': false, 'error': 'no radio', 'message': 'No radio connected on the iPhone.'});
  });

  test('find reaches contacts with no conversation yet', () async {
    final r = _Rig();
    await r.start();
    final rows = await r.call('find', {'name': 'bob'});
    expect(rows.single['key'], r.h.bobConv);
    expect((await r.call('conversations')).where((m) => m['key'] == r.h.bobConv), isEmpty, reason: 'the car list shows chats only');
  });

  test('CarPlay Contacts tab: people and rooms with no chat yet, never channels, never message text', () async {
    final r = _Rig();
    await r.start();
    final rows = await r.call('contacts');
    expect(rows.map((m) => m['key']), contains(r.h.bobConv));
    expect(rows.where((m) => m['kind'] == 'channel'), isEmpty);
    r.h.service.handleInbound(_dm(100, 'meet at the tower'));
    await _settle();
    expect((await r.call('contacts')).toString(), isNot(contains('tower')));
  });

  test('CarPlay Radio buttons and Repeaters go to the shell; before it is up they answer in words', () async {
    final r = _Rig();
    await r.start();
    addTearDown(() {
      CarMessaging.action = null;
      CarMessaging.repeaters = null;
    });
    expect((await r.car.handle('action', {'name': 'ping'}) as Map)['starting'], isTrue, reason: 'Siri asks again');
    expect((await r.car.handle('speak', {'what': 'ping'}) as Map)['starting'], isTrue);
    expect((await r.car.handle('status', const {}) as Map)['ready'], isFalse);
    expect(await r.car.handle('repeaters', const {}), isNull);
    final asked = <String>[];
    CarMessaging.action = (n) async {
      asked.add(n);
      return (ok: true, message: 'Ping sent.');
    };
    CarMessaging.repeaters = () async => [
          {'key': 'k', 'name': 'Hilltop', 'word': 'OK', 'status': 'ok', 'lastTsMs': 1, 'role': 'repeater'},
        ];
    expect(await r.car.handle('action', {'name': 'ping'}), {'ok': true, 'message': 'Ping sent.'});
    expect(asked, ['ping']);
    expect((await r.car.handle('status', const {}) as Map)['ready'], isTrue);
    expect((await r.call('repeaters')).single['word'], 'OK');
  });

  test('find matches what was said to Siri: exact, then starts-with, contains and all words', () {
    final all = [_conv('c:1', '#Columbus Mesh'), _conv('c:2', 'Columbus'), _conv('c:3', 'Ohio Columbus Repeaters'), _conv('d:1', 'Bob')];
    expect(findConversations(all, 'columbus').map((c) => c.key), ['c:2'], reason: 'an exact name wins');
    expect(findConversations(all, 'the Columbus mesh channel').map((c) => c.key), ['c:1']);
    expect(findConversations(all, 'repeaters columbus').map((c) => c.key), ['c:3'], reason: 'every word, any order');
    expect(findConversations(all, 'colum').map((c) => c.key), ['c:1', 'c:2', 'c:3']);
    expect(findConversations(all, 'nobody'), isEmpty);
    expect(findConversations(all, '  '), isEmpty);
  });

  test('Siri is not asked for before notifications are allowed', () async {
    final r = _Rig();
    r.n.state = NotificationPermission.notDetermined;
    await r.start();
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('test/messaging'), (c) async {
      calls.add(c.method);
      return null;
    });
    r.car.start();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(calls, ['changed']);
    r.car.stop();
  });

  test('tells the iPhone side when chats change, at most once every 2 s', () async {
    final r = _Rig();
    await r.start();
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('test/messaging'), (c) async {
      calls.add(c.method);
      return null;
    });
    r.car.start();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(calls, ['requestSiri', 'changed'], reason: 'notifications are allowed, so Siri is asked for');
    await r.alerts.refreshPermission();
    expect(calls.where((c) => c == 'requestSiri'), hasLength(1), reason: 'once');
    calls.remove('requestSiri');
    r.h.service.handleInbound(_dm(100, 'a'));
    r.h.service.handleInbound(_dm(101, 'b'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(calls, ['changed'], reason: 'held back until 2 s after the last one');
    await Future<void>.delayed(CarMessaging.minPush);
    expect(calls, ['changed', 'changed'], reason: 'two arrivals, one refresh');
    r.car.stop();
  });

  test('the watch gets a conversation thread oldest first, with who sent each message and whether it was ours', () async {
    final r = _Rig();
    await r.start();
    r.h.service.handleInbound(_dm(100, 'first'));
    r.h.clock.advance(1000);
    r.h.service.handleInbound(_dm(101, 'second'));
    await _settle();

    final thread = await r.call('messages', {'key': r.h.bobConv});
    expect(thread.map((m) => m['text']), ['first', 'second']);
    expect(thread.first['sender'], 'Bob');
    expect(thread.first['out'], isFalse);
    expect(thread.first['state'], 'received');
    expect(await r.call('messages', {'key': 'd:nobody'}), isEmpty);
    expect(await r.call('messages', {'limit': 5}), isEmpty, reason: 'no key, no thread');
    expect((await r.call('messages', {'key': r.h.bobConv, 'limit': 1})).single['text'], 'second', reason: 'the newest when limited');
  });

  test('the watch status line comes from the app once bound, and says not connected before that', () async {
    final r = _Rig();
    await r.start();
    CarMessaging.status = null;
    expect(await r.car.handle('status', const {}), {'connected': false, 'driving': false, 'pings': 0, 'heard': 0, 'ready': false});
    CarMessaging.status = () => {'connected': true, 'radio': 'OH.FRA.7E42', 'driving': true, 'pings': 12, 'heard': 9};
    addTearDown(() => CarMessaging.status = null);
    final s = await r.car.handle('status', const {}) as Map;
    expect(s['radio'], 'OH.FRA.7E42');
    expect(s['heard'], 9);
  });

  test('Siri reads every unread message even when a reply of yours sits between them', () async {
    final r = _Rig();
    await r.start();
    r.h.service.handleInbound(_dm(100, 'one'));
    r.h.clock.advance(1000);
    r.h.service.handleInbound(_dm(101, 'two'));
    r.h.clock.advance(1000);
    r.h.service.send(radioId: radioA, convKey: r.h.bobConv, text: 'my reply');
    r.h.clock.advance(1000);
    r.h.service.handleInbound(_dm(103, 'three'));
    await _settle();
    final unread = r.h.service.conversation(r.h.bobConv)!.unread;
    final rows = await r.call('unread');
    expect(rows, hasLength(unread));
    expect(rows.map((m) => m['text']), ['one', 'two', 'three'].sublist(3 - unread));
    expect(rows.any((m) => m['text'] == 'my reply'), isFalse);
  });

  test('the watch gets the phone status words, why a message failed, and can try it again', () async {
    final r = _Rig();
    await r.start();
    final m = r.h.service.send(radioId: radioA, convKey: r.h.bobConv, text: 'hello');
    for (var i = 0; i < 30; i++) {
      await r.h.service.pump();
      r.h.clock.advance(6000);
    }
    await _settle();
    final rows = await r.call('messages', {'key': r.h.bobConv});
    final mine = rows.firstWhere((x) => x['id'] == m.id);
    expect(mine['label'], 'Failed', reason: 'one vocabulary (messaging plan r2, slice 4)');
    expect(mine['canRetry'], isTrue);
    expect(mine['why'], contains('No confirmation came back'));

    final res = await r.car.handle('retry', {'id': m.id}) as Map;
    expect(res['ok'], isTrue);
    expect(r.h.store.messages.get(m.id)!.state, isNot(MessageState.failed));
  });

  test('a send that is too long says so in words, not "no radio"', () async {
    final r = _Rig();
    await r.start();
    final res = await r.car.handle('send', {'key': r.h.bobConv, 'text': 'x' * 400}) as Map;
    expect(res['ok'], isFalse);
    expect(res['error'], 'too long');
    expect(res['message'], contains('Say it shorter.'));
  });

  test('the watch gets the quick replies set on the phone', () async {
    final r = _Rig();
    await r.start();
    expect(await r.car.handle('quickReplies', const {}), defaultQuickReplies);
    saveQuickReplies(r.h.store, ['Copy', 'Heading home']);
    expect(await r.car.handle('quickReplies', const {}), ['Copy', 'Heading home']);
  });
}
