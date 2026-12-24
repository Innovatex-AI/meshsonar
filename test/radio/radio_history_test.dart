import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/meshsonar_fw.dart';
import 'package:meshsonar/radio/radio_history.dart';

HistRecord rec(int id, {String text = 'hello', String name = '', HistKind kind = HistKind.dmIn}) => HistRecord(
    id: id, kind: kind, status: 3, flags: HistFlag.read | HistFlag.viaApp, snr: -4.5, hops: 2, key: Uint8List.fromList([1, 2, 3, 4, 5, 6]), ts: 1700000000 + id, senderTs: 1700000000, senderName: name, text: text);

class Book implements RadioHistoryBook {
  @override
  int? storeId;
  int high = 0;
  final List<int> got = [];
  int stores = 0;
  int caught = 0;
  List<HistReadMark> marks = [];
  @override
  int get lastId => storeId == null ? 0 : high;
  @override
  Future<int> place() async => storeId == null ? 0 : high + 1;
  bool same = true;
  @override
  bool sameHistory(List<HistRecord> records, HistDone d) => same;
  List<HistRecord> toGive = [];
  final List<HistPutAck> taken = [];
  @override
  Future<HistOffer> offer() async => HistOffer(toGive, (a) {
        taken.add(a);
        toGive = [];
      });
  @override
  void newStore(int id) {
    storeId = id;
    high = 0;
    stores++;
  }

  @override
  Future<bool> apply(List<HistRecord> records, {required int lastId}) async {
    got.addAll(records.map((r) => r.id));
    if (lastId > high) high = lastId;
    return true;
  }

  @override
  void caughtUp() => caught++;
  @override
  Future<List<HistReadMark>> readMarks() async => marks;
}

