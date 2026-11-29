import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/radio_backlog.dart';

void main() {
  group('app -> radio frames', () {
    test('BK_INFO is one byte', () => expect(encodeBkInfo(), [0xE0]));

    test('BK_GET little-endian from_seq and max', () {
      expect(encodeBkGet(0x01020304, 20), [0xE1, 0x04, 0x03, 0x02, 0x01, 20]);
    });

    test('BK_ACK ranges', () {
      final f = encodeBkAck([(1, 5), (0x100, 0x101)]);
      expect(f, hasLength(1));
      expect(f.single, [0xE2, 2, 1, 0, 0, 0, 5, 0, 0, 0, 0, 1, 0, 0, 1, 1, 0, 0]);
    });

    test('BK_ACK splits past 255 ranges', () {
      final r = [for (var i = 0; i < 300; i++) (i * 2, i * 2)];
      final f = encodeBkAck(r);
      expect(f.map((x) => x[1]), [255, 45]);
      expect(f.first.length, 2 + 8 * 255);
    });

    test('WEB_OPEN minutes', () => expect(encodeWebOpen(10), [0xE3, 10, 0]));

    test('ranges merge and sort', () {
      expect(bkRanges([5, 1, 2, 3, 9, 10, 3]), [(1, 3), (5, 5), (9, 10)]);
      expect(bkRanges(const []), isEmpty);
    });
  });

  group('radio -> app pushes', () {
    test('BK_INFO_RESP round trip', () {
      final f = encodeBkInfoResp(const BkInfo(pending: 42, oldestTs: 1700000000, firstSeq: 7, lastSeq: 48, shareMode: 3));
      expect(f.length, 18);
      final i = decodeBkPush(f) as BkInfo;
      expect([i.pending, i.oldestTs, i.firstSeq, i.lastSeq, i.shareMode], [42, 1700000000, 7, 48, 3]);
      expect(BkShare.handsOff(i.shareMode), isTrue);
      expect(BkShare.sharing(0), isFalse);
      expect(BkShare.handsOff(BkShare.wifi), isFalse);
    });

    test('BK_REC field layout', () {
      final r = BkRecord(seq: 9, ts: 1700000000, ms: 123, latE6: -40123456, lonE6: 83000001, snr4: -21, rssi: -110, kind: 0,
          raw: Uint8List.fromList([1, 2, 3]));
      final f = encodeBkRec(r).single;
      expect(f[0], 0xE9);
      expect(f.length, 25 + 3);
      final p = decodeBkPush(f) as BkRecPart;
      expect([p.seq, p.ts, p.ms, p.latE6, p.lonE6, p.snr4, p.rssi, p.kind, p.part, p.parts, p.rawLenTotal],
          [9, 1700000000, 123, -40123456, 83000001, -21, -110, 0, 0, 1, 3]);
      expect(p.bytes, [1, 2, 3]);
    });

    test('BK_DONE and WEB_INFO', () {
      final d = decodeBkPush(encodeBkDone(100, 5)) as BkDone;
      expect([d.lastSeqSent, d.remaining], [100, 5]);
      final w = decodeBkPush(encodeBkWebInfo(const BkWebInfo(on: true, ipv4: 0x0401A8C0, port: 80, minutesLeft: 9))) as BkWebInfo;
      expect(w.on, isTrue);
      expect(w.ip, '192.168.1.4');
      expect([w.port, w.minutesLeft], [80, 9]);
    });

    test('short or unrelated frames decode to null', () {
      expect(decodeBkPush(Uint8List.fromList([0xE8, 1, 2])), isNull);
      expect(decodeBkPush(Uint8List.fromList([0xE9])), isNull);
      expect(decodeBkPush(Uint8List.fromList([0x88, 0, 0])), isNull);
      expect(decodeBkPush(Uint8List(0)), isNull);
    });
  });

  group('reassembly', () {
    BkRecord rec(int seq, int len) => BkRecord(seq: seq, ts: 1, ms: 2, latE6: 3, lonE6: 4, snr4: 5, rssi: -6, kind: 0,
        raw: Uint8List.fromList([for (var i = 0; i < len; i++) (i * 7 + seq) & 0xff]));

    test('parts joined in any order, interleaved across records', () {
      final a = encodeBkRec(rec(1, 200), maxPart: 60), b = encodeBkRec(rec(2, 130), maxPart: 60);
      expect(a.length, 4);
      expect(b.length, 3);
      final j = BkReassembler();
      final out = <BkRecord>[];
      for (final f in [a[3], b[1], a[0], b[0], a[2], b[2], a[1]]) {
        final r = j.add(decodeBkPush(f) as BkRecPart);
        if (r != null) out.add(r);
      }
      expect(out.map((r) => r.seq), [2, 1]);
      expect(out[1].raw, rec(1, 200).raw);
      expect(out[0].raw, rec(2, 130).raw);
      expect(j.open, 0);
    });

    test('a single-part record completes at once', () {
      final r = BkReassembler().add(decodeBkPush(encodeBkRec(rec(3, 40)).single) as BkRecPart);
      expect(r?.raw.length, 40);
      expect(r?.at, DateTime.fromMillisecondsSinceEpoch(1002, isUtc: true));
    });

    test('a length mismatch is dropped', () {
      final f = encodeBkRec(rec(4, 10)).single;
      f[24] = 11;
      final j = BkReassembler();
      expect(j.add(decodeBkPush(f) as BkRecPart), isNull);
      expect(j.open, 0);
    });

    test('a duplicate part does not complete early', () {
      final a = encodeBkRec(rec(5, 100), maxPart: 50);
      final j = BkReassembler();
      expect(j.add(decodeBkPush(a[0]) as BkRecPart), isNull);
      expect(j.add(decodeBkPush(a[0]) as BkRecPart), isNull);
      expect(j.add(decodeBkPush(a[1]) as BkRecPart)?.raw, rec(5, 100).raw);
    });
  });
}
