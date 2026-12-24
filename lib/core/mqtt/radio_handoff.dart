// MeshSonar radio "store and hand off", phone side. A MeshSonar radio (lib/radio/meshsonar_fw.dart) logs every packet it
// hears to flash; while it is connected over Bluetooth and the app is in front, [RadioBacklogPuller] pulls those records
// (lib/radio/radio_backlog.dart: BK_INFO, BK_GET, BK_REC, BK_DONE, BK_ACK) and publishes each one to MeshSonar's own
// broker AS THE RADIO: username v1_<radio key>, a radio-signed Ed25519 JWT (the private key never leaves the radio),
// topic meshcore/{IATA}/{RADIO KEY}/packets, the exact JSON the firmware writes (meshsonar-firmware src/net/MSPayload.cpp
// packetBody, with "backlog":true for a record older than 55 minutes). A record is acked back to the radio (BK_ACK) only
// after the broker's QoS 1 PUBACK, so nothing is lost when the phone or the network goes away mid-batch.
//   * Backlog publishes are throttled to the broker's 60 per minute.
//   * Runs while the app is in front, and behind while a drive records (AppState.handoffRuns). Pauses otherwise (the
//     MeshSonar connection closes) and resumes when the app comes back.
//   * Hand-off protocol v2 (firmware 0.4+; BK_INFO carries version 2, BK_INFO_RESP answers 2 in byte 21): the radio keeps
//     EVERY packet in its backlog and also pushes it at once as LIVE_REC (0xEE). While in front the app publishes each
//     LIVE_REC at QoS 1 with the radio's own time, exactly as the BK_REC of the same seq would be, and BK_ACKs its seq after
//     the PUBACK. Behind, with no network or over the broker's rate, it does nothing: the record stays in the radio's
//     backlog and goes out later through BK_GET with the same timestamp. No duplicates: a seq published by one path is only
//     acked by the other, a seq being published is skipped, and the server's key (observer, obs_ts, hash, path) drops
//     a second copy that slips through. LOG_RX_DATA is never published in a v2 session.
//   * v3 (firmware after 2.4.0): v2, and each record carries the region it was heard in. The radio offers the packets of
//     every region, and each goes to its own region's topic whatever region the phone or the radio is in now.
//   * v1 (firmware 0.3 and older, no version byte in BK_INFO_RESP): while in front, packets the radio pushes live
//     (LOG_RX_DATA) are published the same way (QoS 0, not backlog) when the radio's share_mode says hand-off.
//   * Stock MeshCore radios never get here (the puller runs for MeshSonar radios only) and never answer 0xE0.
//   * GPS points (kind 1): the firmware publishes nothing for them (MSPayload.cpp has no GPS body), so the phone does
//     not either; they are acked so the radio's log drains.
// The radio's own node name is the JSON's "origin", as the firmware sends it to MeshSonar's broker (this connection
// only ever goes to mqtt.meshsonar.com, never to an outside MQTT feed). No phone position is used or sent.
// Pure Dart: no Flutter imports.
import 'package:flutter/foundation.dart' show debugPrint;
import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import '../../radio/radio_api.dart' show RxPacket;
import '../../radio/radio_backlog.dart';
import '../mqtt_contract.dart' show meshSonarBrokerHost;
import '../observer_engine.dart' show ObserverSigner;
import 'mqtt_jwt.dart';
import 'mqtt_payload.dart' show MqttTopics, mqttTimestamp;
import 'mqtt_transport.dart';

/// Records older than this go out with "backlog":true (MSUplink.cpp live_window_s = 3300).
const Duration radioLiveWindow = Duration(seconds: 3300);

