// MeshSonar radio "store and hand off" over the BLE companion link (MeshSonar radios only; MeshSonarFw). The radio logs
// every packet it hears to flash (time, GPS, SNR, RSSI, raw bytes) and hands the records to the app, which uploads them
// to MeshSonar as the radio (lib/core/mqtt/radio_handoff.dart). All fields little-endian.
//
// App -> radio (first byte is the command):
//   0xE0 BK_INFO   u8 version (2: journal + live records, firmware 0.4+; 3: the same, every record with its own region,
//                  firmware after 2.4.0; an older radio answers with the version it speaks)
//   0xE1 BK_GET    u32 from_seq, u8 max_records
//   0xE2 BK_ACK    u8 n, n x (u32 first_seq, u32 last_seq)   inclusive ranges uploaded AND acked by the broker (QoS 1)
//   0xE3 WEB_OPEN  u16 minutes
// Radio -> app (push frames, arrive on MeshCoreCompanionLink.rawPushes):
//   0xE8 BK_INFO_RESP u32 pending_count, u32 oldest_ts, u32 first_seq, u32 last_seq, u8 share_mode, 3 x ASCII region
//                     (0.3+, zeros when none), u8 protocol version (0.4+: 2 or 3). 18 bytes from 0.2, 21 from 0.3, 22 from 0.4.
//   0xE9 BK_REC       u32 seq, u32 ts, u16 ms, i32 lat_e6, i32 lon_e6, i8 snr4, i8 rssi, u8 kind, u8 part, u8 parts,
//                     u8 raw_len_total, then this part's raw bytes (the raw is split over `parts` frames; join by seq).
//                     kind bit 7 set (version 3): 3 x ASCII region the packet was heard in, then the raw bytes
//   0xEA BK_DONE      u32 last_seq_sent, u32 remaining
//   0xEB WEB_INFO     u8 on, u32 ipv4, u16 port, u16 minutes_left
//   0xEE LIVE_REC     (v2 sessions) BK_REC's layout, pushed once for each packet as it is heard. The record is in the
//                     backlog too until the app BK_ACKs its seq (meshsonar-firmware docs/handoff-protocol.md).
// Pure Dart: no Flutter imports.
import 'dart:typed_data';

abstract final class BkCmd {
  static const int info = 0xE0;
  static const int get = 0xE1;
  static const int ack = 0xE2;
  static const int webOpen = 0xE3;
}

abstract final class BkPush {
  static const int infoResp = 0xE8;
  static const int rec = 0xE9;
  static const int done = 0xEA;
  static const int webInfo = 0xEB;
  static const int liveRec = 0xEE;
  static bool isBacklog(int code) => (code >= infoResp && code <= webInfo) || code == liveRec;
}

/// The hand-off protocol version this app speaks (sent in BK_INFO). 2 = journal + live records (firmware 0.4+); 3 = also
/// the records of every region, each with its own.
const int bkProtocolVersion = 3;

/// BK_INFO_RESP share_mode bits. 0 = the radio does not share. Bit 0: the radio uploads over its own Wi-Fi. Bit 1: the
/// radio hands its records to the connected app, which uploads them as the radio.
abstract final class BkShare {
  static const int wifi = 0x01;
  static const int handoff = 0x02;
  static bool sharing(int mode) => mode != 0;
  static bool handsOff(int mode) => mode & handoff != 0;
}

/// BK_REC kind.
abstract final class BkKind {
  static const int packet = 0;
  static const int gps = 1;

  /// Set in the kind byte when the record's region follows the header (version 3).
  static const int regionFlag = 0x80;
}

/// The most ranges one BK_ACK carries (u8 n).
const int bkAckMaxRanges = 255;

/// BK_INFO with the protocol version byte. A radio on firmware 0.3 or older ignores the byte and answers as before.
Uint8List encodeBkInfo({int version = bkProtocolVersion}) => Uint8List.fromList([BkCmd.info, version & 0xff]);

