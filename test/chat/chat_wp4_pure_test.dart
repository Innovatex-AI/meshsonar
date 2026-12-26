// Pure-Dart chat logic: bubble grouping (MeshCore One runs), the status icon table, the info strip content, quick
// replies, paging around an anchor.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/bubble_grouping.dart';
import 'package:meshsonar/chat/delivery_state.dart';
import 'package:meshsonar/chat/message_info.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/quick_replies.dart';
import 'package:meshsonar/chat/store.dart';
import 'package:meshsonar/radio/message_sync.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/rx_facts.dart';

const radio = 'aa00000000000000000000000000000000000000000000000000000000000001';
final base = DateTime(2026, 11, 1, 12).millisecondsSinceEpoch;

ChatMessage msg(String id, int plusSec,
        {bool out = false, String sender = 'Ann', MessageState? state, ConvKind kind = ConvKind.channel, int repeats = 0, int attempt = 0, int? ackMs, double? snr, int? pathLen, int? rssi, String? hashes, int? hashSize, Route? route, FailReason? fail}) =>
    ChatMessage(
      id: id,
      radioId: radio,
      convKind: kind,
      convKey: kind == ConvKind.channel ? 'c:1' : 'd:b0b000000000',
      direction: out ? Direction.outgoing : Direction.incoming,
      senderName: out ? 'Me' : sender,
      tsSender: 1,
      tsLocalMs: base + plusSec * 1000,
      text: 'text $id',
      state: state ?? (out ? MessageState.sent : MessageState.received),
      dedupeKey: id,
      repeatsHeard: repeats,
      attempt: attempt,
      ackMs: ackMs,
      snr: snr,
      pathLen: pathLen,
      rssi: rssi,
      pathHashes: hashes,
      hashSize: hashSize,
      route: route,
      failReason: fail,
    );