/// MSPayload::jsonName: `"` and `\` escaped, control characters dropped, at most 67 characters out.
String radioJsonName(String s) {
  final b = StringBuffer();
  var n = 0;
  for (final r in s.runes) {
    if (n + 2 >= 70) break;
    if (r == 0x22 || r == 0x5c) {
      b.write(r'\');
      n++;
    }
    if (r >= 0x20) {
      b.writeCharCode(r);
      n++;
    }
  }
  return b.toString();
}

String _upperHex(List<int> bytes) {
  final b = StringBuffer();
  for (final x in bytes) {
    b.write(x.toRadixString(16).padLeft(2, '0'));
  }
  return b.toString().toUpperCase();
}

/// MSPayload::packetBody, byte for byte: origin = the radio's node name, origin_id = its key (uppercase hex), timestamp
/// with millisecond precision (`.mmm000+00:00`), SNR with two decimals from snr4/4, RSSI as an integer, raw in uppercase
/// hex, and `"backlog":true` last when [backlog].
String radioPacketBody({
  required String name,
  required String keyHex,
  required DateTime at,
  required int snr4,
  required int rssi,
  required List<int> raw,
  required bool backlog,
}) {
  final u = at.toUtc();
  final ms = DateTime.fromMillisecondsSinceEpoch(u.millisecondsSinceEpoch, isUtc: true);
  return '{"origin":"${radioJsonName(name)}","origin_id":"${keyHex.toUpperCase()}","timestamp":"${mqttTimestamp(ms)}",'
      '"type":"PACKET","direction":"rx","SNR":${(snr4 / 4.0).toStringAsFixed(2)},"RSSI":$rssi,"raw":"${_upperHex(raw)}"'
      '${backlog ? ',"backlog":true}' : '}'}';
}

/// One connection to MeshSonar's broker as the connected radio.
class MeshSonarRadioUplink {
  final MqttAckTransportFactory _newTransport;
  final DateTime Function() clock;
  final MqttTokenService _tokens;
  final Random _random;
  final int ttlSec;
  MeshSonarRadioUplink({MqttAckTransportFactory? transport, required this.clock, Random? random, this.ttlSec = 85800})
      : _newTransport = transport ?? MqttClientTransport.new,
        _random = random ?? Random.secure(),
        _tokens = MqttTokenService(clock: clock);

  MqttAckTransport? _t;
  Future<bool>? _connecting;
  String? _key;
  DateTime? _tokenEnds;

  bool get connected => _t != null;

  /// Connects as [publicKeyHex] (signed by [sign]) unless already up with a token that is not about to end.
  Future<bool> ensure({required String publicKeyHex, required ObserverSigner sign}) {
    final ends = _tokenEnds;
    if (_t != null && _key == publicKeyHex.toUpperCase() && ends != null && ends.difference(clock()) > mqttRefreshMargin(ttlSec)) {
      return Future.value(true);
    }
    return _connecting ??= _connect(publicKeyHex.toUpperCase(), sign).whenComplete(() => _connecting = null);
  }

  Future<bool> _connect(String pk, ObserverSigner sign) async {
    await close();
    MqttToken tok;
    debugPrint('HANDOFF token: signing');
    try {
      tok = await _tokens.token(publicKeyHex: pk, aud: meshSonarBrokerHost, ttlSec: ttlSec, sign: sign, fresh: _key != null)
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      debugPrint('HANDOFF token failed: $e');
      return false;
    }
    debugPrint('HANDOFF token ok, connecting');
    final r = _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
    final t = _newTransport();
    t.onDropped = () {
      if (identical(_t, t)) _t = null;
    };
    final res = await t.connect(MqttConnectRequest(
      host: meshSonarBrokerHost,
      port: 443,
      wsPath: '/mqtt',
      tls: true,
      clientId: 'ms${pk.substring(0, 8).toLowerCase()}ho$r',
      username: tok.username,
      password: tok.value,
      keepAliveSec: 60,
    ));
    debugPrint('HANDOFF broker connect ok=${res.ok}');
    if (!res.ok) {
      await t.disconnect();
      return false;
    }
    _t = t;
    _key = pk;
    _tokenEnds = tok.expiresAt;
    return true;
  }

  /// QoS 1; true on the broker's PUBACK.
  Future<bool> publishAcked(String topic, String body) async {
    final t = _t;
    if (t == null) return false;
    return t.publishAcked(topic, body);
  }

  /// QoS 0 (live, as the firmware sends live packets).
  bool publish(String topic, String body) => _t?.publish(topic, body) ?? false;

  Future<void> close() async {
    final t = _t;
    _t = null;
    if (t != null) await t.disconnect();
  }

  void forgetRadio() {
    _tokens.clear();
    _key = null;
    _tokenEnds = null;
  }
}

/// What the MeshSonar radio screen shows.
class RadioHandoffStatus {
  /// share_mode from BK_INFO_RESP; null until the radio answered (firmware without hand-off never does).
  final int? shareMode;

