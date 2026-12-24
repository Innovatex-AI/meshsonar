// The radio's own chat history over the companion link (MeshSonar Firmware 2.4.0+ only). The normal message sync
// (message_sync.dart) hands over messages the app has not taken yet and nothing else; the history adds the time each
// message reached the radio, messages another app took, messages typed on the radio, and read marks both ways.
// The wire format is meshsonar-firmware docs/message-history.md; all fields little-endian.
//
// [RadioHistorySync] runs once per link, after the first normal sync has finished:
//   * MSG_GET from the saved place, one page at a time, until the radio says nothing is left;
//   * MSG_CHANGED (a new or changed record) reads again from that record, after a short wait that joins several;
//   * a page with a lost frame is asked for again, in smaller pages; a page with no answer is tried again later;
//   * nothing is sent while the normal sync runs or a direct message waits for its confirmation ([quiet]);
//   * MSG_READ after a chat is read on the phone, and at connect for chats read while disconnected.
//   * once everything is read, the messages the radio does not have are given to it (MSG_PUT, firmware 2.4.3+).
// The place is saved by [RadioHistoryBook] with the records themselves, so a dropped link goes on where it stopped.
// Pure Dart: no Flutter imports.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'meshsonar_fw.dart';

abstract final class HistCmd {
  static const int get = 0xF0;
  static const int read = 0xF1;

  /// A message of the phone for the radio (firmware 2.4.3+), and what to do with the ones sent so far.
  static const int put = 0xF2;
  static const int putCtl = 0xF3;
}

abstract final class HistPutOp {
  static const int begin = 0;
  static const int check = 1;
  static const int merge = 2;
}

abstract final class HistPush {
  static const int rec = 0xF8;
  static const int done = 0xF9;
  static const int changed = 0xFA;
  static const int putAck = 0xFB;
  static bool isHistory(int code) => code >= rec && code <= putAck;
}

/// The first MeshSonar Firmware version with the history commands.
const (int, int, int) historyMinFw = (2, 4, 0);

/// The first version that takes messages from the phone.
const (int, int, int) historyPutMinFw = (2, 4, 3);

/// True when the radio on this link serves its chat history.
bool servesHistory(MeshSonarFw? fw) => _atLeast(fw, historyMinFw);

/// True when the radio on this link also takes the messages it does not have.
bool takesHistory(MeshSonarFw? fw) => _atLeast(fw, historyPutMinFw);

bool _atLeast(MeshSonarFw? fw, (int, int, int) min) {
  if (fw == null) return false;
  final (a, b, c) = fw.msVersionParts;
  final (x, y, z) = min;
  if (a != x) return a > x;
  if (b != y) return b > y;
  return c >= z;
}

enum HistKind {
  dmIn(0),
  dmOut(1),
  channelIn(2),
  channelOut(3),
  roomIn(4);

  final int code;
  const HistKind(this.code);
  static HistKind? of(int code) => values.where((k) => k.code == code).firstOrNull;
  bool get outgoing => this == dmOut || this == channelOut;
  bool get channel => this == channelIn || this == channelOut;
}

abstract final class HistStatus {
  static const int sending = 0;
  static const int sentFlood = 1;
  static const int sentDirect = 2;
  static const int delivered = 3;
  static const int failed = 4;
  static const int heard = 5;
}

abstract final class HistFlag {
  static const int deleted = 0x01;
  static const int viaApp = 0x02;
  static const int read = 0x04;
  static const int clockUnsure = 0x08;
}

const int histRecHeader = 27;
const int histPartMax = 143;

/// MSG_GET: records with id >= [fromId], oldest first, at most [max].
Uint8List encodeHistGet(int fromId, {int max = 0}) {
  final b = ByteData(6)
    ..setUint8(0, HistCmd.get)
    ..setUint32(1, fromId & 0xffffffff, Endian.little)
    ..setUint8(5, max.clamp(0, 255));
  return b.buffer.asUint8List();
}

/// MSG_READ: the chat [key] (6 bytes) was read up to record [upToId].
Uint8List encodeHistRead({required bool channel, required List<int> key, required int upToId}) {
  if (key.length != 6) throw ArgumentError('the chat key is 6 bytes');
  final b = ByteData(12)
    ..setUint8(0, HistCmd.read)
    ..setUint8(1, channel ? 1 : 0)
    ..setUint32(8, upToId & 0xffffffff, Endian.little);
  final out = b.buffer.asUint8List();
  out.setRange(2, 8, key);
  return out;
}