Uint8List encodeBkGet(int fromSeq, int maxRecords) {
  final b = ByteData(6)
    ..setUint8(0, BkCmd.get)
    ..setUint32(1, fromSeq & 0xffffffff, Endian.little)
    ..setUint8(5, maxRecords.clamp(1, 255));
  return b.buffer.asUint8List();
}

/// One BK_ACK frame per at most [bkAckMaxRanges] ranges.
List<Uint8List> encodeBkAck(List<(int, int)> ranges) {
  final out = <Uint8List>[];
  for (var i = 0; i < ranges.length; i += bkAckMaxRanges) {
    final part = ranges.sublist(i, (i + bkAckMaxRanges).clamp(0, ranges.length));
    final b = ByteData(2 + 8 * part.length)
      ..setUint8(0, BkCmd.ack)
      ..setUint8(1, part.length);
    for (var k = 0; k < part.length; k++) {
      b.setUint32(2 + 8 * k, part[k].$1 & 0xffffffff, Endian.little);
      b.setUint32(6 + 8 * k, part[k].$2 & 0xffffffff, Endian.little);
    }
    out.add(b.buffer.asUint8List());
  }
  return out;
}

Uint8List encodeWebOpen(int minutes) {
  final b = ByteData(3)
    ..setUint8(0, BkCmd.webOpen)
    ..setUint16(1, minutes.clamp(0, 0xffff), Endian.little);
  return b.buffer.asUint8List();
}

/// Sorted, merged inclusive ranges of [seqs].
List<(int, int)> bkRanges(Iterable<int> seqs) {
  final s = seqs.toSet().toList()..sort();
  final out = <(int, int)>[];
  for (final x in s) {
    if (out.isNotEmpty && out.last.$2 + 1 == x) {
      out[out.length - 1] = (out.last.$1, x);
    } else {
      out.add((x, x));
    }
  }
  return out;
}

class BkInfo {
  final int pending, oldestTs, firstSeq, lastSeq, shareMode;
  /// The radio's MeshSonar region code (IATA), when it sends one (optional 3 bytes after share_mode).
  final String? iata;

  /// The hand-off protocol version the radio speaks (byte 21, firmware 0.4+); 1 when the reply is shorter.
  final int version;
  const BkInfo({
    required this.pending,
    required this.oldestTs,
    required this.firstSeq,
    required this.lastSeq,
    required this.shareMode,
    this.iata,
    this.version = 1,
  });

  /// A v2 session: the radio journals every packet and pushes LIVE_REC; the app must not publish LOG_RX itself.
  bool get journal => version >= 2;
}

/// One BK_REC or LIVE_REC frame (one part of a record).
class BkRecPart {
  final int seq, ts, ms, latE6, lonE6, snr4, rssi, kind, part, parts, rawLenTotal;
  final Uint8List bytes;

  /// A LIVE_REC (0xEE) push rather than a BK_REC answer to BK_GET.
  final bool live;

  /// The region the packet was heard in (version 3); null from an older radio.
  final String? region;
  const BkRecPart({
    this.live = false,
    this.region,
    required this.seq,
    required this.ts,
    required this.ms,
    required this.latE6,
    required this.lonE6,
    required this.snr4,
    required this.rssi,
    required this.kind,
    required this.part,
    required this.parts,
    required this.rawLenTotal,
    required this.bytes,
  });
}

/// A whole record (all parts joined).
class BkRecord {
  final int seq, ts, ms, latE6, lonE6, snr4, rssi, kind;
  final Uint8List raw;

  /// The region the packet was heard in (version 3); null from an older radio.
  final String? region;
  const BkRecord({
    this.region,
    required this.seq,
    required this.ts,
    required this.ms,
    required this.latE6,
    required this.lonE6,
    required this.snr4,
    required this.rssi,
    required this.kind,
    required this.raw,
  });

  /// UTC time the radio heard it.
  DateTime get at => DateTime.fromMillisecondsSinceEpoch(ts * 1000 + ms, isUtc: true);
}

