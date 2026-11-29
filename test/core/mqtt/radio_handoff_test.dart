import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/mqtt/mqtt_transport.dart';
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
  int shareMode;
  _Radio(this.records, {this.shareMode = BkShare.handoff});

  Future<void> write(Uint8List f) async {
    final d = ByteData.sublistView(f);
    scheduleMicrotask(() {
      switch (f[0]) {
        case BkCmd.info:
          pushes.add(encodeBkInfoResp(BkInfo(
            pending: records.length,
            oldestTs: records.isEmpty ? 0 : records.first.ts,
            firstSeq: records.isEmpty ? 0 : records.first.seq,
            lastSeq: records.isEmpty ? 0 : records.last.seq,
            shareMode: shareMode,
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

BkRecord _rec(int seq, int ts, {int kind = BkKind.packet}) => BkRecord(
    seq: seq, ts: ts, ms: 250, latE6: 40100000, lonE6: -82900000, snr4: -21, rssi: -101, kind: kind,
    raw: Uint8List.fromList([for (var i = 0; i < 90; i++) (seq + i) & 0xff]));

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

  Future<(RadioBacklogPuller, _AckTransport, StreamController<RxPacket>)> make(_Radio radio, {DateTime Function()? clock}) async {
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
      iata: () => 'cmh',
      sign: () => (_) async => Uint8List(64),
      clock: c,
      ratePerMinute: 1000,
      batch: 3,
      replyTimeout: const Duration(seconds: 2),
      batchTimeout: const Duration(seconds: 2),
    );
    return (p, t, live);
  }

  Future<void> until(bool Function() cond) async {
    for (var i = 0; i < 400 && !cond(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(cond(), isTrue);
  }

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
}