/// One message in the radio's history.
class HistRecord {
  final int id;
  final HistKind kind;
  final int status;
  final int flags;
  final double snr;

  /// Null = direct or unknown.
  final int? hops;

  /// 6 bytes: contact key prefix, or channel slot + 5 bytes of the channel key's hash. All zero = unknown.
  final Uint8List key;

  /// The radio's clock when the message arrived or was sent, unix seconds.
  final int ts;

  /// The timestamp in the packet; 0 = unknown.
  final int senderTs;

  /// May be cut to 23 bytes by the radio.
  final String senderName;
  final String text;
  const HistRecord({
    required this.id,
    required this.kind,
    this.status = 0,
    this.flags = 0,
    this.snr = 0,
    this.hops,
    required this.key,
    required this.ts,
    this.senderTs = 0,
    this.senderName = '',
    required this.text,
  });

  bool get deleted => flags & HistFlag.deleted != 0;
  bool get viaApp => flags & HistFlag.viaApp != 0;
  bool get read => flags & HistFlag.read != 0;
  bool get clockUnsure => flags & HistFlag.clockUnsure != 0;
  bool get keyKnown => key.any((b) => b != 0);
  String get keyHex => key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Channel records: the first 5 bytes of the channel key's hash, as hex.
  String get channelTag => keyHex.substring(2);
  int get channelSlot => key[0];
}

/// One MSG_REC frame: a record, or one part of a long one.
class HistRecPart {
  final int id, kind, status, flags, snr4, hops, ts, senderTs, part, parts, total;
  final Uint8List key;
  final Uint8List bytes;
  const HistRecPart({
    required this.id,
    required this.kind,
    required this.status,
    required this.flags,
    required this.snr4,
    required this.hops,
    required this.key,
    required this.ts,
    required this.senderTs,
    required this.part,
    required this.parts,
    required this.total,
    required this.bytes,
  });
}

HistRecPart? decodeHistRec(Uint8List f, {int code = HistPush.rec}) {
  if (f.length < histRecHeader || f[0] != code) return null;
  final b = ByteData.sublistView(f);
  final parts = f[25];
  if (parts == 0 || f[24] >= parts) return null;
  return HistRecPart(
    id: b.getUint32(1, Endian.little),
    kind: f[5],
    status: f[6],
    flags: f[7],
    snr4: b.getInt8(8),
    hops: f[9],
    key: Uint8List.fromList(f.sublist(10, 16)),
    ts: b.getUint32(16, Endian.little),
    senderTs: b.getUint32(20, Endian.little),
    part: f[24],
    parts: parts,
    total: f[26],
    bytes: Uint8List.fromList(f.sublist(histRecHeader)),
  );
}

class HistDone {
  /// The last record of this answer; 0 = none.
  final int lastId;
  final int newestId, oldestId, storeId;
  final bool more;

  /// Records in this answer; null from a radio that does not say.
  final int? sent;
  const HistDone({required this.lastId, required this.newestId, required this.oldestId, required this.storeId, required this.more, this.sent});
}

HistDone? decodeHistDone(Uint8List f) {
  if (f.length < 18 || f[0] != HistPush.done) return null;
  final b = ByteData.sublistView(f);
  return HistDone(
    lastId: b.getUint32(1, Endian.little),
    newestId: b.getUint32(5, Endian.little),
    oldestId: b.getUint32(9, Endian.little),
    storeId: b.getUint32(13, Endian.little),
    more: f[17] != 0,
    sent: f.length > 18 ? f[18] : null,
  );
}

/// MSG_CHANGED: (lowest changed id, newest id).
(int, int)? decodeHistChanged(Uint8List f) {
  if (f.length < 9 || f[0] != HistPush.changed) return null;
  final b = ByteData.sublistView(f);
  return (b.getUint32(1, Endian.little), b.getUint32(5, Endian.little));
}

/// What the radio answers to MSG_PUT_CTL.
class HistPutAck {
  final int op;

  /// False: not possible right now, ask again later.
  final bool ok;

  /// Whole records held for the merge, and how many of them were really added (op merge).
  final int staged, added;

  /// How many messages the radio keeps.
  final int room;
  final int storeId, newestId;
  const HistPutAck({required this.op, required this.ok, this.staged = 0, this.added = 0, this.room = 0, required this.storeId, this.newestId = 0});
}