class BkDone {
  final int lastSeqSent, remaining;
  const BkDone(this.lastSeqSent, this.remaining);
}

class BkWebInfo {
  final bool on;
  final int ipv4, port, minutesLeft;
  const BkWebInfo({required this.on, required this.ipv4, required this.port, required this.minutesLeft});

  /// Dotted quad; the u32 is little-endian on the wire, so its lowest byte is the first octet (lwIP's ip4_addr order).
  String get ip => [ipv4 & 0xff, (ipv4 >> 8) & 0xff, (ipv4 >> 16) & 0xff, (ipv4 >> 24) & 0xff].join('.');
}

/// Decodes a backlog push; null for any other frame or a short one.
Object? decodeBkPush(Uint8List f) {
  if (f.isEmpty) return null;
  final d = ByteData.sublistView(f);
  switch (f[0]) {
    case BkPush.infoResp:
      if (f.length < 18) return null;
      return BkInfo(
        pending: d.getUint32(1, Endian.little),
        oldestTs: d.getUint32(5, Endian.little),
        firstSeq: d.getUint32(9, Endian.little),
        lastSeq: d.getUint32(13, Endian.little),
        shareMode: f[17],
        iata: f.length >= 21 && f[18] != 0 ? String.fromCharCodes(f.sublist(18, 21)) : null,
        version: f.length >= 22 && f[21] > 1 ? f[21] : 1,
      );
    case BkPush.rec:
    case BkPush.liveRec:
      if (f.length < 25) return null;
      final tagged = f[21] & BkKind.regionFlag != 0;
      if (tagged && f.length < 28) return null;
      return BkRecPart(
        region: tagged ? String.fromCharCodes(f.sublist(25, 28)) : null,
        live: f[0] == BkPush.liveRec,
        seq: d.getUint32(1, Endian.little),
        ts: d.getUint32(5, Endian.little),
        ms: d.getUint16(9, Endian.little),
        latE6: d.getInt32(11, Endian.little),
        lonE6: d.getInt32(15, Endian.little),
        snr4: d.getInt8(19),
        rssi: d.getInt8(20),
        kind: f[21] & ~BkKind.regionFlag,
        part: f[22],
        parts: f[23],
        rawLenTotal: f[24],
        bytes: Uint8List.fromList(f.sublist(tagged ? 28 : 25)),
      );
    case BkPush.done:
      if (f.length < 9) return null;
      return BkDone(d.getUint32(1, Endian.little), d.getUint32(5, Endian.little));
    case BkPush.webInfo:
      if (f.length < 10) return null;
      return BkWebInfo(
        on: f[1] != 0,
        ipv4: d.getUint32(2, Endian.little),
        port: d.getUint16(6, Endian.little),
        minutesLeft: d.getUint16(8, Endian.little),
      );
  }
  return null;
}

/// Encoders for the radio's side (tests and the simulator).
/// 18 bytes (firmware 0.2 layout) for a v1 reply without a region, 21 (0.3) with one, 22 (0.4) for version 2+.
Uint8List encodeBkInfoResp(BkInfo i) {
  final len = i.version >= 2 ? 22 : (i.iata != null ? 21 : 18);
  final b = ByteData(len)
    ..setUint8(0, BkPush.infoResp)
    ..setUint32(1, i.pending, Endian.little)
    ..setUint32(5, i.oldestTs, Endian.little)
    ..setUint32(9, i.firstSeq, Endian.little)
    ..setUint32(13, i.lastSeq, Endian.little)
    ..setUint8(17, i.shareMode);
  final code = i.iata?.codeUnits ?? const <int>[];
  for (var k = 0; k < 3 && k < code.length && len >= 21; k++) {
    b.setUint8(18 + k, code[k] & 0xff);
  }
  if (len >= 22) b.setUint8(21, i.version);
  return b.buffer.asUint8List();
}

