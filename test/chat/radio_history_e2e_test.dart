// End to end: messages while the phone is disconnected, then the phone connects. The real link, message sync, history sync,
// chat controller, chat service and sqlite run against a simulated radio (test/support/history_radio.dart).
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/chat_controller.dart';
import 'package:meshsonar/chat/chat_service.dart';
import 'package:meshsonar/chat/events.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/secret_store.dart';
import 'package:meshsonar/chat/store.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/radio_backlog.dart' show encodeBkInfo;
import 'package:meshsonar/radio/radio_history.dart';
import 'package:meshsonar/radio/radio_session_impl.dart';

import '../support/history_radio.dart';

final bob = Uint8List.fromList([for (var i = 0; i < 32; i++) 0x40 + i]);
final secret = Uint8List.fromList([for (var i = 0; i < 16; i++) i + 1]);
final bobConv = ConvKey.dm(toHex(bob.sublist(0, 6)));

class Phone {
  final ChatStore store = ChatStore.inMemory(secrets: InMemorySecretStore());
  final SwitchableSink sink = SwitchableSink();
  late final ChatService service = ChatService(store: store, sink: sink, selfName: () => 'V4');
  late final ChatController ctl = ChatController(store: store, service: service, sink: sink, wardriveChannelName: () => '#wardriving');
  final List<ChatEvent> added = [];
  LinkRadioSession? session;

  Phone() {
    ctl;
    service.events.listen((e) {
      if (e.kind == ChatEventKind.messageAdded) added.add(e);
    });
  }

  Future<void> connect(HistoryRadio r, {bool handoff = false}) async {
    final link = MeshCoreCompanionLink(r.connect(), timeout: const Duration(milliseconds: 500), messagePollInterval: const Duration(hours: 1), holdMessagesUntilSaved: true);
    await link.start();
    session = LinkRadioSession(link);
    if (handoff) unawaited(link.sendNoReply(encodeBkInfo())); // as the hand-off does right after connecting
    await ctl.onSession(session);
  }

  Future<void> disconnect(HistoryRadio r) async {
    await r.link?.disconnect();
    await ctl.onSession(null);
    await session?.close();
  }

  /// Connects and waits until everything on the radio was read.
  Future<void> sync(HistoryRadio r) async {
    await connect(r);
    await caughtUp(r);
  }

  Future<void> caughtUp(HistoryRadio r) async {
    await until(() => r.queue.isEmpty && session!.link is MeshCoreCompanionLink && (session!.link as MeshCoreCompanionLink).sync.caughtUp);
    if (r.history) await until(() => ctl.history?.synced == true && !ctl.history!.running);
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }

  List<ChatMessage> thread(String conv) => store.messages.page(conv).messages.toList()..sort((a, b) => a.tsLocalMs.compareTo(b.tsLocalMs));
  List<String> texts(String conv) => [for (final m in store.messages.page(conv).messages.reversed) m.text];
  ChatMessage msg(String conv, String text) => thread(conv).singleWhere((m) => m.text == text);
  String channelConv(HistoryRadio r, int slot) => store.channels.bySlot(toHex(r.publicKey), slot)!.convKey;
}