HistPutAck? decodeHistPutAck(Uint8List f) {
  if (f.length < 17 || f[0] != HistPush.putAck) return null;
  final b = ByteData.sublistView(f);
  return HistPutAck(
    op: f[1],
    ok: f[2] != 0,
    staged: b.getUint16(3, Endian.little),
    added: b.getUint16(5, Endian.little),
    room: b.getUint16(7, Endian.little),
    storeId: b.getUint32(9, Endian.little),
    newestId: b.getUint32(13, Endian.little),
  );
}

Uint8List encodeHistPutAck(HistPutAck a) {
  final f = Uint8List(17);
  ByteData.sublistView(f)
    ..setUint8(0, HistPush.putAck)
    ..setUint8(1, a.op)
    ..setUint8(2, a.ok ? 1 : 0)
    ..setUint16(3, a.staged, Endian.little)
    ..setUint16(5, a.added, Endian.little)
    ..setUint16(7, a.room, Endian.little)
    ..setUint32(9, a.storeId, Endian.little)
    ..setUint32(13, a.newestId, Endian.little);
  return f;
}

Uint8List encodeHistPutCtl(int op) => Uint8List.fromList([HistCmd.putCtl, op]);

/// The longest text the radio keeps whole.
const int histTextMax = 163;

/// [r] as MSG_PUT frames; the record has no id yet. The name is cut on a character to what the radio keeps.
List<Uint8List> encodeHistPut(HistRecord r) {
  var name = r.senderName;
  while (utf8.encode(name).length > 23) {
    name = String.fromCharCodes(name.runes.take(name.runes.length - 1));
  }
  return encodeHistRec(
      HistRecord(
          id: 0, kind: r.kind, status: r.status, flags: r.flags, snr: r.snr, hops: r.hops, key: r.key, ts: r.ts, senderTs: r.senderTs, senderName: name, text: r.text),
      code: HistCmd.put);
}

/// [r] as MSG_REC frames (the radio's side: the simulated radio and tests), or as MSG_PUT with that [code].
List<Uint8List> encodeHistRec(HistRecord r, {int code = HistPush.rec}) {
  final name = utf8.encode(r.senderName);
  final payload = Uint8List.fromList([name.length, ...name, ...utf8.encode(r.text)]);
  final parts = payload.isEmpty ? 1 : (payload.length + histPartMax - 1) ~/ histPartMax;
  return [
    for (var i = 0; i < parts; i++)
      () {
        final chunk = payload.sublist(i * histPartMax, ((i + 1) * histPartMax).clamp(0, payload.length));
        final f = Uint8List(histRecHeader + chunk.length);
        ByteData.sublistView(f)
          ..setUint8(0, code)
          ..setUint32(1, r.id, Endian.little)
          ..setUint8(5, r.kind.code)
          ..setUint8(6, r.status)
          ..setUint8(7, r.flags)
          ..setInt8(8, (r.snr * 4).round().clamp(-128, 127))
          ..setUint8(9, r.hops ?? 0xFF)
          ..setUint32(16, r.ts, Endian.little)
          ..setUint32(20, r.senderTs, Endian.little)
          ..setUint8(24, i)
          ..setUint8(25, parts)
          ..setUint8(26, payload.length);
        f.setRange(10, 16, r.key);
        f.setRange(histRecHeader, f.length, chunk);
        return f;
      }()
  ];
}

Uint8List encodeHistDone(HistDone d) {
  final f = Uint8List(d.sent == null ? 18 : 19);
  ByteData.sublistView(f)
    ..setUint8(0, HistPush.done)
    ..setUint32(1, d.lastId, Endian.little)
    ..setUint32(5, d.newestId, Endian.little)
    ..setUint32(9, d.oldestId, Endian.little)
    ..setUint32(13, d.storeId, Endian.little)
    ..setUint8(17, d.more ? 1 : 0);
  if (d.sent != null) f[18] = d.sent!;
  return f;
}

Uint8List encodeHistChanged(int id, int newestId) {
  final f = Uint8List(9);
  ByteData.sublistView(f)
    ..setUint8(0, HistPush.changed)
    ..setUint32(1, id, Endian.little)
    ..setUint32(5, newestId, Endian.little);
  return f;
}

/// Collects the MSG_REC frames of one page and joins the parts.
class HistPageReader {
  final int fromId;
  HistPageReader(this.fromId);
  final Map<int, Map<int, HistRecPart>> _parts = {};

