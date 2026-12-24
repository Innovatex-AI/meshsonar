import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/mqtt/mqtt_transport.dart';
import 'package:meshsonar/core/mqtt/mqtt_payload.dart' show mqttTimestamp;
import 'package:meshsonar/core/mqtt/radio_handoff.dart';
import 'package:meshsonar/radio/radio_api.dart' show RxPacket;
import 'package:meshsonar/radio/radio_backlog.dart';

const _key = 'ab12cd34ef56ab12cd34ef56ab12cd34ef56ab12cd34ef56ab12cd34ef56ab12';

class _AckTransport implements MqttAckTransport {
  final List<(String, String, bool)> sent = [];
  MqttConnectRequest? req;
  bool ackAll = true;
  int failAfter = 1 << 30;

  @override
  Future<MqttConnectResult> connect(MqttConnectRequest request) async {
    req = request;
    return const MqttConnectResult(MqttConnectOutcome.accepted);
  }

  @override
  bool publish(String topic, String payload, {int qos = 0, bool retain = false}) {
    sent.add((topic, payload, false));
    return true;
  }

  @override
  Future<bool> publishAcked(String topic, String payload, {Duration timeout = const Duration(seconds: 15)}) async {
    if (sent.length >= failAfter) return false;
    sent.add((topic, payload, true));
    return ackAll;
  }

  @override
  Future<void> disconnect() async {}

  @override
  set onDropped(void Function()? callback) {}
}

/// A radio holding [records]; answers BK_INFO / BK_GET / BK_ACK / WEB_OPEN like the firmware contract.
class _Radio {
  final StreamController<Uint8List> pushes = StreamController.broadcast();
  final List<BkRecord> records;
  final List<List<(int, int)>> acks = [];
  final List<Uint8List> infos = [];
  int shareMode;

  /// Protocol the radio speaks: 1 = firmware 0.3 (21-byte reply, ignores the version byte), 2 = firmware 0.4, 3 = a region
  /// in every record.
  int protocol;
  _Radio(this.records, {this.shareMode = BkShare.handoff, this.protocol = 1});

  /// The app asked for a v2 session in its last BK_INFO and the radio speaks v2.
  bool get v2 => protocol >= 2 && infos.isNotEmpty && infos.last.length >= 2 && infos.last[1] >= 2;

  /// v2: the radio hears [r]: journalled in the backlog and pushed at once as LIVE_REC.
  void hear(BkRecord r) {
    records.add(r);
    if (!v2) return;
    for (final f in encodeBkRec(r, maxPart: 151, live: true)) {
      pushes.add(f);
    }
  }

  Future<void> write(Uint8List f) async {
    final d = ByteData.sublistView(f);
    scheduleMicrotask(() {
      switch (f[0]) {
        case BkCmd.info:
          infos.add(Uint8List.fromList(f));
          pushes.add(encodeBkInfoResp(BkInfo(
            pending: records.length,
            oldestTs: records.isEmpty ? 0 : records.first.ts,
            firstSeq: records.isEmpty ? 0 : records.first.seq,
            lastSeq: records.isEmpty ? 0 : records.last.seq,
            shareMode: shareMode,
            iata: 'CMH', // 21 bytes for protocol 1 (firmware 0.3), 22 for 2 (0.4)
            version: protocol,
          )));
        case BkCmd.get:
          final from = d.getUint32(1, Endian.little), max = f[5];
          final out = records.where((r) => r.seq >= from).take(max).toList();
          for (final r in out) {
            for (final p in encodeBkRec(r, maxPart: 40)) {
              pushes.add(p);
            }
          }
          final last = out.isEmpty ? from - 1 : out.last.seq;
          pushes.add(encodeBkDone(last, records.where((r) => r.seq > last).length));
        case BkCmd.ack:
          final n = f[1];
          final ranges = [for (var i = 0; i < n; i++) (d.getUint32(2 + 8 * i, Endian.little), d.getUint32(6 + 8 * i, Endian.little))];
          acks.add(ranges);
          records.removeWhere((r) => ranges.any((x) => r.seq >= x.$1 && r.seq <= x.$2));
        case BkCmd.webOpen:
          pushes.add(encodeBkWebInfo(const BkWebInfo(on: true, ipv4: 0x0A00A8C0, port: 80, minutesLeft: 10)));
      }
    });
  }
}