Future<void> until(bool Function() done, {Duration max = const Duration(seconds: 12)}) async {
  final end = DateTime.now().add(max);
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

HistoryRadio radioWith({bool history = true, String firmware = 'v1.19.0-ms2.4.0'}) => HistoryRadio(history: history, firmware: firmware)
  ..contacts.add((bob, 'Bob'))
  ..channels[0] = ('Public', Uint8List(16)..[0] = 9)
  ..channels[1] = ('Ohio', secret);

void main() {
  late Phone p;
  setUp(() => p = Phone());
  tearDown(() async {
    await p.ctl.onSession(null);
  });

  test('both directions while disconnected, wrong sender clocks: the radio times and order', () async {
    final r = radioWith();
    await p.sync(r);
    await p.disconnect(r);
    final t = nowSecs() - 7200;
    r.dm(bob, 'one', at: t);
    r.dm(bob, 'clock never set', at: t + 60, senderTs: 1000);
    final typed = r.typedDm(bob, 'typed on the radio', at: t + 120, status: HistStatus.delivered);
    r.dm(bob, 'clock an hour ahead', at: t + 180, senderTs: t + 180 + 3 * 3600);
    r.dm(bob, 'taken by another app', at: t + 240, taken: true);
    r.channel(1, 'Ann', 'channel first', at: t + 5);
    r.typedChannel(1, 'my channel message', at: t + 6);
    r.channel(1, 'Ann', 'channel last', at: t + 7, senderTs: 5000);
    await p.sync(r);
    expect(p.texts(bobConv), ['one', 'clock never set', 'typed on the radio', 'clock an hour ahead', 'taken by another app']);
    expect([for (final m in p.thread(bobConv)) m.tsLocalMs ~/ 1000 - t], [0, 60, 120, 180, 240]);
    final ch = p.channelConv(r, 1);
    expect(p.texts(ch), ['channel first', 'my channel message', 'channel last']);
    final own = p.msg(bobConv, 'typed on the radio');
    expect((own.isOutgoing, own.state, own.onRadio, own.historyId), (true, MessageState.acked, true, typed));
    expect(p.msg(ch, 'my channel message').isOutgoing, isTrue);
    expect(p.added.where((e) => e.notify), hasLength(6), reason: 'one alert per received message, none for own ones');
    expect(p.store.messages.conversation(bobConv)!.lastTsMs! ~/ 1000, t + 240);
  });

  test('over Wi-Fi the radio refuses the hand-off command: the channels and their history still arrive', () async {
    final r = radioWith();
    r.channel(1, 'Ann', 'while away', at: nowSecs() - 100, taken: true);
    await p.connect(r, handoff: true);
    await p.caughtUp(r);
    expect(p.texts(p.channelConv(r, 1)), ['while away']);
  });

  test('a failed channel read is tried again before the history is read', () async {
    final r = radioWith()..failChannelReads = 2;
    r.channel(1, 'Ann', 'while away', at: nowSecs() - 100, taken: true);
    await p.sync(r);
    expect(p.texts(p.channelConv(r, 1)), ['while away']);
  });

  test('channels that cannot be read on connect: direct messages arrive at once, the channel ones as soon as they are read', () async {
    final r = radioWith()..failChannelReads = 5;
    r.channel(1, 'Ann', 'while away', at: nowSecs() - 100, taken: true);
    r.dm(bob, 'direct', at: nowSecs() - 50, taken: true);
    r.channel(1, 'Ann', 'while away 2', at: nowSecs() - 40, taken: true);
    p.ctl.channelRetryEvery = const Duration(milliseconds: 200);
    await p.sync(r);
    expect(p.texts(bobConv), ['direct']);
    await until(() => p.store.channels.list(toHex(r.publicKey)).isNotEmpty);
    await until(() => p.texts(p.channelConv(r, 1)).length == 2);
    expect(p.texts(p.channelConv(r, 1)), ['while away', 'while away 2']);
    p.service.deleteMessage(p.msg(p.channelConv(r, 1), 'while away').id);
    await p.disconnect(r);
    await p.sync(r);
    expect(p.texts(p.channelConv(r, 1)), ['while away 2']);
  });

  test('a channel that is not on this phone yet: its messages come once it is', () async {
    final r = radioWith();
    final key = Uint8List.fromList(List.filled(16, 0x55));
    r.channels[2] = ('Later', key);
    r.channel(2, 'Ann', 'early', at: nowSecs() - 100, taken: true);
    r.channels.remove(2);
    await p.sync(r);
    await p.disconnect(r);
    r.channels[2] = ('Later', key);
    await p.sync(r);
    expect(p.texts(p.channelConv(r, 2)), ['early']);
  });

  test('the radio was put back to an earlier copy: new messages with numbers the phone has seen still arrive', () async {
    final r = radioWith();
    r.dm(bob, 'one', at: nowSecs() - 900);
    final was = Map.of(r.records), next = r.nextId;
    r.dm(bob, 'two', at: nowSecs() - 800);
    r.dm(bob, 'three', at: nowSecs() - 700);
    await p.sync(r);
    await p.disconnect(r);
    r.restore(was, next);
    r.dm(bob, 'four', at: nowSecs() - 600, taken: true);
    await p.sync(r);
    expect(p.texts(bobConv), ['one', 'two', 'three', 'four'], reason: 'fewer records than the phone has read');
    await p.disconnect(r);
    r.restore(was, next);
    r.dm(bob, 'five', at: nowSecs() - 500, taken: true);
    await p.sync(r);
    expect(p.texts(bobConv), ['one', 'two', 'three', 'four', 'five'], reason: 'the same number, another message');
  });

  test('a place saved by an older app is not trusted: everything is read once more, no doubles', () async {
    final r = radioWith();
    r.dm(bob, 'missed by the older app', at: nowSecs() - 900, taken: true);
    p.store.db.putSetting('radio_history:${toHex(r.publicKey)}', '{"store":7001,"high":50,"first":false,"pending":[],"read":{}}');
    await p.sync(r);
    expect(p.texts(bobConv), ['missed by the older app']);
    await p.disconnect(r);
    r.asked.clear();
    await p.sync(r);
    expect(r.asked.where((a) => a.startsWith('get')), ['get 1', 'get 2']);
  });

  test('all chats erased on the phone: they stay away, also when the radio starts a new history', () async {
    final r = radioWith();
    r.dm(bob, 'erased', at: nowSecs() - 900);
    await p.sync(r);
    await p.service.wipeAll();
    await p.disconnect(r);
    r.storeId++;
    r.dm(bob, 'after', at: nowSecs() + 1, taken: true);
    await p.sync(r);
    expect(p.texts(bobConv), ['after']);
  });

  group('the phone has messages the radio does not', () {
    const fw = 'v1.19.0-ms2.4.3';

    /// The phone has a conversation from before; the radio was wiped since.
    Future<HistoryRadio> wiped({String firmware = fw}) async {
      final before = radioWith(firmware: firmware);
      final t = nowSecs() - 5000;
      before.dm(bob, 'old one', at: t, flags: HistFlag.read);
      before.typedDm(bob, 'old answer', at: t + 60, status: HistStatus.delivered);
      before.channel(1, 'Ann', 'old channel', at: t + 70);
      before.dm(Uint8List.fromList(List.filled(32, 0xEE)), 'from a stranger', at: t + 80);
      await p.sync(before);
      p.service.markRead(bobConv);
      await p.disconnect(before);
      return radioWith(firmware: firmware)..storeId = 5555;
    }

    test('they are put on the radio, in order, once', () async {
      final r = await wiped();
      r.dm(bob, 'new on the radio', at: nowSecs() - 100, taken: true);
      await p.sync(r);
      await until(() => p.ctl.history!.given > 0 && !p.ctl.history!.running);
      expect([for (final x in r.records.values) x.text], ['old one', 'old answer', 'old channel', 'new on the radio']);
      final one = r.records.values.first, answer = r.records.values.elementAt(1), ch = r.records.values.elementAt(2);
      expect((one.kind, one.read, one.keyHex), (HistKind.dmIn, true, toHex(bob.sublist(0, 6))));
      expect((answer.kind, answer.status, answer.viaApp), (HistKind.dmOut, HistStatus.delivered, true));
      expect((ch.kind, ch.senderName, ch.channelTag, ch.read), (HistKind.channelIn, 'Ann', toHex(r.channelKey(1).sublist(1)), false));
      expect(p.texts(bobConv), ['old one', 'old answer', 'new on the radio']);
      await p.disconnect(r);
      r.asked.clear();
      await p.sync(r);
      expect(r.asked.where((a) => a.startsWith('put')), isEmpty);
      expect(p.texts(bobConv), ['old one', 'old answer', 'new on the radio']);
    });

    test('frames lost on the way and a radio that is busy: tried again', () async {
      final r = await wiped();
      p.ctl.historyRetryAfter = const Duration(milliseconds: 100);
      r
        ..losePuts = 1
        ..refuseMerges = 1;
      await p.sync(r);
      await until(() => p.ctl.history!.given == 3 && !p.ctl.history!.running);
      expect(r.records, hasLength(3));
      expect(p.texts(bobConv), ['old one', 'old answer']);
    });

    test('a message deleted on the phone is not given; a radio with older firmware is never asked', () async {
      final r = await wiped();
      p.service.deleteMessage(p.msg(bobConv, 'old one').id);
      await p.sync(r);
      await until(() => p.ctl.history!.given > 0 && !p.ctl.history!.running);
      expect([for (final x in r.records.values) x.text], ['old answer', 'old channel']);
      await p.disconnect(r);
      final old = radioWith(firmware: 'v1.19.0-ms2.4.2')..storeId = 777;
      await p.sync(old);
      expect(old.asked.where((a) => a.startsWith('put')), isEmpty);
    });

    test('a message that fails or waits here, and a long one', () async {
      final r = await wiped();
      final conv = bobConv, long = 'é' * 80;
      r.dm(bob, long, at: nowSecs() - 90, taken: true);
      await p.sync(r);
      await until(() => p.ctl.history!.given > 0 && !p.ctl.history!.running);
      await p.disconnect(r);
      final other = radioWith(firmware: fw)..storeId = 6666;
      await p.sync(other);
      await until(() => p.ctl.history!.given > 0 && !p.ctl.history!.running);
      expect([for (final x in other.records.values) x.text], contains(long));
      expect(p.texts(conv), ['old one', 'old answer', long]);
    });
  });

  test('a reconnect with nothing new adds nothing and reads from the saved place', () async {
    final r = radioWith();
    r.dm(bob, 'a', at: nowSecs() - 100);
    await p.sync(r);
    await p.disconnect(r);
    r.asked.clear();
    await p.sync(r);
    expect(p.texts(bobConv), ['a']);
    expect(r.asked.where((a) => a.startsWith('get')), ['get 1', 'get 2'], reason: 'the last record shows it is still the same history');
  });

  test('the history is asked for only after the waiting messages were taken', () async {
    final r = radioWith();
    for (var i = 0; i < 20; i++) {
      r.dm(bob, 'm$i', at: nowSecs() - 1000 + i);
    }
    await p.sync(r);
    expect(r.asked.indexWhere((a) => a.startsWith('get')), greaterThan(20));
    expect(p.texts(bobConv), [for (var i = 0; i < 20; i++) 'm$i'], reason: 'three pages, each message once');
  });

  test('frames lost on the way, a long message in parts, and a link that drops in the middle', () async {
    final r = radioWith();
    final long = 'x' * 150;
    for (var i = 0; i < 30; i++) {
      r.dm(bob, '$i $long', at: nowSecs() - 3000 + i, taken: true);
    }
    r.loseRecs = 3;
    r.dropAfterRecs = 40;
    await p.connect(r);
    await until(() => r.link == null);
    await p.disconnect(r);
    final got = p.texts(bobConv).length;
    expect(got, inExclusiveRange(0, 30));
    r.asked.clear();
    await p.sync(r);
    expect(p.texts(bobConv), [for (var i = 0; i < 30; i++) '$i $long']);
    expect(r.asked.where((a) => a.startsWith('get')).take(2), ['get $got', 'get ${got + 1}'], reason: 'goes on where it stopped');
  });

  test('a message typed on the radio is delivered later: the state follows, nothing enters the outbox', () async {
    final r = radioWith();
    await p.sync(r);
    final id = r.typedDm(bob, 'on my way', at: nowSecs());
    await until(() => p.texts(bobConv).length == 1);
    expect(p.msg(bobConv, 'on my way').state, MessageState.sent);
    await p.disconnect(r);
    r.edit(id, status: HistStatus.delivered);
    p.service.start(); // the outbox picks up what was left over at every start
    expect(p.msg(bobConv, 'on my way').state, MessageState.sent);
    await p.sync(r);
    expect(p.msg(bobConv, 'on my way').state, MessageState.acked);
    expect(p.texts(bobConv), hasLength(1));
  });

  test('a channel message typed on the radio shows how many repeaters sent it on, and the count follows', () async {
    final r = radioWith();
    await p.sync(r);
    final id = r.typedChannel(1, 'hello all', at: nowSecs());
    final ch = p.channelConv(r, 1);
    await until(() => p.texts(ch).isNotEmpty);
    expect(p.msg(ch, 'hello all').repeatsHeard, 1, reason: 'firmware 2.4.3 only says that it was heard');
    r.edit(id, hops: 3);
    await until(() => p.msg(ch, 'hello all').repeatsHeard == 3);
    r.edit(id, hops: 2);
    await until(() => true);
    expect(p.msg(ch, 'hello all').repeatsHeard, 3, reason: 'the count never goes back');
  });

  test('a message sent from this phone is matched, not doubled, and its late confirmation arrives with the history', () async {
    final r = radioWith();
    await p.sync(r);
    p.service.start();
    p.service.send(radioId: toHex(r.publicKey), convKey: bobConv, text: 'from the phone');
    await until(() => r.records.isNotEmpty);
    await until(() => p.msg(bobConv, 'from the phone').historyId != null || !p.session!.quietForHistory);
    await p.disconnect(r);
    r.edit(r.records.keys.single, status: HistStatus.delivered);
    await p.sync(r);
    await until(() => p.msg(bobConv, 'from the phone').state == MessageState.acked);
    expect(p.texts(bobConv), ['from the phone']);
    await p.service.dispose();
  });

  test('reinstall: the whole history comes back in order, nothing alerts, old messages are read', () async {
    final r = radioWith();
    final t = nowSecs() - 3 * 86400;
    r.dm(bob, 'three days ago', at: t, taken: true);
    r.typedDm(bob, 'my answer', at: t + 60, status: HistStatus.delivered);
    r.channel(1, 'Ann', 'this morning', at: nowSecs() - 3600, taken: true);
    await p.sync(r);
    expect(p.texts(bobConv), ['three days ago', 'my answer']);
    expect(p.msg(bobConv, 'three days ago').read, isTrue);
    expect(p.msg(p.channelConv(r, 1), 'this morning').read, isFalse);
    expect(p.added.where((e) => e.notify), isEmpty);
  });

  test('the radio started a new history file: read again from the start, no doubles', () async {
    final r = radioWith();
    r.dm(bob, 'before', at: nowSecs() - 500);
    r.dm(bob, 'before 2', at: nowSecs() - 400);
    await p.sync(r);
    await p.disconnect(r);
    r.newStore(9002);
    r.dm(bob, 'after', at: nowSecs() - 100);
    await p.sync(r);
    expect(p.texts(bobConv), ['before', 'before 2', 'after']);
    expect(p.msg(bobConv, 'after').historyId, 1);
  });

  test('read marks both ways, once', () async {
    final r = radioWith();
    final a = r.dm(bob, 'a', at: nowSecs() - 300);
    r.channel(1, 'Ann', 'read on the radio', at: nowSecs() - 200, flags: HistFlag.read);
    await p.sync(r);
    expect(p.msg(p.channelConv(r, 1), 'read on the radio').read, isTrue);
    expect(r.asked.where((x) => x.startsWith('read')), isEmpty);
    p.service.markRead(bobConv);
    await until(() => r.asked.contains('read dm $a'));
    r.edit(a, flags: HistFlag.read);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await p.disconnect(r);
    await p.sync(r);
    expect(r.asked.where((x) => x.startsWith('read')), ['read dm $a']);
  });

  test('read on the phone while disconnected: the radio is told at the next connect', () async {
    final r = radioWith();
    final a = r.dm(bob, 'a', at: nowSecs() - 300);
    await p.sync(r);
    await p.disconnect(r);
    p.service.markRead(bobConv);
    await p.sync(r);
    await until(() => r.asked.contains('read dm $a'));
  });

  test('deleted on the phone stays deleted; wardrive pings and a changed channel key stay out of chat', () async {
    final r = radioWith();
    r.channels[2] = ('#wardriving', Uint8List.fromList(List.filled(16, 0x33)));
    final a = r.dm(bob, 'delete me', at: nowSecs() - 300);
    r.channel(2, 'Eve', 'MS:abcdefghij', at: nowSecs() - 250, taken: true);
    r.channel(1, 'Ann', 'other key', at: nowSecs() - 200, taken: true);
    r.channels[1] = ('Ohio', Uint8List.fromList(List.filled(16, 0x77)));
    await p.sync(r);
    expect(p.texts(p.channelConv(r, 1)), isEmpty);
    expect(p.service.conversations().map((c) => c.key), [bobConv]);
    p.service.deleteMessage(p.msg(bobConv, 'delete me').id);
    r.edit(a, status: 0);
    await p.disconnect(r);
    await p.sync(r);
    expect(p.texts(bobConv), isEmpty);
  });

  for (final fw in ['v1.19.0', 'v1.19.0-ms2.3.9']) {
    test('$fw, no history: waiting messages at the sender time, wrong clocks after the one before, never below what is sent next', () async {
      final r = radioWith(history: false, firmware: fw);
      final t = nowSecs() - 7200;
      r.dm(bob, 'first, clock never set', at: 0, senderTs: 1000);
      r.dm(bob, 'two hours ago', at: 0, senderTs: t);
      r.dm(bob, 'clock never set', at: 0, senderTs: 1000);
      r.dm(bob, 'an hour ago', at: 0, senderTs: t + 3600);
      final before = DateTime.now().millisecondsSinceEpoch;
      await p.sync(r);
      p.service.send(radioId: toHex(r.publicKey), convKey: bobConv, text: 'my answer');
      final by = {for (final m in p.thread(bobConv)) m.text: m.tsLocalMs};
      expect(by['two hours ago'], t * 1000);
      expect(by['clock never set'], t * 1000);
      expect(by['an hour ago'], (t + 3600) * 1000);
      expect(by['first, clock never set'], inInclusiveRange(before - 5, by['my answer']!));
      expect(p.texts(bobConv), ['two hours ago', 'clock never set', 'an hour ago', 'first, clock never set', 'my answer']);
      expect(r.asked.any((a) => a.startsWith('get')), isFalse);
    });
  }
}