  void add(HistRecPart p) {
    if (p.id < fromId) return; // left over from an earlier, abandoned page
    (_parts[p.id] ??= {})[p.part] = p;
  }

  /// Records of which every part is here, oldest first. A kind this app does not know is dropped but still counted by
  /// [arrived].
  List<HistRecord> records() {
    final out = <HistRecord>[];
    for (final id in _parts.keys.toList()..sort()) {
      final r = _join(_parts[id]!);
      if (r != null) out.add(r);
    }
    return out;
  }

  static bool _whole(Map<int, HistRecPart> m) => m.length == m.values.first.parts;

  int get arrived => _parts.values.where(_whole).length;

  /// Nothing of the page that ended with [d] is missing, as far as can be told.
  bool complete(HistDone d) => _parts.values.every(_whole) && (d.sent == null || arrived >= d.sent!) && (d.lastId == 0 || _parts.containsKey(d.lastId));

  static HistRecord? _join(Map<int, HistRecPart> m) {
    if (!_whole(m)) return null;
    final h = m.values.first;
    final kind = HistKind.of(h.kind);
    if (kind == null) return null;
    final b = BytesBuilder();
    for (var i = 0; i < h.parts; i++) {
      b.add(m[i]!.bytes);
    }
    final all = b.takeBytes();
    if (all.length != h.total || all.isEmpty || all[0] + 1 > all.length) return null;
    final n = all[0];
    return HistRecord(
      id: h.id,
      kind: kind,
      status: h.status,
      flags: h.flags,
      snr: h.snr4 / 4,
      hops: h.hops == 0xFF ? null : h.hops,
      key: h.key,
      ts: h.ts,
      senderTs: h.senderTs,
      senderName: utf8.decode(all.sublist(1, 1 + n), allowMalformed: true).replaceAll('\uFFFD', ''),
      text: utf8.decode(all.sublist(1 + n), allowMalformed: true),
    );
  }
}

/// Where the records go and where the place in the radio's history is kept (the chat store).
abstract interface class RadioHistoryBook {
  /// The history file the saved place belongs to; null = this radio was never read.
  int? get storeId;

  /// The last record applied; 0 = none.
  int get lastId;

  /// The first record to ask for: after the last one applied, or an older one that has to be read again.
  Future<int> place();

  /// The answer to a request for the record [lastId]. False: the radio's history is not the one the place belongs to, although its
  /// number says so (its memory was put back to an earlier copy).
  bool sameHistory(List<HistRecord> records, HistDone d);

  /// The radio's history file is a new one: its ids started again.
  void newStore(int storeId);

  /// Saves [records] and the place [lastId] together. False when the chat store is closed.
  Future<bool> apply(List<HistRecord> records, {required int lastId});

  /// The whole history up to now has been read once.
  void caughtUp();

  /// Read marks the radio does not have yet.
  Future<List<HistReadMark>> readMarks();

  /// The messages the radio does not have, oldest first. Asked for after the whole history was read.
  Future<HistOffer> offer();
}

/// Messages for the radio; [taken] is called with its answer once it has them.
class HistOffer {
  final List<HistRecord> records;
  final void Function(HistPutAck ack) taken;
  const HistOffer(this.records, this.taken);
}

/// One MSG_READ to send; [onSent] is called once it went out.
class HistReadMark {
  final Uint8List frame;
  final void Function() onSent;
  const HistReadMark(this.frame, this.onSent);
}

class RadioHistorySync {
  final Future<void> Function(Uint8List frame) send;
  final bool Function() connected;

  /// True when the link has nothing more urgent to do (no message sync running, no direct message waiting to be confirmed).
  final bool Function() quiet;
  final RadioHistoryBook book;
  final void Function(String line)? log;

  /// The radio takes messages (MSG_PUT).
  final bool takes;

  /// Records asked for at a time.
  final int pageSize;
  final Duration pageTimeout;

  /// Wait after MSG_CHANGED or a chat read on the phone, so several become one request and the normal sync goes first.
  final Duration settle;
  final Duration quietCheck;

  /// Wait before trying again after the radio did not answer.
  final Duration retryAfter;

  /// A link that never gets quiet does not hold the history back for longer than this.
  final Duration quietAtMost;