  /// Records the radio still holds (BK_INFO_RESP / BK_DONE).
  final int waiting;
  final DateTime? lastSentAt;
  final int sentThisLink;
  final BkWebInfo? web;

  /// Hand-off protocol version from BK_INFO_RESP (1 for firmware 0.3 and older, 2 for 0.4 to 2.4, 3 after); null until it answered.
  final int? protocol;
  const RadioHandoffStatus({this.shareMode, this.waiting = 0, this.lastSentAt, this.sentThisLink = 0, this.web, this.protocol});

  /// A v2 (journal + live records) session: LOG_RX is not published by the app.
  bool get journal => (protocol ?? 1) >= 2;

  bool get sharing => shareMode != null && BkShare.sharing(shareMode!);
  bool get handsOff => shareMode != null && BkShare.handsOff(shareMode!);
}

class RadioBacklogPuller {
  final Future<void> Function(Uint8List frame) write;

  /// [write] without a link log line per frame (the file transfer's FX_DATA frames); [write] when not given.
  final Future<void> Function(Uint8List frame)? writeQuiet;
  final Stream<Uint8List> pushes;
  final Stream<RxPacket> live;
  final MeshSonarRadioUplink uplink;
  final String publicKeyHex;
  final String Function() radioName;
  final String? Function() iata;
  final ObserverSigner? Function() sign;
  final DateTime Function() clock;
  final int ratePerMinute;
  final int batch;
  final Duration replyTimeout;
  final Duration batchTimeout;

  /// How often the radio is asked again while nothing is waiting (or after a failed round).
  final Duration idlePoll;
  final Duration retryPoll;

  /// v2: LIVE_REC seqs published are BK_ACKed together after this delay (or at once when [liveAckBatch] are waiting).
  final Duration liveAckDelay;
  final int liveAckBatch;

  RadioBacklogPuller({
    required this.write,
    this.writeQuiet,
    required this.pushes,
    required this.live,
    required this.uplink,
    required this.publicKeyHex,
    required this.radioName,
    required this.iata,
    required this.sign,
    required this.clock,
    this.ratePerMinute = 60,
    this.batch = 20,
    this.replyTimeout = const Duration(seconds: 8),
    this.batchTimeout = const Duration(seconds: 30),
    this.idlePoll = const Duration(minutes: 5),
    this.retryPoll = const Duration(seconds: 30),
    this.liveAckDelay = const Duration(milliseconds: 500),
    this.liveAckBatch = 32,
  });

  /// LIVE_RECs waiting to be published, at most this many (older ones stay in the radio's backlog).
  static const int liveQueueMax = 256;

  /// How many published seqs are remembered (so the other path only acks them).
  static const int publishedMemory = 4096;

  RadioHandoffStatus _status = const RadioHandoffStatus();
  RadioHandoffStatus get status => _status;
  final StreamController<RadioHandoffStatus> _changes = StreamController.broadcast();
  Stream<RadioHandoffStatus> get changes => _changes.stream;

  StreamSubscription<Uint8List>? _pushSub;
  StreamSubscription<RxPacket>? _liveSub;
  final BkReassembler _join = BkReassembler();
  final BkReassembler _liveJoin = BkReassembler();
  final ListQueue<BkRecord> _liveQ = ListQueue();
  bool _liveBusy = false;

  /// Seqs being published right now (by either path) and seqs the broker acked (newest [publishedMemory]).
  final Set<int> _inflight = {};
  final LinkedHashSet<int> _published = LinkedHashSet();
  final List<int> _ackDue = [];
  Timer? _ackTimer;
  List<BkRecord>? _batch;
  final List<(Completer<Object>, bool Function(Object))> _waiters = [];
  final ListQueue<DateTime> _window = ListQueue();
  Timer? _poll;
  bool _fg = true;
  int _paused = 0;
  bool _running = false;
  bool _disposed = false;
  int _gen = 0;

  void _set(RadioHandoffStatus s) {
    _status = s;
    if (!_changes.isClosed) _changes.add(s);
  }

  RadioHandoffStatus _with({int? shareMode, int? waiting, DateTime? lastSentAt, int? sent, BkWebInfo? web, int? protocol}) =>
      RadioHandoffStatus(
        shareMode: shareMode ?? _status.shareMode,
        waiting: waiting ?? _status.waiting,
        lastSentAt: lastSentAt ?? _status.lastSentAt,
        sentThisLink: sent ?? _status.sentThisLink,
        web: web ?? _status.web,
        protocol: protocol ?? _status.protocol,
      );