void main() {
  group('frames', () {
    test('MSG_GET and MSG_READ bytes', () {
      expect(encodeHistGet(0x01020304, max: 8), [0xF0, 4, 3, 2, 1, 8]);
      expect(encodeHistRead(channel: true, key: [2, 9, 9, 9, 9, 9], upToId: 300), [0xF1, 1, 2, 9, 9, 9, 9, 9, 0x2C, 1, 0, 0]);
      expect(() => encodeHistRead(channel: false, key: [1], upToId: 1), throwsArgumentError);
    });

    test('MSG_REC by hand', () {
      final f = Uint8List.fromList([0xF8, 7, 0, 0, 0, 2, 0, 8, 0xF0, 0xFF, 1, 2, 3, 4, 5, 6, 0x10, 0, 0, 0, 0x20, 0, 0, 0, 0, 1, 6, 3, ...'Ann'.codeUnits, ...'hi'.codeUnits]);
      final page = HistPageReader(1)..add(decodeHistRec(f)!);
      final r = page.records().single;
      expect((r.id, r.kind, r.snr, r.hops, r.ts, r.senderTs, r.senderName, r.text), (7, HistKind.channelIn, -4.0, null, 16, 32, 'Ann', 'hi'));
      expect((r.clockUnsure, r.read, r.deleted, r.viaApp, r.channelSlot, r.channelTag), (true, false, false, false, 1, '0203040506'));
    });

    test('a long message goes out in parts of at most 170 bytes and comes back whole, in any order', () {
      final text = 'Grüße 👋 ' * 14;
      final frames = encodeHistRec(rec(5, text: text, name: 'Ann'));
      expect(frames.length, 2);
      expect(frames.every((f) => f.length <= 170), isTrue);
      final page = HistPageReader(5);
      for (final f in frames.reversed) {
        page.add(decodeHistRec(f)!);
      }
      final r = page.records().single;
      expect((r.text, r.senderName, r.status, r.hops, r.snr), (text, 'Ann', 3, 2, -4.5));
    });

    test('short, wrong and unknown frames are ignored', () {
      expect(decodeHistRec(Uint8List(10)), isNull);
      expect(decodeHistRec(Uint8List(40)..[0] = 0xF8), isNull, reason: 'zero parts');
      expect(decodeHistDone(Uint8List(5)..[0] = 0xF9), isNull);
      expect(decodeHistChanged(Uint8List(9)), isNull);
      final f = encodeHistRec(rec(1)).single..[5] = 9;
      final page = HistPageReader(0)..add(decodeHistRec(f)!);
      expect(page.records(), isEmpty);
      expect(page.arrived, 1, reason: 'still counted, so the page is not asked for again');
    });

    test('MSG_DONE with and without the count; a missing frame shows', () {
      const d = HistDone(lastId: 3, newestId: 9, oldestId: 1, storeId: 0xDEADBEEF, more: true, sent: 3);
      final back = decodeHistDone(encodeHistDone(d))!;
      expect((back.lastId, back.newestId, back.oldestId, back.storeId, back.more, back.sent), (3, 9, 1, 0xDEADBEEF, true, 3));
      const old = HistDone(lastId: 3, newestId: 9, oldestId: 1, storeId: 1, more: false);
      expect(encodeHistDone(old).length, 18);
      expect(decodeHistDone(encodeHistDone(old))!.sent, isNull);
      final page = HistPageReader(1)
        ..add(decodeHistRec(encodeHistRec(rec(1)).single)!)
        ..add(decodeHistRec(encodeHistRec(rec(3)).single)!);
      expect(page.complete(back), isFalse, reason: 'record 2 was lost');
      expect(page.complete(old), isTrue, reason: 'cannot be told without the count');
      page.add(decodeHistRec(encodeHistRec(rec(2)).single)!);
      expect(page.complete(back), isTrue);
    });

    test('only MeshSonar Firmware 2.4.0 and later', () {
      bool serves(String v) => servesHistory(MeshSonarFw.tryParseStrings(v, null));
      expect(serves('v1.19.0-ms2.4.0'), isTrue);
      expect(serves('v1.19.0-ms2.10.1'), isTrue);
      expect(serves('v1.19.0-ms3.0.0'), isTrue);
      expect(serves('v1.19.0-ms2.3.9'), isFalse);
      expect(serves('v1.19.0'), isFalse);
      expect(servesHistory(null), isFalse);
    });
  });

  group('RadioHistorySync', () {
    late StreamController<Uint8List> push;
    late Book book;
    late List<Uint8List> sent;
    late RadioHistorySync s;
    var quiet = true, up = true, answer = true;
    var records = <int>[];
    var storeId = 1;
    var lose = 0;

    void serve(Uint8List f) {
      if (f[0] != HistCmd.get || !answer) return;
      final from = ByteData.sublistView(f).getUint32(1, Endian.little);
      final ids = records.where((i) => i >= from).toList();
      final page = ids.take(f[5]).toList();
      for (final i in page) {
        if (lose > 0) {
          lose--;
          continue;
        }
        push.add(encodeHistRec(rec(i)).single);
      }
      push.add(encodeHistDone(HistDone(lastId: page.isEmpty ? 0 : page.last, newestId: records.isEmpty ? 0 : records.last, oldestId: 1, storeId: storeId, more: ids.length > page.length, sent: page.length)));
    }

    setUp(() {
      push = StreamController<Uint8List>.broadcast();
      book = Book();
      sent = [];
      quiet = up = answer = true;
      records = [for (var i = 1; i <= 20; i++) i];
      storeId = 1;
      lose = 0;
      s = RadioHistorySync(
          pushes: push.stream,
          send: (f) async {
            sent.add(f);
            scheduleMicrotask(() => serve(f));
          },
          connected: () => up,
          quiet: () => quiet,
          book: book,
          pageTimeout: const Duration(milliseconds: 40),
          settle: const Duration(milliseconds: 30),
          quietCheck: const Duration(milliseconds: 5),
          retryAfter: const Duration(milliseconds: 60));
    });
    tearDown(() => s.dispose());
    Future<void> wait([int ms = 150]) => Future<void>.delayed(Duration(milliseconds: ms));
    int froms(int i) => ByteData.sublistView(sent[i]).getUint32(1, Endian.little);

    test('pages until nothing is left; nothing goes out before start', () async {
      await wait(20);
      expect(sent, isEmpty);
      s.start();
      await wait();
      expect(book.got, records);
      expect([for (var i = 0; i < sent.length; i++) froms(i)], [0, 9, 17]);
      expect((s.synced, book.caught, book.storeId), (true, 1, 1));
    });

    test('a lost frame: the page is asked for again', () async {
      lose = 1;
      s.start();
      await wait();
      expect(book.got, records);
      expect(froms(1), 0);
    });

    test('no answer: tries again later and goes on', () async {
      answer = false;
      s.start();
      await wait(100);
      expect(book.got, isEmpty);
      answer = true;
      await wait(400);
      expect(book.got, records);
    });

    test('waits while the link is busy', () async {
      quiet = false;
      s.start();
      await wait(60);
      expect(sent, isEmpty);
      quiet = true;
      await wait();
      expect(book.got, records);
    });

    test('several MSG_CHANGED become one request, from the lowest', () async {
      s.start();
      await wait();
      sent.clear();
      book.got.clear();
      records.addAll([21, 22]);
      push
        ..add(encodeHistChanged(21, 21))
        ..add(encodeHistChanged(19, 21))
        ..add(encodeHistChanged(22, 22));
      await wait();
      expect(sent, hasLength(1));
      expect(froms(0), 19);
      expect(book.got, [19, 20, 21, 22]);
    });

    test('another history file: read from the start', () async {
      book
        ..storeId = 99
        ..high = 15;
      s.start();
      await wait();
      expect(froms(0), 15, reason: 'the last record it has');
      expect(froms(1), 1);
      expect(froms(2), greaterThan(1));
      expect(book.got, records);
      expect((book.storeId, book.stores), (1, 1));
    });

    test('a read mark goes out after the history was read; a dropped link sends nothing more', () async {
      var done = 0;
      book.marks = [HistReadMark(encodeHistRead(channel: false, key: [1, 2, 3, 4, 5, 6], upToId: 7), () => done++)];
      s.readOnPhone();
      await wait(60);
      expect(sent, isEmpty, reason: 'not before the first read of the history');
      s.start();
      await wait();
      expect(sent.last[0], HistCmd.read);
      expect(done, 1);
      sent.clear();
      up = false;
      s.readOnPhone();
      push.add(encodeHistChanged(3, 20));
      await wait();
      expect(sent, isEmpty);
    });
  });
}