  RadioHistorySync({
    required Stream<Uint8List> pushes,
    required this.send,
    required this.connected,
    required this.quiet,
    required this.book,
    this.log,
    this.takes = false,
    this.pageSize = 8,
    this.pageTimeout = const Duration(seconds: 6),
    this.settle = const Duration(milliseconds: 1200),
    this.quietCheck = const Duration(milliseconds: 250),
    this.retryAfter = const Duration(seconds: 30),
    this.quietAtMost = const Duration(seconds: 60),
  }) {
    _sub = pushes.listen(_onPush, onError: (Object _) {});
  }

  StreamSubscription<Uint8List>? _sub;
  bool _started = false;
  bool _disposed = false;
  bool _running = false;
  int? _want;
  bool _readsDue = false;
  Timer? _timer;
  HistPageReader? _page;
  Completer<HistDone>? _done;
  Completer<HistPutAck>? _ack;
  bool _verified = false;
  bool _offerDue = false;
  int _offerTries = 0;

  /// Messages the radio took from this phone on this link.
  int given = 0;

  /// Records applied on this link, for tests and the log.
  int applied = 0;

  /// The history has been read to its end at least once on this link.
  bool synced = false;
  bool get running => _running;

  bool get _live => !_disposed && connected();

  /// Starts reading. Call once the link's first normal message sync has finished.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _offerDue = takes;
    _again = true;
    _arm(Duration.zero);
  }

  /// The channels were read (again): records that waited for one are read now.
  void channelsRead() {
    if (_disposed || !_started) return;
    _offerDue = takes;
    _offerTries = 0;
    _again = true;
    _arm(Duration.zero);
  }

  /// Read from the book's own place.
  bool _again = false;

  /// A chat was read on the phone: tell the radio.
  void readOnPhone() {
    if (_disposed) return;
    _readsDue = true;
    if (synced) _arm(settle);
  }

  void _ask(int id, Duration after) {
    final w = _want;
    _want = w == null || id < w ? id : w;
    _arm(after);
  }

  void _arm(Duration after) {
    if (_disposed || _running) return; // a running loop looks again before it ends
    _timer?.cancel();
    _timer = Timer(after, () => unawaited(_go()));
  }

  void _onPush(Uint8List f) {
    if (f.isEmpty || !HistPush.isHistory(f[0])) return;
    switch (f[0]) {
      case HistPush.rec:
        final p = decodeHistRec(f);
        if (p != null) _page?.add(p);
      case HistPush.done:
        final d = decodeHistDone(f);
        final c = _done;
        if (d != null && c != null && !c.isCompleted) c.complete(d);
      case HistPush.changed:
        final c = decodeHistChanged(f);
        if (c != null && _started) _ask(c.$1, settle);
      case HistPush.putAck:
        final a = decodeHistPutAck(f);
        final c = _ack;
        if (a != null && c != null && !c.isCompleted) c.complete(a);
    }
  }

  Future<void> _go() async {
    if (_running) return;
    _running = true;
    var ok = true;
    try {
      while (_live && ok && (_want != null || _again || (synced && (_readsDue || _offerDue)))) {
        if (_want != null || _again) ok = await _pull();
        if (ok && _live) await _sendReads();
        if (ok && _live && _want == null && !_again && _offerDue) ok = await _give();
      }
    } catch (e) {
      ok = false;
      if (_live) log?.call('history: ${e.runtimeType}');
    } finally {
      _running = false;
    }
    if (!ok && _live) {
      if (_want == null && !(synced && _offerDue)) _again = true;
      _arm(retryAfter);
    }
  }

  Future<bool> _whenQuiet() async {
    var waited = Duration.zero;
    while (_live && !quiet() && waited < quietAtMost) {
      await Future<void>.delayed(quietCheck);
      waited += quietCheck;
    }
    return _live;
  }

  /// Reads from [_want] to the newest record. False when the radio stopped answering; the place is then kept.
  Future<bool> _pull() async {
    if (!_verified) {
      _again = true;
      if (book.lastId > 0) {
        final r = await _readPage(book.lastId, max: 1);
        if (r == null) return false;
        final other = r.$2.storeId != book.storeId;
        if (other || !book.sameHistory(r.$1, r.$2)) {
          log?.call(other ? 'history: the radio started a new history, reading all of it' : 'history: the place kept here does not fit the radio, reading all of it');
          book.newStore(r.$2.storeId);
        }
      }
      _verified = true;
    }
    var from = _want ?? await book.place();
    if (_again) from = math.min(from, await book.place());
    _want = null;
    _again = false;
    final before = applied;
    while (true) {
      final r = await _readPage(from);
      if (r == null) {
        final w = _want;
        _want = w == null || from < w ? from : w;
        return false;
      }
      final (records, d) = r;
      if (d.storeId != book.storeId) {
        book.newStore(d.storeId);
        if (from > 1) {
          log?.call('history: the radio started a new history, reading all of it');
          from = 0;
          continue;
        }
      }
      if (!await book.apply(records, lastId: d.lastId)) return false;
      applied += records.length;
      if (!d.more || d.lastId < from) break;
      from = d.lastId + 1;
    }
    book.caughtUp();
    if (!synced || applied != before) log?.call('history: ${applied - before} records read, up to date');
    synced = true;
    _readsDue = true;
    return true;
  }

  /// One page. Asked for again when a frame was lost, each time smaller; a single record that never arrives whole is
  /// stepped over. Null when the radio does not answer.
  Future<(List<HistRecord>, HistDone)?> _readPage(int from, {int? max}) async {
    final sizes = [max ?? pageSize, max ?? pageSize, max ?? 3, 1, 1, 1];
    for (var i = 0; i < sizes.length; i++) {
      if (!await _whenQuiet()) return null;
      final page = _page = HistPageReader(from);
      final done = _done = Completer<HistDone>();
      done.future.ignore();
      try {
        await send(encodeHistGet(from, max: sizes[i]));
        final d = await done.future.timeout(pageTimeout);
        if (page.complete(d) || i == sizes.length - 1) return (page.records(), d);
        log?.call('history: a frame was lost, asking again');
      } on TimeoutException {
        log?.call('history: no answer');
      } finally {
        _page = null;
        _done = null;
      }
    }
    return null;
  }

  // ------------------------------------------------------------------ the phone's messages for the radio

  /// Messages sent before the radio is asked how many arrived. Its Bluetooth queue holds 11 full frames.
  static const int _putBatch = 8;

  Future<HistPutAck?> _ctl(int op) async {
    final c = _ack = Completer<HistPutAck>();
    c.future.ignore();
    try {
      await send(encodeHistPutCtl(op));
      final a = await c.future.timeout(pageTimeout);
      return a.op == op ? a : null;
    } on TimeoutException {
      return null;
    } finally {
      _ack = null;
    }
  }

  /// Gives the radio the messages it does not have. False: try again later.
  Future<bool> _give() async {
    final o = await book.offer();
    if (o.records.isEmpty) {
      _offerDue = false;
      return true;
    }
    if (++_offerTries > 4) {
      log?.call('history: the radio did not take ${o.records.length} messages, tried again on the next connect');
      _offerDue = false;
      return true;
    }
    if (!await _whenQuiet()) return false;
    if ((await _ctl(HistPutOp.begin))?.ok != true) return false;
    final batch = _offerTries == 1 ? _putBatch : 2; // frames were lost: slower
    var sent = 0;
    while (sent < o.records.length) {
      if (!await _whenQuiet()) return false;
      final to = sent + batch < o.records.length ? sent + batch : o.records.length;
      var frames = 0;
      for (; sent < to && frames < batch; sent++) {
        for (final f in encodeHistPut(o.records[sent])) {
          await send(f);
          frames++;
        }
      }
      final a = await _ctl(HistPutOp.check);
      if (a == null || !a.ok || a.staged != sent) {
        log?.call('history: the radio has ${a?.staged ?? 'no answer for'} of $sent messages, trying again');
        return false;
      }
    }
    if (_want != null) return true; // something changed on the radio meanwhile: read it first, then start over
    final a = await _ctl(HistPutOp.merge);
    if (a == null || !a.ok) return false;
    _offerDue = false;
    given += a.added;
    o.taken(a);
    log?.call('history: gave the radio ${o.records.length} messages, ${a.added} were new to it');
    if (a.added > 0) _again = true; // every record has a new number now
    return true;
  }

  Future<void> _sendReads() async {
    if (!_readsDue || !synced) return;
    _readsDue = false;
    for (final m in await book.readMarks()) {
      if (!await _whenQuiet()) return;
      await send(m.frame);
      m.onSent();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_sub?.cancel());
    final c = _done;
    if (c != null && !c.isCompleted) c.completeError(StateError('link closed'));
    final a = _ack;
    if (a != null && !a.isCompleted) a.completeError(StateError('link closed'));
  }
}