void main() {
  group('bubble grouping (MeshCore One runs)', () {
    test('same sender within 300 seconds is one run; the name above the first bubble, the avatar beside the last', () {
      final list = [msg('c', 240), msg('b', 120), msg('a', 0)]; // newest first
      final s = groupMessages(list, showSenders: true);
      expect(s.map((e) => e.joinsOlder), [true, true, false]);
      expect(s.map((e) => e.joinsNewer), [false, true, true]);
      expect(s[0].lastOfRun, isTrue);
      expect(s[2].firstOfRun, isTrue);
      expect(s.where((e) => e.showSender).map((e) => e.message.id), ['a'], reason: 'sender name only above the first bubble of a run');
    });

    test('exactly 300 s joins; 301 s, another sender or the other direction starts a new run', () {
      expect(groupMessages([msg('b', 300), msg('a', 0)], showSenders: true)[0].joinsOlder, isTrue);
      expect(groupMessages([msg('b', 301), msg('a', 0)], showSenders: true)[0].joinsOlder, isFalse);
      expect(groupMessages([msg('b', 10, sender: 'Bob'), msg('a', 0)], showSenders: true)[0].joinsOlder, isFalse);
      final dir = groupMessages([msg('b', 10, out: true), msg('a', 0)], showSenders: true);
      expect(dir[0].joinsOlder, isFalse);
      expect(dir[0].showSender, isFalse, reason: 'own messages never show a sender');
    });

    test('spacing: 14 when the side changes, 8 for a new run, 2 inside a run', () {
      final s = groupMessages([msg('d', 30, out: true), msg('c', 20, sender: 'Bob'), msg('b', 10), msg('a', 0)], showSenders: true);
      expect(s.map((e) => e.gapAbove), [gapSideChange, gapNewRun, gapInRun, 0]);
    });

    test('a day line where the shown day changes, and above the oldest loaded', () {
      final s = groupMessages([msg('b', 86400), msg('a', 0)], showSenders: false);
      expect(s.map((e) => e.dayAbove), [true, true]);
      expect(groupMessages([msg('b', 3700), msg('a', 0)], showSenders: false).map((e) => e.dayAbove), [false, true], reason: 'no hour separator any more');
    });

    test('DM never shows sender names', () {
      final s = groupMessages([msg('a', 0, kind: ConvKind.dm)], showSenders: false);
      expect(s.single.showSender, isFalse);
    });
  });

  group('status icons (MeshCore One BubbleFooterRow)', () {
    BubbleStatus? st(ChatMessage m, {int? count}) => bubbleStatus(m, tryCount: count);

    test('a received message has no status', () => expect(st(msg('a', 0)), isNull));

    test('DM: waiting, sending and sent-without-confirmation are a spinner, "Sending"', () {
      for (final s in [MessageState.queued, MessageState.sending, MessageState.sent]) {
        final b = st(msg('a', 0, out: true, state: s, kind: ConvKind.dm, attempt: 1), count: 8)!;
        expect(b.icon, StatusIcon.spinner);
        expect(b.tryLabel, isNull);
        expect(b.word, 'Sending');
      }
    });

    test('DM later tries: spinner + "n/m", n the try now running', () {
      final second = st(msg('a', 0, out: true, state: MessageState.sent, kind: ConvKind.dm, attempt: 2), count: 8)!;
      expect(second.tryLabel, '2/8');
      expect(second.word, 'Retrying 2 of 8');
      final between = st(msg('a', 0, out: true, state: MessageState.retrying, kind: ConvKind.dm, attempt: 2), count: 8)!;
      expect(between.tryLabel, '3/8', reason: 'between tries: the next one is the one now running');
      expect(st(msg('a', 0, out: true, state: MessageState.sent, kind: ConvKind.dm, attempt: 2))!.tryLabel, isNull, reason: 'no count known, no n/m');
    });

    test('DM delivered: a filled tick, "Delivered"; failed: the failed icon, "Failed"', () {
      final ok = st(msg('a', 0, out: true, state: MessageState.acked, kind: ConvKind.dm))!;
      expect(ok.icon, StatusIcon.tick);
      expect(ok.delivered, isTrue);
      expect(ok.word, 'Delivered');
      final bad = st(msg('a', 0, out: true, state: MessageState.failed, kind: ConvKind.dm, fail: FailReason.noAck))!;
      expect(bad.icon, StatusIcon.failed);
      expect(bad.word, 'Failed');
    });

    test('channel: spinner while sending; the radio took it: a tick, "Sent", the end state; repeats ride along', () {
      expect(st(msg('a', 0, out: true, state: MessageState.queued))!.icon, StatusIcon.spinner);
      final sent = st(msg('a', 0, out: true, state: MessageState.sent))!;
      expect(sent.icon, StatusIcon.tick);
      expect(sent.delivered, isFalse);
      expect(sent.word, 'Sent');
      final heard = st(msg('a', 0, out: true, state: MessageState.heard, repeats: 2))!;
      expect(heard.icon, StatusIcon.tick);
      expect(heard.repeats, 2);
      expect(heard.word, 'Sent. Heard by 2 repeaters');
      expect(st(msg('a', 0, out: true, state: MessageState.acked, repeats: 1))!.delivered, isFalse, reason: 'channels are never Delivered');
    });

    test('room posts follow the DM table', () {
      expect(st(msg('a', 0, out: true, state: MessageState.acked, kind: ConvKind.room))!.delivered, isTrue);
      expect(st(msg('a', 0, out: true, state: MessageState.sent, kind: ConvKind.room, attempt: 3), count: 5)!.tryLabel, '3/5');
    });

    test('one vocabulary', () {
      expect(StatusWords.sendAgain, 'Send again');
      expect(StatusWords.heardBy(1), 'Heard by 1 repeater');
      expect(StatusWords.retrying(2, 8), 'Retrying 2 of 8');
    });
  });

  group('info strip content', () {
    Contact rep(String name, String keyStart) => Contact(radioId: radio, publicKey: keyStart.padRight(64, '0'), type: ContactType.repeater, name: name);

    test('incoming flood with known hashes names the repeaters, with SNR, RSSI and a signal word', () {
      final m = msg('a', 0, snr: 6.5, rssi: -92, pathLen: 2, hashes: 'a1b2', hashSize: 1, kind: ConvKind.dm);
      final i = messageInfo(m, repeaters: [rep('Ridge', 'a1'), rep('Hill', 'b2')], peer: 'Maya');
      expect(i.kind, TravelKind.viaRepeaters);
      expect(i.routeWord, 'Via 2 repeaters');
      expect(i.chips, ['Maya', 'Ridge', 'Hill', 'You']);
      expect(i.signalText, 'SNR 6.5 dB · RSSI -92 dBm');
      expect(i.signalWord, 'Good');
      expect(i.signalBars, 3);
    });

    test('a hash two repeaters share shows both names; hash count mismatch names none', () {
      final m = msg('a', 0, snr: -7, pathLen: 2, hashes: 'a1a1', hashSize: 1, kind: ConvKind.dm);
      final i = messageInfo(m, repeaters: [rep('Ridge', 'a1'), rep('Dup', 'a1')], peer: 'Maya');
      expect(i.hops, ['Ridge or Dup', 'Ridge or Dup']);
      expect(i.signalWord, 'Weak');
      expect(i.signalBars, 1);
      final none = messageInfo(msg('b', 0, pathLen: 3, kind: ConvKind.dm), repeaters: const [], peer: 'Maya');
      expect(none.chips, ['Maya', '3 repeaters', 'You']);
      expect(none.hops, isEmpty);
      expect(none.signalText, isNull, reason: 'no SNR and no RSSI known: no signal line');
    });

    test('direct (no path) and long routes are capped', () {
      // The radio gave a count only, but a copy with that many hops was heard: its repeaters have names.
      MessageRepeat copy(String hashes) => MessageRepeat(messageId: 'c', heardMs: 1, pathHashes: hashes, hashSize: 1, hops: hashes.length ~/ 2);
      final heard = messageInfo(msg('c', 0, pathLen: 2), arrivals: [copy('a1'), copy('a1b2')], repeaters: [rep('Ridge', 'a1'), rep('Hill', 'b2')], peer: 'Maya');
      expect(heard.hops, ['Ridge', 'Hill']);
      expect(messageInfo(msg('c', 0, pathLen: 3), arrivals: [copy('a1b2')], peer: 'Maya').nodes, isEmpty);
      expect(messageInfo(msg('a', 0, snr: 1, kind: ConvKind.dm), repeaters: const [], peer: 'Maya').routeWord, 'Direct');
      final long = messageInfo(msg('a', 0, pathLen: 5, hashes: 'a1b2c3d4e5', hashSize: 1, kind: ConvKind.dm), repeaters: const [], peer: 'Maya');
      expect(long.chips.length, 4);
      expect(long.chips[2], '+4');
    });

    test('own message: flood says Searching, a saved route names the repeaters, a channel has no route', () {
      expect(messageInfo(msg('a', 0, out: true, kind: ConvKind.dm, route: Route.flood), repeaters: const [], peer: 'Maya').routeWord, 'Searching');
      expect(messageInfo(msg('a', 0, out: true), repeaters: const []).routeWord, 'Sent by flood');
      final c = Contact(radioId: radio, publicKey: 'b0b0'.padRight(64, '0'), type: ContactType.companion, name: 'Maya', outPathLen: 1, outPath: Uint8List.fromList([0xa1]));
      final i = messageInfo(msg('a', 0, out: true, kind: ConvKind.dm, route: Route.direct), repeaters: [rep('Ridge', 'a1')], peer: 'Maya', contact: c);
      expect(i.chips, ['You', 'Ridge', 'Maya']);
    });

    test('route subtitle words', () {
      expect(dmRouteText(null), 'No path yet');
      final c = Contact(radioId: radio, publicKey: 'b0'.padRight(64, '0'), type: ContactType.companion, name: 'M');
      expect(dmRouteText(c), 'No path yet');
      expect(dmRouteText(c.copyWith(outPathLen: 0, outPath: Uint8List(0))), 'Direct');
      expect(dmRouteText(c.copyWith(outPathLen: 1, outPath: Uint8List.fromList([1]))), 'Via 1 repeater');
      expect(roomSubtitle(joined: false), 'Room · Not joined');
    });
  });

  group('quick replies', () {
    test('defaults, save, reset to defaults stores nothing', () {
      final store = ChatStore.inMemory();
      addTearDown(store.close);
      expect(loadQuickReplies(store), defaultQuickReplies);
      saveQuickReplies(store, ['Yes', ' ', 'No']);
      expect(loadQuickReplies(store), ['Yes', 'No']);
      saveQuickReplies(store, defaultQuickReplies);
      expect(store.db.setting(quickRepliesKey), isNull);
      expect(defaultQuickReplies.length, 6);
    });
  });

  group('paging around an anchor', () {
    test('window around the anchor, newest first, with older cursor and newer flag', () {
      final store = ChatStore.inMemory();
      addTearDown(store.close);
      for (var i = 0; i < 100; i++) {
        store.messages.insert(msg('m$i', i));
      }
      final r = store.messages.pageAround('c:1', 'm50', before: 10, after: 10)!;
      final ids = r.page.messages.map((m) => m.id).toList();
      expect(ids.first, 'm60');
      expect(ids.contains('m50'), isTrue);
      expect(ids.last, 'm40');
      expect(ids.length, 21);
      expect(r.hasNewer, isTrue);
      expect(r.page.next, isNotNull);
      final older = store.messages.page('c:1', before: r.page.next, limit: 5).messages;
      expect(older.first.id, 'm39');
      final top = store.messages.pageAround('c:1', 'm98', before: 5, after: 10)!;
      expect(top.hasNewer, isFalse);
      expect(top.page.messages.first.id, 'm99');
      final bottom = store.messages.pageAround('c:1', 'm1', before: 5, after: 2)!;
      expect(bottom.page.next, isNull, reason: 'm0 is inside the window: nothing older');
      expect(store.messages.pageAround('c:1', 'nope'), isNull);
      expect(store.messages.pageAround('c:9', 'm1'), isNull, reason: 'the message must belong to the conversation');
    });

    test('radio facts round trip through the messages table', () {
      final store = ChatStore.inMemory();
      addTearDown(store.close);
      store.messages.insert(msg('x', 0, snr: 3, rssi: -101, pathLen: 2, hashes: 'a1b2', hashSize: 1));
      final m = store.messages.get('x')!;
      expect(m.rssi, -101);
      expect(m.pathHashes, 'a1b2');
      expect(m.hopHashes, ['a1', 'b2']);
      expect(m.hashSize, 1);
    });
  });

  group('rx facts (RSSI and hop hashes from the rx log)', () {
    // header: route flood(1) | payload GRP_TXT(5) << 2 ; path_len 2 hops, 1-byte hashes; payload.
    Uint8List pkt({int type = 5, int route = 1, List<int> path = const [0xa1, 0xb2], int size = 1}) =>
        Uint8List.fromList([(type << 2) | route, if (route == 0 || route == 3) ...[1, 2, 3, 4], ((size - 1) << 6) | (path.length ~/ size), ...path, 9, 9, 9]);

    test('parses path, hash size and hop count', () {
      final f = parseRxPacket(pkt(), snrDb: 4, rssiDbm: -90)!;
      expect(f.pathHashes, 'a1b2');
      expect(f.hashSize, 1);
      expect(f.hops, 2);
      expect(f.payloadType, 5);
      final two = parseRxPacket(pkt(size: 2, path: [1, 2, 3, 4]), snrDb: 0, rssiDbm: 0)!;
      expect(two.hashSize, 2);
      expect(two.hops, 2);
      expect(two.pathHashes, '01020304');
      expect(parseRxPacket(pkt(route: 0), snrDb: 0, rssiDbm: 0)!.hops, 2, reason: 'transport codes are skipped');
      expect(parseRxPacket(Uint8List.fromList([5 << 2 | 1, 5]), snrDb: 0, rssiDbm: 0), isNull, reason: 'path longer than the packet');
    });

    test('correlates by SNR, hop count and time; one match is used once; non-text packets are ignored', () {
      final c = RxCorrelator();
      final t = DateTime.utc(2026, 11, 1);
      c.record(t, pkt(), snrDb: 4, rssiDbm: -90);
      c.record(t, pkt(type: 4), snrDb: 4, rssiDbm: -50); // ADVERT: ignored
      expect(c.length, 1);
      expect(c.take(at: t.add(const Duration(milliseconds: 400)), snrDb: 7, hops: 2), isNull, reason: 'different SNR');
      expect(c.take(at: t.add(const Duration(milliseconds: 400)), snrDb: 4, hops: 3), isNull, reason: 'different hop count');
      expect(c.take(at: t.add(const Duration(seconds: 10)), snrDb: 4, hops: 2), isNull, reason: 'too old');
      final hit = c.take(at: t.add(const Duration(milliseconds: 400)), snrDb: 4, hops: 2)!;
      expect(hit.rssiDbm, -90);
      expect(c.take(at: t.add(const Duration(milliseconds: 500)), snrDb: 4, hops: 2), isNull, reason: 'consumed');
    });

    test('MessageSync fills RSSI and hashes on a matching message and hash size from path_len otherwise', () async {
      final queue = <Uint8List>[encodeChannelMsg(1, 'Ann: hi', timestamp: 5, pathLen: 2, snrDb: 4), encodeContactText(List<int>.generate(32, (i) => i + 1), 'dm', txtType: txtTypePlain, timestamp: 6, pathLen: 0x42, snrDb: -1)];
      final src = _Src(queue);
      final now = DateTime.utc(2026, 11, 1);
      final corr = RxCorrelator()..record(now, pkt(), snrDb: 4, rssiDbm: -90);
      final sync = MessageSync(src, clock: () => now.add(const Duration(milliseconds: 300)));
      sync.rxFacts = (at, snr, hops) => corr.take(at: at, snrDb: snr, hops: hops);
      addTearDown(sync.dispose);
      final got = <dynamic>[];
      sync.messages.listen(got.add);
      await sync.drain();
      expect(got, hasLength(2));
      expect(got[0].rssiDbm, -90);
      expect(got[0].pathHashesHex, 'a1b2');
      expect(got[0].hashSize, 1);
      expect(got[1].rssiDbm, isNull);
      expect(got[1].hashSize, 2, reason: 'path_len 0x42: top bits 01 = 2-byte hashes');
    });
  });
}

class _Src implements MessageSource {
  final List<Uint8List> q;
  _Src(this.q);
  @override
  bool get isConnected => true;
  @override
  Future<Frame> syncNextMessage() async => decodeFrame(q.isEmpty ? encodeNoMoreMessages() : q.removeAt(0));
}