  void start() {
    _pushSub ??= pushes.listen(_onPush);
    _liveSub ??= live.listen(_onLive);
    _kick();
  }

  /// The hand-off may run (true: in front, or a drive records) or must pause (false); see AppState.handoffRuns.
  void setForeground(bool fg) {
    if (fg == _fg) return;
    _fg = fg;
    if (fg) {
      _kick();
    } else {
      _gen++;
      _poll?.cancel();
      _poll = null;
      _liveQ.clear(); // they stay in the radio's backlog
      _liveJoin.clear();
      unawaited(_flushAcks());
      unawaited(uplink.close());
    }
  }

  bool _alive(int g) => !_disposed && _fg && _paused == 0 && g == _gen;

  /// Paused while a file transfer (lib/core/msradio/radio_file_transfer.dart) uses the link: no BK_GET rounds; the round
  /// in flight stops at its next record (what was not acked is sent again later). Calls nest.
  bool get paused => _paused > 0;
  void setPaused(bool p) {
    if (p) {
      if (_paused++ == 0) {
        _gen++;
        _poll?.cancel();
        _poll = null;
        _liveQ.clear();
      }
    } else if (_paused > 0 && --_paused == 0) {
      _kick();
    }
  }

  void _kick() {
    if (_disposed || !_fg || _paused > 0 || _running) return;
    _poll?.cancel();
    _poll = null;
    final g = ++_gen;
    unawaited(_run(g));
  }

  void _schedule(Duration d) {
    if (_disposed || !_fg || _paused > 0) return;
    _poll?.cancel();
    _poll = Timer(d, () {
      _poll = null;
      _kick();
    });
  }

  void _onPush(Uint8List f) {
    if (f.isEmpty || !BkPush.isBacklog(f[0])) return;
    final m = decodeBkPush(f);
    if (m == null) return;
    switch (m) {
      case BkRecPart(live: true):
        final r = _liveJoin.add(m);
        if (r != null) _onLiveRec(r);
        return;
      case BkRecPart():
        final r = _join.add(m);
        if (r != null) _batch?.add(r);
        return;
      case BkInfo():
        _set(_with(shareMode: m.shareMode, waiting: m.pending, protocol: m.version));
      case BkWebInfo():
        _set(_with(web: m));
      case BkDone():
        _set(_with(waiting: m.remaining));
    }
    for (final w in List.of(_waiters)) {
      if (!w.$1.isCompleted && w.$2(m)) {
        _waiters.remove(w);
        w.$1.complete(m);
      }
    }
  }

  Future<T?> _ask<T extends Object>(Uint8List frame, Duration timeout) async {
    final c = Completer<Object>();
    c.future.ignore(); // an error after the wait is over (the radio went) has nobody left to hear it
    final w = (c, (Object o) => o is T);
    _waiters.add(w);
    try {
      await write(frame);
      final r = await c.future.timeout(timeout);
      return r as T;
    } catch (_) {
      return null;
    } finally {
      _waiters.remove(w);
    }
  }

  String? _radioIata; // from BK_INFO_RESP: the region an older radio's records are filed in. The phone's only when it names none.

  /// The topic for [r]: the region it was heard in, or without one (older radios) the radio's region, then the phone's.
  String? _topic([BkRecord? r]) {
    final code = (r?.region ?? _radioIata ?? iata())?.trim().toUpperCase();
    if (code == null || !MqttTopics.iataRe.hasMatch(code)) return null;
    return MqttTopics.packets(code, publicKeyHex);
  }

  Future<bool> _up() async {
    final s = sign();
    if (s == null) return false;
    return uplink.ensure(publicKeyHex: publicKeyHex, sign: s);
  }

  Future<void> _throttle(int g) async {
    while (_alive(g)) {
      final now = clock();
      while (_window.isNotEmpty && now.difference(_window.first) >= const Duration(minutes: 1)) {
        _window.removeFirst();
      }
      if (_window.length < ratePerMinute) return;
      var d = _window.first.add(const Duration(minutes: 1)).difference(now);
      if (d < const Duration(milliseconds: 10)) d = const Duration(milliseconds: 10);
      await Future<void>.delayed(d);
    }
  }