BkRecord _rec(int seq, int ts, {int kind = BkKind.packet, String? region}) => BkRecord(
    region: region,
    seq: seq, ts: ts, ms: 250, latE6: 40100000, lonE6: -82900000, snr4: -21, rssi: -101, kind: kind,
    raw: Uint8List.fromList([for (var i = 0; i < 90; i++) (seq + i) & 0xff]));

String mqttTimestampFor(DateTime at) => mqttTimestamp(at.toUtc());

void main() {
  test('packet body matches MSPayload::packetBody byte for byte', () {
    final at = DateTime.utc(2026, 11, 29, 14, 5, 9, 7);
    expect(
      radioPacketBody(name: 'My "Radio"\\x', keyHex: _key, at: at, snr4: -21, rssi: -101, raw: [0x0a, 0xff], backlog: false),
      '{"origin":"My \\"Radio\\"\\\\x","origin_id":"${_key.toUpperCase()}","timestamp":"2026-11-29T14:05:09.007000+00:00",'
      '"type":"PACKET","direction":"rx","SNR":-5.25,"RSSI":-101,"raw":"0AFF"}',
    );
    final b = radioPacketBody(name: 'n', keyHex: _key, at: at, snr4: 20, rssi: -90, raw: [1], backlog: true);
    expect(b, endsWith('"SNR":5.00,"RSSI":-90,"raw":"01","backlog":true}'));
    expect(jsonDecode(b)['backlog'], isTrue);
  });

  test('json name drops control characters', () {
    expect(radioJsonName('a\nb\tc'), 'abc');
  });

  Future<(RadioBacklogPuller, _AckTransport, StreamController<RxPacket>)> make(_Radio radio, {DateTime Function()? clock, String? phoneRegion = 'cmh'}) async {
    final t = _AckTransport();
    final live = StreamController<RxPacket>.broadcast();
    final c = clock ?? DateTime.now;
    final p = RadioBacklogPuller(
      write: radio.write,
      pushes: radio.pushes.stream,
      live: live.stream,
      uplink: MeshSonarRadioUplink(transport: () => t, clock: c),
      publicKeyHex: _key,
      radioName: () => 'Radio',
      iata: () => phoneRegion,
      sign: () => (_) async => Uint8List(64),
      clock: c,
      ratePerMinute: 1000,
      batch: 3,
      replyTimeout: const Duration(seconds: 2),
      batchTimeout: const Duration(seconds: 2),
      liveAckDelay: const Duration(milliseconds: 10),
    );
    return (p, t, live);
  }

  Future<void> until(bool Function() cond) async {
    for (var i = 0; i < 400 && !cond(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(cond(), isTrue);
  }

  test('the radio names the region its records were heard in; the phone being elsewhere changes nothing', () async {
    final radio = _Radio([_rec(10, DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60)]);
    final (p, t, _) = await make(radio, phoneRegion: 'day');
    p.start();
    await until(() => radio.records.isEmpty);
    expect(t.sent.single.$1, startsWith('meshcore/CMH/'));
    p.dispose();
  });

  test('pulls every record, publishes as the radio at QoS 1, acks after PUBACK', () async {
    final now = DateTime.now().toUtc();
    final recent = now.millisecondsSinceEpoch ~/ 1000 - 60;
    final old = now.millisecondsSinceEpoch ~/ 1000 - 7200;
    final radio = _Radio([_rec(10, old), _rec(11, old), _rec(12, old, kind: BkKind.gps), _rec(13, recent), _rec(14, recent)]);
    final (p, t, live) = await make(radio);
    p.start();
    await until(() => radio.records.isEmpty);
    expect(t.req?.host, 'mqtt.meshsonar.com');
    expect(t.req?.username, 'v1_${_key.toUpperCase()}');
    expect(t.req?.wsPath, '/mqtt');
    expect(t.sent, hasLength(4)); // the GPS point is not published
    expect(t.sent.every((s) => s.$1 == 'meshcore/CMH/${_key.toUpperCase()}/packets' && s.$3), isTrue);
    final bodies = t.sent.map((s) => jsonDecode(s.$2) as Map<String, dynamic>).toList();
    expect(bodies.map((b) => b['backlog']), [true, true, null, null]);
    expect(radio.acks.expand((x) => x).toList(), [(10, 12), (13, 14)]);
    expect(p.status.waiting, 0);
    expect(p.status.sentThisLink, 4);
    expect(p.status.handsOff, isTrue);
    await p.dispose();
    await live.close();
  });

  test('a missing PUBACK stops the round and acks only what was acked', () async {
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200;
    final radio = _Radio([_rec(1, ts), _rec(2, ts), _rec(3, ts)]);
    final (p, t, live) = await make(radio);
    t.failAfter = 1;
    p.start();
    await until(() => radio.acks.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(radio.acks, [
      [(1, 1)],
    ]);
    expect(radio.records.map((r) => r.seq), [2, 3]);
    await p.dispose();
    await live.close();
  });

  test('backgrounded: nothing is pulled; foreground resumes', () async {
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200;
    final radio = _Radio([_rec(1, ts)]);
    final (p, t, live) = await make(radio);
    p.setForeground(false);
    p.start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(t.sent, isEmpty);
    p.setForeground(true);
    await until(() => radio.records.isEmpty);
    await p.dispose();
    await live.close();
  });

  test('paused for a file transfer: nothing is pulled; resuming pulls again', () async {
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200;
    final radio = _Radio([_rec(1, ts), _rec(2, ts)]);
    final (p, t, live) = await make(radio);
    p.setPaused(true);
    p.setPaused(true); // nested
    p.start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(t.sent, isEmpty);
    expect(p.paused, isTrue);
    p.setPaused(false);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(t.sent, isEmpty, reason: 'still paused once');
    p.setPaused(false);
    expect(p.paused, isFalse);
    await until(() => radio.records.isEmpty);
    await p.dispose();
    await live.close();
  });

  test('a radio that does not hand off: nothing published, live ignored', () async {
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 7200;
    final radio = _Radio([_rec(1, ts)], shareMode: BkShare.wifi);
    final (p, t, live) = await make(radio);
    p.start();
    await until(() => p.status.shareMode != null);
    expect(p.status.sharing, isTrue);
    live.add(RxPacket(at: DateTime.now(), raw: Uint8List.fromList([1, 2]), snrDb: 5, rssiDbm: -90));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(t.sent, isEmpty);
    await p.dispose();
    await live.close();
  });

  test('live packets are published as the radio (QoS 0, not backlog) when handing off', () async {
    final radio = _Radio([]);
    final (p, t, live) = await make(radio);
    p.start();
    await until(() => p.status.shareMode != null);
    live.add(RxPacket(at: DateTime.now(), raw: Uint8List.fromList([0xAB, 0x01]), snrDb: -2.5, rssiDbm: -97));
    await until(() => t.sent.isNotEmpty);
    final b = jsonDecode(t.sent.single.$2) as Map<String, dynamic>;
    expect(t.sent.single.$3, isFalse);
    expect(b['raw'], 'AB01');
    expect(b['SNR'], -2.5);
    expect(b.containsKey('backlog'), isFalse);
    await p.dispose();
    await live.close();
  });

  test('Wi-Fi transfer: WEB_OPEN then WEB_INFO address', () async {
    final radio = _Radio([]);
    final (p, _, live) = await make(radio);
    p.start();
    final w = await p.openWeb();
    expect(w?.ip, '192.168.0.10');
    expect(p.status.web?.on, isTrue);
    await p.dispose();
    await live.close();
  });

  group('hand-off v2 (firmware 0.4: journal + LIVE_REC)', () {
    int nowTs() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

    test('asks for v2; a LIVE_REC is published at QoS 1 with the radio time, then acked', () async {
      final radio = _Radio([], protocol: 2);
      final (p, t, live) = await make(radio);
      p.start();
      await until(() => p.status.protocol == 2);
      expect(radio.infos.first, [0xE0, 3]);
      expect(p.status.journal, isTrue);
      final r = _rec(500, nowTs() - 5);
      radio.hear(r);
      await until(() => radio.records.isEmpty);
      expect(t.sent, hasLength(1));
      expect(t.sent.single.$3, isTrue, reason: 'QoS 1');
      final b = jsonDecode(t.sent.single.$2) as Map<String, dynamic>;
      expect(b['timestamp'], mqttTimestampFor(r.at));
      expect(b.containsKey('backlog'), isFalse);
      expect(radio.acks.expand((x) => x).toList(), [(500, 500)]);
      expect(p.status.sentThisLink, 1);
      await p.dispose();
      await live.close();
    });

    test('LOG_RX is not published in a v2 session', () async {
      final radio = _Radio([], protocol: 2);
      final (p, t, live) = await make(radio);
      p.start();
      await until(() => p.status.protocol == 2);
      live.add(RxPacket(at: DateTime.now(), raw: Uint8List.fromList([1, 2]), snrDb: 5, rssiDbm: -90));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(t.sent, isEmpty);
      await p.dispose();
      await live.close();
    });

    test('many live records: each published once, acks merged into ranges', () async {
      final radio = _Radio([], protocol: 2);
      final (p, t, live) = await make(radio);
      p.start();
      await until(() => p.status.protocol == 2);
      final ts = nowTs() - 1;
      for (var s = 10; s < 20; s++) {
        radio.hear(_rec(s, ts));
      }
      radio.hear(_rec(20, ts, kind: BkKind.gps));
      await until(() => radio.records.isEmpty);
      expect(t.sent, hasLength(10), reason: 'the GPS point is acked, not published');
      final acked = radio.acks.expand((x) => x).expand((r) => [for (var s = r.$1; s <= r.$2; s++) s]).toSet();
      expect(acked, {for (var s = 10; s <= 20; s++) s});
      expect(radio.acks.length, lessThan(11), reason: 'acks are batched');
      await p.dispose();
      await live.close();
    });

    test('no duplicate: a seq already published from the backlog is only acked when its LIVE_REC comes', () async {
      final radio = _Radio([_rec(7, nowTs() - 30)], protocol: 2);
      final (p, t, live) = await make(radio);
      p.start();
      await until(() => radio.records.isEmpty);
      expect(t.sent, hasLength(1));
      final again = _rec(7, nowTs() - 30);
      for (final f in encodeBkRec(again, maxPart: 151, live: true)) {
        radio.pushes.add(f);
      }
      await until(() => radio.acks.length >= 2);
      expect(t.sent, hasLength(1), reason: 'not published twice');
      expect(radio.acks.last, [(7, 7)]);
      await p.dispose();
      await live.close();
    });

    test('backgrounded: LIVE_REC is left in the backlog, sent through BK_GET with the same time on return', () async {
      final radio = _Radio([], protocol: 2);
      final (p, t, live) = await make(radio);
      p.start();
      await until(() => p.status.protocol == 2);
      p.setForeground(false);
      final r = _rec(42, nowTs() - 10);
      radio.hear(r);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(t.sent, isEmpty);
      expect(radio.acks, isEmpty);
      expect(radio.records.map((x) => x.seq), [42]);
      p.setForeground(true);
      await until(() => radio.records.isEmpty);
      expect(t.sent, hasLength(1));
      expect((jsonDecode(t.sent.single.$2) as Map)['timestamp'], mqttTimestampFor(r.at));
      expect(radio.acks.expand((x) => x).toList(), [(42, 42)]);
      await p.dispose();
      await live.close();
    });

    test('no PUBACK: the LIVE_REC is not acked and stays in the backlog', () async {
      final radio = _Radio([], protocol: 2);
      final (p, t, live) = await make(radio);
      t.ackAll = false;
      p.start();
      await until(() => p.status.protocol == 2);
      radio.hear(_rec(3, nowTs()));
      await until(() => t.sent.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(radio.acks, isEmpty);
      expect(radio.records.map((x) => x.seq), [3]);
      await p.dispose();
      await live.close();
    });

    test('a 0.3 radio (21-byte reply, ignores the version byte) stays v1: LOG_RX published live', () async {
      final radio = _Radio([], protocol: 1);
      final (p, t, live) = await make(radio);
      p.start();
      await until(() => p.status.shareMode != null);
      expect(radio.infos.first, [0xE0, 3]);
      expect(p.status.protocol, 1);
      expect(p.status.journal, isFalse);
      live.add(RxPacket(at: DateTime.now(), raw: Uint8List.fromList([0xAB]), snrDb: 1, rssiDbm: -80));
      await until(() => t.sent.isNotEmpty);
      expect(t.sent.single.$3, isFalse, reason: 'v1 live is QoS 0');
      await p.dispose();
      await live.close();
    });

    test('a radio that never answers BK_INFO (stock MeshCore): nothing published, nothing breaks', () async {
      final pushes = StreamController<Uint8List>.broadcast();
      final writes = <Uint8List>[];
      final t = _AckTransport();
      final live = StreamController<RxPacket>.broadcast();
      final p = RadioBacklogPuller(
        write: (f) async => writes.add(f),
        pushes: pushes.stream,
        live: live.stream,
        uplink: MeshSonarRadioUplink(transport: () => t, clock: DateTime.now),
        publicKeyHex: _key,
        radioName: () => 'Radio',
        iata: () => 'cmh',
        sign: () => (_) async => Uint8List(64),
        clock: DateTime.now,
        replyTimeout: const Duration(milliseconds: 30),
      );
      p.start();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      live.add(RxPacket(at: DateTime.now(), raw: Uint8List.fromList([1]), snrDb: 1, rssiDbm: -80));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(writes.map((w) => w[0]).toSet(), {0xE0});
      expect(p.status.shareMode, isNull);
      expect(t.sent, isEmpty);
      await p.dispose();
      await live.close();
      await pushes.close();
    });
  });

  group('hand-off v3 (every record names its region)', () {
    int nowTs() => DateTime.now().millisecondsSinceEpoch ~/ 1000;
    String topic(String code) => 'meshcore/$code/${_key.toUpperCase()}/packets';

    test('backlog and live records go to the region they were heard in, not the phone\'s', () async {
      final radio = _Radio([_rec(1, nowTs() - 7200, region: 'DAY'), _rec(2, nowTs() - 7100, region: 'YYZ'), _rec(3, nowTs() - 60, region: 'CMH')], protocol: 3);
      final (p, t, live) = await make(radio);
      p.start();
      await until(() => radio.records.isEmpty);
      expect(t.sent.map((s) => s.$1), [topic('DAY'), topic('YYZ'), topic('CMH')]);
      expect(p.status.journal, isTrue);
      radio.hear(_rec(4, nowTs(), region: 'IND'));
      await until(() => radio.records.isEmpty);
      expect(t.sent.last.$1, topic('IND'));
      expect(radio.acks.expand((x) => x).last, (4, 4));
      await p.dispose();
      await live.close();
    });

    test('the phone has no region: the records are still filed', () async {
      final radio = _Radio([_rec(1, nowTs() - 60, region: 'YOW')], protocol: 3);
      final (p, t, live) = await make(radio, phoneRegion: null);
      p.start();
      await until(() => radio.records.isEmpty);
      expect(t.sent.single.$1, topic('YOW'));
      await p.dispose();
      await live.close();
    });

    test('a 2.4 radio answers version 2: filed under the phone\'s region, as before', () async {
      final radio = _Radio([_rec(1, nowTs() - 60)], protocol: 2);
      final (p, t, live) = await make(radio);
      p.start();
      await until(() => radio.records.isEmpty);
      expect(p.status.protocol, 2);
      expect(t.sent.single.$1, topic('CMH'));
      await p.dispose();
      await live.close();
    });
  });
}
