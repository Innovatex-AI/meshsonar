import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/radio_backlog.dart';

void main() {
  group('app -> radio frames', () {
    test('BK_INFO carries protocol version 3', () {
      expect(bkProtocolVersion, 3);
      expect(encodeBkInfo(), [0xE0, 3]);
      expect(encodeBkInfo(version: 1), [0xE0, 1]);
    });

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

  group('BK_INFO_RESP versions', () {
    Uint8List resp(int len) {
      final b = ByteData(len)
        ..setUint8(0, 0xE8)
        ..setUint32(1, 5, Endian.little)
        ..setUint32(5, 1700000000, Endian.little)
        ..setUint32(9, 100, Endian.little)
        ..setUint32(13, 104, Endian.little)
        ..setUint8(17, 3);
      final u = b.buffer.asUint8List();
      if (len >= 21) u.setRange(18, 21, 'CMH'.codeUnits);
      if (len >= 22) u[21] = 2;
      return u;
    }

    test('22 bytes (firmware 0.4): region and protocol 2', () {
      final i = decodeBkPush(resp(22)) as BkInfo;
      expect([i.pending, i.oldestTs, i.firstSeq, i.lastSeq, i.shareMode], [5, 1700000000, 100, 104, 3]);
      expect(i.iata, 'CMH');
      expect(i.version, 2);
      expect(i.journal, isTrue);
    });

    test('21 bytes (firmware 0.3): region, protocol 1', () {
      final i = decodeBkPush(resp(21)) as BkInfo;
      expect(i.iata, 'CMH');
      expect(i.version, 1);
      expect(i.journal, isFalse);
    });

    test('18 bytes (firmware 0.2): no region, protocol 1', () {
      final i = decodeBkPush(resp(18)) as BkInfo;
      expect(i.iata, isNull);
      expect(i.version, 1);
    });

    test('a version byte of 0 reads as 1', () {
      final f = resp(22)..[21] = 0;
      expect((decodeBkPush(f) as BkInfo).version, 1);
    });

    test('encoder lengths follow the firmware', () {
      expect(encodeBkInfoResp(const BkInfo(pending: 1, oldestTs: 2, firstSeq: 3, lastSeq: 4, shareMode: 3)).length, 18);
      expect(encodeBkInfoResp(const BkInfo(pending: 1, oldestTs: 2, firstSeq: 3, lastSeq: 4, shareMode: 3, iata: 'DAY')).length, 21);
      final v2 = encodeBkInfoResp(const BkInfo(pending: 1, oldestTs: 2, firstSeq: 3, lastSeq: 4, shareMode: 3, iata: 'DAY', version: 2));
      expect(v2.length, 22);
      final i = decodeBkPush(v2) as BkInfo;
      expect([i.iata, i.version], ['DAY', 2]);
    });
  });

  group('LIVE_REC (0xEE)', () {
    BkRecord r(int seq, int len) => BkRecord(
        seq: seq, ts: 1700000123, ms: 456, latE6: 1, lonE6: -2, snr4: -9, rssi: -88, kind: BkKind.packet,
        raw: Uint8List.fromList([for (var i = 0; i < len; i++) i & 0xff]));

    test('is a hand-off push with BK_REC layout, marked live', () {
      expect(BkPush.liveRec, 0xEE);
      expect(BkPush.isBacklog(0xEE), isTrue);
      expect(BkPush.isBacklog(0xEC), isFalse);
      expect(BkPush.isBacklog(0xED), isFalse);
      final f = encodeBkRec(r(77, 30), live: true).single;
      expect(f[0], 0xEE);
      final p = decodeBkPush(f) as BkRecPart;
      expect(p.live, isTrue);
      expect([p.seq, p.ts, p.ms, p.snr4, p.rssi, p.part, p.parts, p.rawLenTotal], [77, 1700000123, 456, -9, -88, 0, 1, 30]);
      final b = decodeBkPush(encodeBkRec(r(77, 30)).single) as BkRecPart;
      expect(b.live, isFalse);
      expect(f.sublist(1), encodeBkRec(r(77, 30)).single.sublist(1), reason: 'only the code differs');
    });

    test('two-part LIVE_REC reassembles', () {
      final j = BkReassembler();
      final fs = encodeBkRec(r(9, 184), maxPart: 151, live: true);
      expect(fs, hasLength(2));
      expect(j.add(decodeBkPush(fs[0]) as BkRecPart), isNull);
      final whole = j.add(decodeBkPush(fs[1]) as BkRecPart);
      expect(whole?.raw, r(9, 184).raw);
      expect(whole?.at, DateTime.fromMillisecondsSinceEpoch(1700000123456, isUtc: true));
    });

    test('ack ranges for live seqs', () {
      final f = encodeBkAck(bkRanges([0xFFFFFFFE, 0xFFFFFFFF, 7, 8, 10])).single;
      expect(f[1], 3);
      expect(f.sublist(2, 10), [7, 0, 0, 0, 8, 0, 0, 0]);
      expect(f.sublist(10, 18), [10, 0, 0, 0, 10, 0, 0, 0]);
      expect(f.sublist(18), [0xFE, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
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

  group('version 3 records (region in the record)', () {
    test('firmware bytes decode: region out, kind clean, raw after the region', () {
      final f = Uint8List.fromList([
        0xE9, 4, 3, 2, 1, 0xF0, 0x5E, 0x2C, 0x6B, 250, 0, 0xBC, 0x13, 0xB5, 0x02, 0xD0, 0xF3, 0x7C, 0xFB, 0xEB, 0x9B, //
        0x80, 0, 1, 3, 0x59, 0x4F, 0x57, 1, 2, 3,
      ]);
      final p = decodeBkPush(f) as BkRecPart;
      expect([p.seq, p.ts, p.ms, p.latE6, p.lonE6, p.snr4, p.rssi], [0x01020304, 1798070000, 250, 45421500, -75697200, -21, -101]);
      expect([p.region, p.kind, p.bytes], ['YOW', BkKind.packet, [1, 2, 3]]);
      final r = BkReassembler().add(p)!;
      expect(r.region, 'YOW');
      expect(encodeBkRec(r, maxPart: 148).single, f);
    });
    test('a 184-byte packet in two 176-byte frames joins back with its region', () {
      final r = BkRecord(
          seq: 9, ts: 1798070000, ms: 0, latE6: 0, lonE6: 0, snr4: 0, rssi: -90, kind: BkKind.packet, region: 'DAY',
          raw: Uint8List.fromList([for (var i = 0; i < 184; i++) i]));
      final frames = encodeBkRec(r, maxPart: 148, live: true);
      expect(frames.map((f) => f.length), [176, 64]);
      final j = BkReassembler();
      expect(j.add(decodeBkPush(frames[0]) as BkRecPart), isNull);
      final got = j.add(decodeBkPush(frames[1]) as BkRecPart)!;
      expect([got.region, got.raw], ['DAY', r.raw]);
    });
    test('cut before the region: dropped', () {
      final f = Uint8List(26)..[0] = 0xE9..[21] = 0x80;
      expect(decodeBkPush(f), isNull);
    });
  });
}