  Future<void> _run(int g) async {
    _running = true;
    var next = idlePoll;
    try {
      final info = await _ask<BkInfo>(encodeBkInfo(), replyTimeout);
      if (!_alive(g)) return;
      debugPrint('HANDOFF info ${info == null ? 'none' : 'mode=${info.shareMode} pending=${info.pending}'}');
      if (info == null) {   // busy (e.g. the contact sync right after connecting) or firmware without hand-off: ask again soon
        next = retryPoll;
        return;
      }
      if (!BkShare.handsOff(info.shareMode) || info.pending == 0) return;
      _radioIata = info.iata ?? _radioIata;
      // Version 3 records name their own region, so they need none from the phone or the radio.
      final canFile = info.version >= 3 || _topic() != null;
      debugPrint('HANDOFF region=$canFile sign=${sign() != null}');
      if (!canFile || !await _up()) {
        debugPrint('HANDOFF cannot publish (region or broker)');
        next = retryPoll;
        return;
      }
      var from = info.firstSeq;
      while (_alive(g)) {
        final recs = <BkRecord>[];
        _join.clear();
        _batch = recs;
        final done = await _ask<BkDone>(encodeBkGet(from, batch), batchTimeout);
        _batch = null;
        debugPrint('HANDOFF get from=$from -> ${done == null ? 'no DONE' : 'done last=${done.lastSeqSent} remaining=${done.remaining}'} recs=${recs.length}');
        if (done == null) {
          next = retryPoll;
          break;
        }
        final acked = <int>[];
        var failed = false;
        recs.sort((a, b) => a.seq.compareTo(b.seq));
        for (final r in recs) {
          if (!_alive(g)) {
            failed = true;
            break;
          }
          if (r.kind != BkKind.packet || _published.contains(r.seq)) {
            // GPS point: nothing to publish (the firmware publishes none). Already published as a LIVE_REC: ack only.
            acked.add(r.seq);
            continue;
          }
          if (_inflight.contains(r.seq)) continue; // its LIVE_REC is being published now; that path acks it
          await _throttle(g);
          if (!_alive(g)) {
            failed = true;
            break;
          }
          if (_published.contains(r.seq)) {
            acked.add(r.seq);
            continue;
          }
          if (_inflight.contains(r.seq)) continue;
          if (!await _publishRecord(r)) {
            failed = true;
            break;
          }
          acked.add(r.seq);
        }
        if (acked.isNotEmpty) {
          try {
            for (final f in encodeBkAck(bkRanges(acked))) {
              await write(f);
            }
          } catch (_) {
            failed = true;
          }
        }
        if (failed) {
          next = retryPoll;
          break;
        }
        if (done.remaining == 0) break;
        if (done.lastSeqSent < from) {
          next = retryPoll; // nothing moved: ask again later instead of spinning
          break;
        }
        from = done.lastSeqSent + 1;
      }
    } finally {
      _running = false;
      _batch = null;
      // A pause or a trip behind ended this round: when that is over already, start again now (_kick was refused
      // while this round ran).
      _schedule(g == _gen ? next : Duration.zero);
    }
  }

  /// Publishes [r] at QoS 1 with the radio's time (the BK_REC body for this seq); true on the broker's PUBACK.
  Future<bool> _publishRecord(BkRecord r) async {
    final topic = _topic(r);
    if (topic == null) return false;
    final now = clock();
    final body = radioPacketBody(
      name: radioName(),
      keyHex: publicKeyHex,
      at: r.at,
      snr4: r.snr4,
      rssi: r.rssi,
      raw: r.raw,
      backlog: now.difference(r.at) > radioLiveWindow,
    );
    _window.addLast(now);
    _inflight.add(r.seq);
    final bool ok;
    try {
      ok = await uplink.publishAcked(topic, body);
    } finally {
      _inflight.remove(r.seq);
    }
    if (!ok) return false;
    _published.remove(r.seq);
    _published.add(r.seq);
    while (_published.length > publishedMemory) {
      _published.remove(_published.first);
    }
    _set(_with(lastSentAt: clock(), sent: _status.sentThisLink + 1));
    return true;
  }

  bool get _liveOk => !_disposed && _fg && _paused == 0 && _status.handsOff;

