import 'package:meshsonar/radio/simulator.dart';
import 'dart:typed_data';
// Chat wiring against the simulated radio and an in-memory database.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/channel_secret.dart';
import 'package:meshsonar/app/chat_controller.dart' show radioNotConnectedText;
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/radio/tx_arbiter.dart';
import 'package:meshsonar/ui/shell/chat_tab_host.dart';

import '../fakes.dart' show Harness;
import 'sim_chat_harness.dart';

void main() {
  late SimChatHarness h;

  setUp(() async {
    h = SimChatHarness();
    await h.state.init();
  });
  tearDown(() async {
    await ChatWiring.detach();
    await h.state.disconnect(quiet: true);
    h.chatStore.close();
  });

  test('attach publishes the controller and the Chat tab provider; offline the store is still readable', () async {
    final ctl = await ChatWiring.attach(h.state);
    expect(ctl, isNotNull);
    expect(ChatWiring.controller.value, same(ctl));
    expect(ChatTabHost.provider.value, isNotNull);
    expect(ctl!.radioConnected, isFalse);
    expect(ctl.radioId, isNull);
  });

  test('no chat store in the build (tests, null openChatStore): attach does nothing', () async {
    final plain = Harness();
    await plain.state.init();
    expect(await ChatWiring.attach(plain.state), isNull);
    expect(ChatWiring.controller.value, isNull);
  });

  test('connect: binds, reads the radio slots (Public appears), receives a channel message, sends one', () async {
    final ctl = (await ChatWiring.attach(h.state))!;
    expect(await h.state.connectSimulator(), isTrue);
    await until(() => ctl.radioId != null && ctl.store.channels.list(ctl.radioId!).isNotEmpty, what: 'Public channel row');
    final pub = ctl.store.channels.list(ctl.radioId!).single;
    expect(pub.name, 'Public');
    expect(pub.kind, ChannelKind.public);
    expect(pub.slot, 0);
    expect(ctl.radioConnected, isTrue);

    h.scanner.injectChannelMessage(0, 'Ann', 'hello from the mesh');
    await until(() => ctl.service.page(pub.convKey).messages.isNotEmpty, what: 'incoming message stored');
    expect(ctl.service.page(pub.convKey).messages.single.text, 'hello from the mesh');
    expect(ctl.unreadMessages, 1);
    expect(ChatTabHost.unread, 1);

    final r = ctl.send(pub.convKey, 'hi Ann');
    expect(r.ok, isTrue, reason: r.error);
    await until(() => h.scanner.lastTransport!.sentChannel.isNotEmpty, what: 'channel send reached the radio');
    expect(h.scanner.lastTransport!.sentChannel.single, (slot: 0, text: 'hi Ann'));
    await until(() => ctl.service.page(pub.convKey).messages.first.state != MessageState.queued, what: 'state moved on');
  });

  test('telemetry learns the # channel keys this radio holds, and never a private one (Nov 8 privacy fix)', () async {
    final ctl = (await ChatWiring.attach(h.state))!;
    expect(await h.state.connectSimulator(), isTrue);
    await until(() => ctl.radioId != null && ctl.store.channels.list(ctl.radioId!).isNotEmpty, what: 'Public channel row');
    final id = ctl.radioId!;
    await ctl.store.channels.save(Channel(radioId: id, slot: 5, name: '#cmh', kind: ChannelKind.hashtag), secret: hashtagSecret16('#cmh'));
    await ctl.store.channels.save(Channel(radioId: id, slot: 6, name: 'Family', kind: ChannelKind.private), secret: Uint8List.fromList(List.filled(16, 9)));
    final keys = h.state.hashtagChannelKeys!();
    expect(keys.map((k) => k.toString()), [hashtagSecret16('#cmh').toString()]);
  });

  test('the observer third gate learns every private channel key this radio holds, never a # or Public one (MT-8)', () async {
    final ctl = (await ChatWiring.attach(h.state))!;
    expect(await h.state.connectSimulator(), isTrue);
    await until(() => ctl.radioId != null && ctl.store.channels.list(ctl.radioId!).isNotEmpty, what: 'Public channel row');
    final id = ctl.radioId!;
    final family = Uint8List.fromList(List.filled(16, 9));
    await ctl.store.channels.save(Channel(radioId: id, slot: 5, name: '#cmh', kind: ChannelKind.hashtag), secret: hashtagSecret16('#cmh'));
    await ctl.store.channels.save(Channel(radioId: id, slot: 6, name: 'Family', kind: ChannelKind.private), secret: family);
    final lookup = h.state.privateChannelKeys!;
    await until(() => lookup(channelHashByte(family)) != null, what: 'Family key read from the secret store');
    expect(lookup(channelHashByte(family))!.map((k) => k.toString()), [family.toString()]);
    expect(lookup(channelHashByte(hashtagSecret16('#cmh')))!.map((k) => k.toString()), isNot(contains(hashtagSecret16('#cmh').toString())));
    expect(lookup(channelHashByte(publicChannelSecret16))!.map((k) => k.toString()), isNot(contains(publicChannelSecret16.toString())));
    await ChatWiring.detach();
    expect(h.state.privateChannelKeys, isNull);
  });

  test('radio away: a new message is refused and nothing is stored; after the reconnect it sends (plan r2 D5)', () async {
    final ctl = (await ChatWiring.attach(h.state))!;
    await h.state.connectSimulator();
    await until(() => ctl.store.channels.list(ctl.radioId ?? '').isNotEmpty, what: 'channel row');
    final pub = ctl.store.channels.list(ctl.radioId!).single;
    await h.state.disconnect(quiet: true);
    await until(() => !ctl.radioConnected, what: 'unbound');
    final r = ctl.send(pub.convKey, 'typed while away');
    expect(r.ok, isFalse);
    expect(r.error, radioNotConnectedText);
    expect(ctl.service.page(pub.convKey).messages.where((m) => m.text == 'typed while away'), isEmpty, reason: 'nothing stored');
    expect(await h.state.connectSimulator(), isTrue);
    await until(() => ctl.radioConnected, what: 'bound again');
    expect(ctl.send(pub.convKey, 'typed while away').ok, isTrue);
    await until(() => h.scanner.lastTransport!.sentChannel.any((e) => e.text == 'typed while away'), what: 'sent after the reconnect', timeout: const Duration(seconds: 20));
  });

  test('reconnect: messages the radio stored while the phone was away are pulled in and saved (Andy, 2026-12-06)', () async {
    final ctl = (await ChatWiring.attach(h.state))!;
    await h.state.connectSimulator();
    await until(() => ctl.store.channels.list(ctl.radioId ?? '').isNotEmpty, what: 'channel row');
    final pub = ctl.store.channels.list(ctl.radioId!).single;
    await h.state.disconnect(quiet: true);
    await until(() => !ctl.radioConnected, what: 'unbound');
    SimulatedTransport? radio;
    h.scanner.beforeConnect = (t) {
      radio = t;
      // The new radio's slots and contacts are set up when it is made; its offline queue fills before the app connects.
      expect(t.injectChannelMessage(0, 'Ann', 'while you were away 1', whileAway: true), isTrue);
      expect(t.injectChannelMessage(0, 'Bob', 'while you were away 2', whileAway: true), isTrue);
      expect(t.injectDirectMessage(t.contactKeys.first, 'a direct one while away', whileAway: true), isTrue);
      expect(t.offlineQueueLength, 3);
    };
    expect(await h.state.connectSimulator(), isTrue);
    await until(() => ctl.service.page(pub.convKey).messages.length >= 2, what: 'stored channel messages saved', timeout: const Duration(seconds: 20));
    expect(ctl.service.page(pub.convKey).messages.map((m) => m.text), containsAll(['while you were away 1', 'while you were away 2']));
    await until(() => ctl.service.conversations(radioId: ctl.radioId).any((c) => c.lastPreview == 'a direct one while away'),
        what: 'stored direct message saved', timeout: const Duration(seconds: 20));
    expect(radio!.offlineQueueLength, 0);
  });

  test('chat send never starved by pings: the user send is admitted at once, a ping right after is skipped (not delayed)', () async {
    final ctl = (await ChatWiring.attach(h.state))!;
    await h.state.connectSimulator();
    await until(() => ctl.store.channels.list(ctl.radioId ?? '').isNotEmpty, what: 'channel row');
    final pub = ctl.store.channels.list(ctl.radioId!).single;
    final arb = h.state.radioSessions.arbiter;
    expect(arb.snapshot().userSends, 0);
    ctl.send(pub.convKey, 'on air now');
    await until(() => arb.snapshot().userSends == 1, what: 'user send admitted');
    final t0 = DateTime.now();
    final d = await arb.requestPing();
    expect(DateTime.now().difference(t0).inMilliseconds, lessThan(500), reason: 'the answer is immediate: skipped, not queued');
    expect(d.go, isFalse);
    expect(d.reason, isNotNull);
    // two seconds later the ping may go again
    h.clockNow = h.clockNow.add(const Duration(seconds: 3));
    expect((await arb.requestPing(manual: true)).go, isTrue);
  });

  test('the arbiter says "paused by budget" only for budget skips, and clears when a ping goes out', () {
    var now = DateTime(2026, 11, 1, 12);
    final a = TxArbiter(clock: () => now, policy: const TxPolicy(pingBudgetFraction: 0.001));
    a.chatActive = true;
    a.admitUserSend(100); // the budgets only apply while the person is chatting
    now = now.add(const Duration(seconds: 3));
    a.airParams = () => const RadioAirParams(8, 62.5, 5);
    expect(a.pausedByBudget(), isFalse);
    a.pingSent();
    a.pingSent();
    return Future(() async {
      final d = await a.requestPing();
      expect(d.go, isFalse);
      expect(a.pausedByBudget(), isTrue);
      now = now.add(const Duration(minutes: 5));
      expect(a.pausedByBudget(), isFalse, reason: 'stale');
      a.pingSent();
      expect(a.lastSkipReason, isNull);
    });
  });

  test('build 76: no lock of any kind. The wiring feeds the controller no drive facts and a send is accepted', () async {
    final ctl = (await ChatWiring.attach(h.state))!;
    expect(await h.state.connectSimulator(), isTrue);
    await until(() => ctl.radioId != null && ctl.store.channels.list(ctl.radioId!).isNotEmpty, what: 'Public channel row');
    final pub = ctl.store.channels.list(ctl.radioId!).single;
    // AppState changes (a drive starting, every GPS fix) used to reach the composer lock through a listener; nothing does now.
    h.state.notifyListeners();
    final sent = ctl.send(pub.convKey, 'typed on the road');
    expect(sent.error, isNull);
    expect(sent.ok, isTrue);
  });
}