/// [r] as BK_REC frames (LIVE_REC when [live]), its raw split into parts of at most [maxPart] bytes. A record with a
/// region is written in the version 3 layout.
List<Uint8List> encodeBkRec(BkRecord r, {int maxPart = 150, bool live = false}) {
  final parts = r.raw.isEmpty ? 1 : (r.raw.length + maxPart - 1) ~/ maxPart;
  final region = r.region?.codeUnits;
  final head = region == null ? 25 : 28;
  return [
    for (var p = 0; p < parts; p++)
      () {
        final chunk = r.raw.sublist(p * maxPart, ((p + 1) * maxPart).clamp(0, r.raw.length));
        final b = ByteData(head + chunk.length)
          ..setUint8(0, live ? BkPush.liveRec : BkPush.rec)
          ..setUint32(1, r.seq, Endian.little)
          ..setUint32(5, r.ts, Endian.little)
          ..setUint16(9, r.ms, Endian.little)
          ..setInt32(11, r.latE6, Endian.little)
          ..setInt32(15, r.lonE6, Endian.little)
          ..setInt8(19, r.snr4)
          ..setInt8(20, r.rssi)
          ..setUint8(21, region == null ? r.kind : r.kind | BkKind.regionFlag)
          ..setUint8(22, p)
          ..setUint8(23, parts)
          ..setUint8(24, r.raw.length);
        final u = b.buffer.asUint8List()..setRange(head, head + chunk.length, chunk);
        if (region != null) u.setRange(25, 28, region);
        return u;
      }(),
  ];
}

Uint8List encodeBkDone(int lastSeqSent, int remaining) {
  final b = ByteData(9)
    ..setUint8(0, BkPush.done)
    ..setUint32(1, lastSeqSent, Endian.little)
    ..setUint32(5, remaining, Endian.little);
  return b.buffer.asUint8List();
}

Uint8List encodeBkWebInfo(BkWebInfo w) {
  final b = ByteData(10)
    ..setUint8(0, BkPush.webInfo)
    ..setUint8(1, w.on ? 1 : 0)
    ..setUint32(2, w.ipv4, Endian.little)
    ..setUint16(6, w.port, Endian.little)
    ..setUint16(8, w.minutesLeft, Endian.little);
  return b.buffer.asUint8List();
}

/// Joins BK_REC parts by seq. Parts are numbered 0..parts-1 (a radio that numbers them from 1 works too: the index is
/// taken modulo `parts`). A record is complete when every part arrived and the joined length is raw_len_total.
class BkReassembler {
  final Map<int, _Partial> _open = {};

  /// Records still waiting for parts.
  int get open => _open.length;

  /// Adds [p]; returns the whole record when this was its last missing part, else null.
  BkRecord? add(BkRecPart p) {
    final parts = p.parts < 1 ? 1 : p.parts;
    final w = _open.putIfAbsent(p.seq, () => _Partial(p, parts));
    if (w.parts != parts) {
      _open[p.seq] = _Partial(p, parts); // restarted with a different split: start over
    }
    final cur = _open[p.seq]!;
    cur.chunks[p.part % parts] = p.bytes;
    if (cur.chunks.length < parts) return null;
    final b = BytesBuilder(copy: false);
    for (var i = 0; i < parts; i++) {
      b.add(cur.chunks[i]!);
    }
    final raw = b.toBytes();
    _open.remove(p.seq);
    if (raw.length != cur.first.rawLenTotal) return null; // a damaged record: dropped, not acked, the radio resends it
    final f = cur.first;
    return BkRecord(seq: f.seq, ts: f.ts, ms: f.ms, latE6: f.latE6, lonE6: f.lonE6, snr4: f.snr4, rssi: f.rssi, kind: f.kind, raw: raw, region: f.region);
  }

  void clear() => _open.clear();
}

class _Partial {
  final BkRecPart first;
  final int parts;
  final Map<int, Uint8List> chunks = {};
  _Partial(this.first, this.parts);
}