  /// v2: one LIVE_REC, whole. Published (then acked) in order by [_drainLive]; anything not published stays in the
  /// radio's backlog.
  void _onLiveRec(BkRecord r) {
    if (!_liveOk) return;
    if (r.kind != BkKind.packet || _published.contains(r.seq)) {
      _queueAck(r.seq);
      return;
    }
    if (_inflight.contains(r.seq) || _liveQ.any((x) => x.seq == r.seq)) return;
    _liveQ.addLast(r);
    while (_liveQ.length > liveQueueMax) {
      _liveQ.removeFirst();
    }
    unawaited(_drainLive());
  }

  bool _roomInWindow() {
    final now = clock();
    while (_window.isNotEmpty && now.difference(_window.first) >= const Duration(minutes: 1)) {
      _window.removeFirst();
    }
    return _window.length < ratePerMinute;
  }

  Future<void> _drainLive() async {
    if (_liveBusy) return;
    _liveBusy = true;
    try {
      while (_liveQ.isNotEmpty && _liveOk) {
        if (_topic(_liveQ.first) == null || !await _up()) {
          _liveQ.clear(); // no region or no broker: the backlog round takes them later
          break;
        }
        if (_liveQ.isEmpty || !_liveOk) break;
        final r = _liveQ.removeFirst();
        if (_published.contains(r.seq)) {
          _queueAck(r.seq);
          continue;
        }
        if (_inflight.contains(r.seq)) continue;
        if (!_roomInWindow()) continue; // over the broker's rate: it stays in the backlog
        if (!await _publishRecord(r)) {
          _liveQ.clear();
          break;
        }
        _queueAck(r.seq);
      }
    } finally {
      _liveBusy = false;
    }
  }

  void _queueAck(int seq) {
    _ackDue.add(seq);
    if (_ackDue.length >= liveAckBatch) {
      unawaited(_flushAcks());
      return;
    }
    _ackTimer ??= Timer(liveAckDelay, () {
      _ackTimer = null;
      unawaited(_flushAcks());
    });
  }

  /// Sends the queued LIVE_REC acks. A lost ack only means the record comes back through BK_GET: acked without a second
  /// publish while this link remembers the seq, else published again with the same timestamp and dropped by the server.
  Future<void> _flushAcks() async {
    _ackTimer?.cancel();
    _ackTimer = null;
    if (_ackDue.isEmpty) return;
    final ranges = bkRanges(_ackDue);
    _ackDue.clear();
    try {
      for (final f in encodeBkAck(ranges)) {
        await write(f);
      }
    } catch (_) {}
  }

  void _onLive(RxPacket rx) {
    // v2 sessions publish LIVE_REC instead (the radio journals every packet); LOG_RX only for v1 radios.
    if (_disposed || !_fg || !_status.handsOff || _status.journal) return;
    final topic = _topic();
    if (topic == null) return;
    final body = radioPacketBody(
      name: radioName(),
      keyHex: publicKeyHex,
      at: rx.at,
      snr4: ((rx.snrDb ?? 0) * 4).round(),
      rssi: (rx.rssiDbm ?? 0).round(),
      raw: rx.raw,
      backlog: false,
    );
    if (uplink.publish(topic, body)) {
      _set(_with(lastSentAt: clock(), sent: _status.sentThisLink + 1));
      return;
    }
    // Not connected yet: connect, then send this one (anything heard meanwhile waits in the radio's log).
    unawaited(_up().then((ok) {
      if (ok && _fg && !_disposed && uplink.publish(topic, body)) _set(_with(lastSentAt: clock(), sent: _status.sentThisLink + 1));
    }));
  }

  /// WEB_OPEN for [minutes]; the radio's WEB_INFO answer, or null when it did not answer.
  Future<BkWebInfo?> openWeb({int minutes = 10}) => _ask<BkWebInfo>(encodeWebOpen(minutes), replyTimeout);

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _gen++;
    _poll?.cancel();
    _liveQ.clear();
    // Acks for what was published: best effort (a lost ack only brings the record back through BK_GET; the server's key
    // drops the second copy).
    await _flushAcks().timeout(const Duration(seconds: 2), onTimeout: () {});
    await _pushSub?.cancel();
    await _liveSub?.cancel();
    for (final w in _waiters) {
      if (!w.$1.isCompleted) w.$1.completeError(StateError('disposed'));
    }
    _waiters.clear();
    await uplink.close();
    await _changes.close();
  }
}
