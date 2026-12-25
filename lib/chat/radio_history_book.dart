// Puts the radio's own chat history (lib/radio/radio_history.dart, MeshSonar Firmware 2.4.0+) into the chat store. One per
// link; ChatService makes it. Pure Dart, no network. Rules:
//  * A record already in the store (same chat, sender time and text) is that message, never a second one.
//  * A message that waited on the radio, or reached the phone more than a minute after the radio had it, moves to the time
//    the radio received it, when the radio's clock can be trusted. Your own messages sent from this phone never move.
//  * A message the phone never got (another app took it, it was lost on the way) is added, unread unless it was read on the
//    radio. Messages deleted on the phone stay deleted: a record is only ever added the first time it is seen.
//  * A message typed on the radio is added as your own. The radio sends and retries it: it never enters the outbox.
//  * The first time a radio's history is read (a new phone, a reinstall), nothing alerts and only the last day can be unread.
//  * The place in the history and the messages are saved in one transaction, with a fingerprint of the last record: when the
//    radio's memory was put back to an earlier copy its record numbers fit no more, and the whole history is read again.
//  * A channel message whose channel is not known here yet is read again once the channel is.
//  * The newest messages here that the radio does not have are given to it, each one once (firmware 2.4.3+).
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../radio/radio_history.dart';
import 'channel_text_tap.dart';
import 'db/message_repository.dart';
import 'events.dart';
import 'message_time.dart';
import 'models.dart';
import 'outbox.dart';
import 'store.dart';

/// What the book needs from ChatService.
class HistoryHooks {
  final int Function() nowMs;
  final String Function() newId;
  final String? Function() selfName;
  final void Function(ChatEvent e) emit;
  final bool Function(String convKey, ChatMessage m) shouldNotify;

  /// True when a tap keeps this channel text out of chat (asked with [ChannelTextEvent.history] set).
  final bool Function(ChannelTextEvent e) keptOutOfChat;
  final Outbox? outbox;
  const HistoryHooks({
    required this.nowMs,
    required this.newId,
    required this.selfName,
    required this.emit,
    required this.shouldNotify,
    required this.keptOutOfChat,
    required this.outbox,
  });
}

/// The first 5 bytes of the hash the radio puts on a channel's records: SHA-256 over the 32-byte key as MeshCore holds it.
String historyChannelTag(List<int> secret16) {
  final key = Uint8List(32)..setRange(0, 16, secret16);
  return toHex(sha256.convert(key).bytes.sublist(0, 5));
}

class ChatHistoryBook implements RadioHistoryBook {
  static const String settingPrefix = 'radio_history:';
  static const int _day = 86400000;

  /// When all chats were erased on this phone, unix ms: older messages of a radio are not added.
  static const String wipedSetting = 'history_wiped_ms';

  /// A message that reached the phone this much later than the radio had it moves to the radio's time.
  static const int _lateMs = 60000;

  final ChatStore store;
  final String radioId;
  final HistoryHooks hooks;

  /// How far the radio's clock was ahead of the phone's when the link opened, seconds. Its times are corrected by it.
  final int radioClockAheadSecs;

  int? _store;
  int _high = 0;

  /// What the record [_high] says; empty when nothing was read yet.
  String _mark = '';
  static const String _noMark = '?'; // it did not arrive whole
  bool _first = true;

  /// Channel records passed over because the channel is not known here: channel tag, first record.
  final Map<String, int> _missed = {};

  /// The tags of [_missed] being read again now.
  final Set<String> _again = {};

  /// Per conversation: messages up to this row were offered to the radio, which has them or did not want them.
  final Map<String, int> _offered = {};

  /// The number the radio's history got when it took messages from this phone.
  int? _ownStore;
  final Set<int> _pending = {};
  final Map<String, int> _readSent = {};

  /// Read marks already sent on this link, so one the radio does not take is not sent for ever.
  final Map<String, int> _sentNow = {};
  final Map<String, String> _tagOf = {};
  late final int _wipedMs = int.tryParse(store.db.setting(wipedSetting) ?? '') ?? 0;

  int _lastSec = 0, _lastMs = 0, _lastId = 0;
  int? _lastFiled;

  ChatHistoryBook(this.store, this.radioId, this.hooks, {this.radioClockAheadSecs = 0}) {
    final raw = store.db.setting('$settingPrefix$radioId');
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _offered.addAll((j['offered'] as Map? ?? const {}).cast<String, int>());
      _ownStore = j['own'] as int?;
      // A place saved by an app before 1.0.26 (138) has no fingerprint, and may have passed records over: read all again.
      // Unless there is not one message here: then the person erased them, and they stay away.
      _mark = j['mark'] as String? ?? '';
      if (_mark.isEmpty && _msgs.newestOf(radioId, 1).isEmpty) _mark = _noMark;
      if (_mark.isEmpty) return;
      _store = j['store'] as int?;
      _high = j['high'] as int;
      _missed.addAll((j['missed'] as Map? ?? const {}).cast<String, int>());
      _first = j['first'] as bool;
      _pending.addAll((j['pending'] as List).cast<int>());
      _readSent.addAll((j['read'] as Map).cast<String, int>());
    } catch (_) {
      _store = null; // unreadable: read the history again, messages already here are recognised
      _high = 0;
      _mark = '';
      _missed.clear();
      _offered.clear();
      _first = true;
      _pending.clear();
      _readSent.clear();
    }
  }

  MessageRepository get _msgs => store.messages;

  void _save() => store.db.putSetting('$settingPrefix$radioId',
      jsonEncode({
        'store': _store, 'high': _high, 'mark': _mark, 'first': _first, 'pending': _pending.toList()..sort(), 'read': _readSent, //
        'missed': _missed, 'offered': _offered, 'own': _ownStore,
      }));

  static String _markOf(HistRecord r) => '${r.kind.code}/${r.keyHex}/${r.senderTs}/${sha256.convert(utf8.encode(r.text)).toString().substring(0, 12)}';

  @override
  int? get storeId => _store;

  @override
  int get lastId => _store == null ? 0 : _high;

  @override
  Future<int> place() async {
    if (lastId == 0) return 0;
    final known = _missed.isEmpty ? const <String, Channel>{} : await _channelsByTag();
    _again
      ..clear()
      ..addAll(_missed.keys.where(known.containsKey));
    return [_high + 1, ..._pending, for (final t in _again) _missed[t]!].reduce((a, b) => b < a ? b : a);
  }

  @override
  bool sameHistory(List<HistRecord> records, HistDone d) {
    if (d.newestId < _high) return false;
    if (_mark == _noMark || d.oldestId > _high) return true; // so long ago that the radio no longer has it
    final r = records.firstOrNull;
    return r != null && r.id == _high && _markOf(r) == _mark;
  }

  @override
  void newStore(int storeId) {
    if (store.db.isClosed) return;
    store.db.transaction(() {
      _store = storeId;
      _high = 0;
      _mark = _noMark;
      _first = true;
      _pending.clear();
      _readSent.clear();
      _sentNow.clear();
      _missed.clear();
      _again.clear();
      if (storeId != _ownStore) _offered.clear(); // not ours: the radio may have lost everything
      _msgs.forgetHistoryIds(radioId);
      _save();
    });
  }

  @override
  void caughtUp() {
    if (store.db.isClosed || (!_first && _again.isEmpty)) return;
    _first = false;
    _again
      ..forEach(_missed.remove)
      ..clear();
    _save();
  }

  Future<Map<String, Channel>> _channelsByTag() async {
    final out = <String, Channel>{};
    for (final c in store.channels.list(radioId)) {
      final cacheKey = '${c.secretRef}/${c.hashByte}';
      var tag = _tagOf[cacheKey];
      if (tag == null) {
        final s = await store.channels.secretOf(c);
        if (s == null || s.length != 16) continue;
        tag = _tagOf[cacheKey] = historyChannelTag(s);
      }
      final had = out[tag];
      if (had == null || had.slot == null) out[tag] = c;
    }
    return out;
  }

  // what one page changed
  final Set<String> _touched = {};
  final Set<String> _reload = {};
  final List<ChatEvent> _events = [];

  @override
  Future<bool> apply(List<HistRecord> records, {required int lastId}) async {
    final byTag = records.any((r) => r.kind.channel) ? await _channelsByTag() : const <String, Channel>{};
    if (store.db.isClosed) return false;
    _touched.clear();
    _reload.clear();
    _events.clear();
    store.db.transaction(() {
      for (final r in records) {
        _apply(r, byTag);
      }
      if (lastId > _high) {
        _high = lastId;
        _mark = _noMark;
      }
      final top = records.where((r) => r.id == _high).firstOrNull;
      if (top != null) _mark = _markOf(top);
      for (final c in _touched) {
        _msgs.rebuildConversation(c);
      }
      _save();
    });
    final events = [
      ..._events,
      for (final c in _reload) ChatEvent.reloaded(c),
      for (final c in _touched.difference(_reload)) ChatEvent.conversation(c),
    ];
    events.forEach(hooks.emit);
    return true;
  }

  void _apply(HistRecord r, Map<String, Channel> byTag) {
    if (r.id <= _lastId) {
      _lastSec = 0;
      _lastFiled = null;
    }
    _lastId = r.id;
    final at = _radioMs(r);
    if (!r.keyKnown || r.text.isEmpty) return;
    if (r.kind.channel) {
      final ch = byTag[r.channelTag];
      if (ch == null) {
        final had = _missed[r.channelTag];
        if (!r.deleted && (had == null || r.id < had)) _missed[r.channelTag] = r.id;
        return;
      }
      if (ch.isSystem) return;
      r.kind.outgoing ? _outgoing(r, at, ch.convKey, ConvKind.channel, ch) : _incoming(r, at, ch.convKey, ConvKind.channel, ch, null);
      return;
    }
    final prefix = r.keyHex;
    final contact = store.contacts.byPrefix(radioId, prefix);
    final room = r.kind == HistKind.roomIn || contact?.type == ContactType.room;
    final conv = room ? ConvKey.room(prefix) : ConvKey.dm(prefix);
    final kind = room ? ConvKind.room : ConvKind.dm;
    r.kind.outgoing ? _outgoing(r, at, conv, kind, null) : _incoming(r, at, conv, kind, null, contact);
  }

  /// Not read before, or passed over then for want of its channel.
  bool _new(HistRecord r) => r.ts * 1000 >= _wipedMs && (r.id > _high || (r.kind.channel && _again.contains(r.channelTag)));

  /// The radio's time for [r] in unix ms on the phone's clock; null when it cannot be trusted. Records of the same second
  /// stay in the radio's order.
  int? _radioMs(HistRecord r) {
    if (r.clockUnsure) return null;
    final now = hooks.nowMs();
    final secs = r.ts - radioClockAheadSecs;
    if (secs * 1000 > now + senderClockFutureTolerance.inMilliseconds || secs < 1577836800) return null; // before 2020
    final ms = secs == _lastSec ? _lastMs + 1 : secs * 1000;
    _lastSec = secs;
    _lastMs = ms;
    return ms < now ? ms : now;
  }

  /// Where a record without a trusted time goes: the sender's time when that makes sense, else right after the one before.
  int _guessMs(HistRecord r) {
    final now = hooks.nowMs();
    if (r.senderTs != 0) {
      final t = correctedSenderTime(r.senderTs, now);
      if (!t.adjusted && t.ms <= now) return t.ms;
    }
    return _lastFiled ?? now;
  }

  /// Moves [row] to the radio's time when the phone only knew when it was handed over.
  void _retime(ChatMessage row, int? at) {
    if (at == null) return;
    final move = switch (row.filed) {
      FiledTime.waited => true,
      FiledTime.radio => at ~/ 1000 != row.tsLocalMs ~/ 1000,
      FiledTime.phone => !row.isOutgoing && row.tsLocalMs - at > _lateMs,
    };
    if (!move) return;
    _msgs.setFiledTime(row.id, at, FiledTime.radio);
    _lastFiled = at;
    if (row.tsLocalMs == at) return;
    _touched.add(row.convKey);
    _reload.add(row.convKey);
  }

  // ------------------------------------------------------------------ received

  void _incoming(HistRecord r, int? at, String conv, ConvKind kind, Channel? ch, Contact? contact) {
    final now = hooks.nowMs();
    final row = _findIncoming(r, at, conv, kind);
    if (row != null) {
      _lastFiled = row.tsLocalMs;
      if (row.historyId == null) _msgs.setHistoryId(row.id, r.id);
      _retime(row, at);
      if (r.read) {
        if ((_readSent[conv] ?? 0) < r.id) _readSent[conv] = r.id;
        if (!row.read) {
          _msgs.setRead(row.id);
          _touched.add(conv);
        }
      } else if (row.read && r.id <= (_readSent[conv] ?? 0)) {
        _readSent[conv] = r.id - 1; // the mark did not reach the radio: send it again
      }
      return;
    }
    if (r.deleted || !_new(r)) return; // removed on the phone since
    var name = r.senderName;
    if (kind != ConvKind.dm && utf8.encode(name).length >= 20) name = _msgs.longerSenderName(conv, name) ?? name;
    final tsSender = r.senderTs != 0 ? r.senderTs : (at ?? now) ~/ 1000;
    if (ch != null && hooks.keptOutOfChat(_tapEvent(ch, name, r.text, tsSender, now))) return;
    final filed = at ?? _guessMs(r);
    final blocked = contact?.blocked ?? false;
    final old = now - filed > _day;
    final m = ChatMessage(
      id: hooks.newId(),
      radioId: radioId,
      convKind: kind,
      convKey: conv,
      direction: Direction.incoming,
      senderName: kind == ConvKind.dm ? (contact?.displayName ?? (name.isEmpty ? null : name)) : (name.isEmpty ? null : name),
      senderPrefix: ch == null ? r.keyHex : null,
      tsSender: tsSender,
      tsLocalMs: filed,
      text: r.text,
      snr: r.snr,
      pathLen: r.hops,
      state: MessageState.received,
      dedupeKey: dedupeKeyFor(conv, tsSender, ch != null && name.isNotEmpty ? '$name: ${r.text}' : r.text),
      read: r.read || blocked || (_first && old),
      historyId: r.id,
      filed: at == null ? FiledTime.waited : FiledTime.radio,
    );
    if (!_msgs.insertInbound(m)) return; // the person deleted it
    _lastFiled = filed;
    _touched.add(conv);
    if (r.read && (_readSent[conv] ?? 0) < r.id) _readSent[conv] = r.id;
    // Read on the radio within the minute it came in: most likely a chat left open on its screen, so the phone still alerts.
    final justNow = !blocked && now - filed < 60000;
    if (_first || old || (m.read && !justNow)) {
      _reload.add(conv);
    } else {
      _events.add(ChatEvent.added(m, notify: hooks.shouldNotify(conv, m), backlog: true));
    }
  }

  ChatMessage? _findIncoming(HistRecord r, int? at, String conv, ConvKind kind) {
    final known = _msgs.byHistoryId(radioId, r.id);
    if (known != null && !known.isOutgoing) return known;
    final same = r.senderTs != 0
        ? _msgs.sameContent(radioId, conv, Direction.incoming, r.senderTs, r.text)
        : (at == null ? const <ChatMessage>[] : _msgs.sameTextNear(radioId, conv, Direction.incoming, r.text, at, 10 * 60000));
    final ok = [for (final m in same) if (kind != ConvKind.channel || sameSender(m.senderName, r.senderName)) m];
    return ok.where((m) => m.historyId == null).firstOrNull ?? ok.firstOrNull;
  }

  /// The radio may have cut the name, so the start is enough.
  static bool sameSender(String? full, String cut) => full == null || full == cut || (utf8.encode(cut).length >= 20 && full.startsWith(cut));

  ChannelTextEvent _tapEvent(Channel ch, String? name, String body, int ts, int now) => ChannelTextEvent(
        radioId: radioId,
        channelId: ch.id ?? -1,
        channelSlot: ch.slot ?? -1,
        channelKind: ch.kind,
        convKey: ch.convKey,
        senderName: name == null || name.isEmpty ? null : name,
        body: body,
        senderTs: ts,
        snr: null,
        pathLen: null,
        rssi: null,
        receivedMs: now,
        backlog: true,
        history: true,
      );

  // ------------------------------------------------------------------ sent

  void _outgoing(HistRecord r, int? at, String conv, ConvKind kind, Channel? ch) {
    final now = hooks.nowMs();
    var row = _findOutgoing(r, at, conv);
    if (row != null) {
      _lastFiled = row.tsLocalMs;
      if (row.historyId == null) _msgs.setHistoryId(row.id, r.id);
      _retime(row, at);
      _status(row, r, kind, now);
      row = _msgs.get(row.id);
    } else if (!r.deleted && _new(r)) {
      final self = hooks.selfName() ?? r.senderName;
      if (ch != null && hooks.keptOutOfChat(_tapEvent(ch, self, r.text, r.senderTs, now))) return;
      final filed = at ?? _guessMs(r);
      final tsSender = r.senderTs != 0 ? r.senderTs : filed ~/ 1000;
      final s = _stateOf(r, kind, filed, now);
      final m = ChatMessage(
        id: hooks.newId(),
        radioId: radioId,
        convKind: kind,
        convKey: conv,
        direction: Direction.outgoing,
        senderName: self.isEmpty ? null : self,
        tsSender: tsSender,
        tsLocalMs: filed,
        text: r.text,
        route: s.route,
        state: s.state,
        attempt: 1,
        failReason: s.reason,
        dedupeKey: dedupeKeyFor(conv, tsSender, r.text),
        read: true,
        historyId: r.id,
        filed: at == null ? FiledTime.waited : FiledTime.radio,
        onRadio: !r.viaApp,
        repeatsHeard: _heardBy(r, kind),
      );
      if (!_msgs.insertInbound(m)) return;
      _lastFiled = filed;
      _touched.add(conv);
      _reload.add(conv);
      row = m;
    }
    // A direct message still on its way: read its record again next time.
    final waits = kind != ConvKind.channel &&
        row != null &&
        row.state != MessageState.acked &&
        (r.status < HistStatus.delivered) &&
        now - row.tsLocalMs < (r.viaApp ? 3600000 : _day);
    waits ? _pending.add(r.id) : _pending.remove(r.id);
  }

  ChatMessage? _findOutgoing(HistRecord r, int? at, String conv) {
    final known = _msgs.byHistoryId(radioId, r.id);
    if (known != null && known.isOutgoing) return known;
    if (r.senderTs != 0) {
      final same = _msgs.sameContent(radioId, conv, Direction.outgoing, r.senderTs, r.text);
      if (same.isNotEmpty) return same.where((m) => m.historyId == null).firstOrNull ?? same.first;
      if (!r.viaApp) return null;
      final tried = _msgs.byTryTimestamp(radioId, conv, r.senderTs, r.text);
      if (tried != null) return tried;
    }
    // Sent by this phone, but the radio's answer to the send was lost and the app sent it once more with a new time.
    return r.viaApp && at != null ? _msgs.sameTextNear(radioId, conv, Direction.outgoing, r.text, at, 2 * 60000).firstOrNull : null;
  }

  static ({MessageState state, Route? route, FailReason? reason}) _stateOf(HistRecord r, ConvKind kind, int filedMs, int now) {
    final route = r.status == HistStatus.sentFlood ? Route.flood : (r.status == HistStatus.sentDirect ? Route.direct : null);
    if (kind == ConvKind.channel) {
      return switch (r.status) {
        HistStatus.failed => (state: MessageState.failed, route: null, reason: FailReason.radioRejected),
        HistStatus.heard => (state: MessageState.heard, route: Route.flood, reason: null),
        _ => (state: MessageState.sent, route: Route.flood, reason: null),
      };
    }
    if (r.status == HistStatus.delivered) return (state: MessageState.acked, route: null, reason: null);
    // Nobody is trying any more: another app gave up on it, or the radio never finished.
    final over = now - filedMs > (r.viaApp ? 600000 : _day);
    if (r.status == HistStatus.failed || over) return (state: MessageState.failed, route: null, reason: FailReason.noAck);
    return (state: MessageState.sent, route: route, reason: null);
  }

  /// How many repeaters the radio heard send a channel message on. Firmware 2.4.3 and older only says that one did.
  static int _heardBy(HistRecord r, ConvKind kind) =>
      kind != ConvKind.channel || r.status != HistStatus.heard ? 0 : ((r.hops ?? 0) > 0 ? r.hops! : 1);

  void _status(ChatMessage row, HistRecord r, ConvKind kind, int now) {
    final heardBy = _heardBy(r, kind);
    if (heardBy > row.repeatsHeard) {
      _msgs.update(row.id, repeatsHeard: heardBy);
      _events.add(ChatEvent.updated(row.convKey, row.id));
    }
    if (row.state == MessageState.acked) return;
    if (row.filed == FiledTime.phone) {
      // Sent from this phone: the outbox knows more, except a confirmation that came while the phone was away.
      if (kind != ConvKind.channel && r.status == HistStatus.delivered) hooks.outbox?.deliveredOnRadio(row.id);
      return;
    }
    final s = _stateOf(r, kind, row.tsLocalMs, now);
    if (s.state == row.state) return;
    if (row.state == MessageState.heard && s.state == MessageState.sent) return;
    _msgs.update(row.id, state: s.state, route: s.route, failReason: s.reason, clearFailReason: s.reason == null);
    final c = s.state == MessageState.acked ? store.contacts.byPrefix(radioId, ConvKey.body(row.convKey)) : null;
    if (c != null && store.contacts.markConfirmed(radioId, c.publicKey, now)) _events.add(const ChatEvent.contacts());
    _events.add(ChatEvent.updated(row.convKey, row.id));
  }

  // ------------------------------------------------------------------ read marks

  @override
  Future<List<HistReadMark>> readMarks() async {
    if (store.db.isClosed) return const [];
    final out = <HistReadMark>[];
    for (final e in _msgs.historyReadUpTo(radioId).entries) {
      if (e.value <= (_readSent[e.key] ?? 0)) continue;
      final stamp = '${e.key}/${e.value}';
      if ((_sentNow[stamp] ?? 0) >= 2) continue;
      final key = await _keyFor(e.key);
      if (key == null) continue;
      final channel = ConvKey.kindOf(e.key) == ConvKind.channel;
      out.add(HistReadMark(encodeHistRead(channel: channel, key: key, upToId: e.value), () {
        if (store.db.isClosed) return;
        _sentNow[stamp] = (_sentNow[stamp] ?? 0) + 1;
        _readSent[e.key] = e.value;
        _save();
      }));
    }
    return out;
  }

  // ------------------------------------------------------------------ messages for the radio

  /// As many as a radio keeps.
  static const int offerMax = 300;

  @override
  Future<HistOffer> offer() async {
    if (store.db.isClosed) return HistOffer(const [], (_) {});
    final top = _msgs.lastSeq();
    final keys = <String, Uint8List?>{};
    final out = <HistRecord>[];
    for (final m in _msgs.newestOf(radioId, offerMax).reversed) {
      if (m.historyId != null || m.seq <= (_offered[m.convKey] ?? 0)) continue;
      final status = _statusFor(m);
      final text = utf8.encode(m.text);
      if (status == null || m.txtType != 0 || text.isEmpty || text.length > histTextMax || m.tsLocalMs <= 0) continue;
      if (!keys.containsKey(m.convKey)) {
        final k = await _offerKey(m.convKey);
        if (store.db.isClosed) return HistOffer(const [], (_) {});
        keys[m.convKey] = k == null ? null : Uint8List.fromList(k);
      }
      final key = keys[m.convKey];
      if (key == null) continue;
      out.add(HistRecord(
        id: 0,
        kind: switch (m.convKind) {
          ConvKind.channel => m.isOutgoing ? HistKind.channelOut : HistKind.channelIn,
          ConvKind.room => m.isOutgoing ? HistKind.dmOut : HistKind.roomIn,
          _ => m.isOutgoing ? HistKind.dmOut : HistKind.dmIn,
        },
        status: status,
        flags: (m.isOutgoing ? HistFlag.viaApp : 0) | (m.isOutgoing || m.read ? HistFlag.read : 0),
        snr: m.snr ?? 0,
        hops: m.pathLen,
        key: key,
        ts: m.tsLocalMs ~/ 1000 + radioClockAheadSecs,
        senderTs: m.tsSender,
        senderName: m.isOutgoing ? '' : m.senderName ?? '',
        text: m.text,
      ));
    }
    return HistOffer(out, (ack) {
      if (store.db.isClosed) return;
      for (final e in keys.entries) {
        if (e.value != null) _offered[e.key] = top;
      }
      if (ack.added > 0) _ownStore = ack.storeId;
      _save();
    });
  }

  /// Null: still on its way, or never went out.
  static int? _statusFor(ChatMessage m) => switch (m.state) {
        MessageState.received => 0,
        MessageState.acked => HistStatus.delivered,
        MessageState.heard => HistStatus.heard,
        MessageState.sent when m.convKind == ConvKind.channel => HistStatus.sentFlood,
        MessageState.failed when m.failReason == FailReason.noAck => HistStatus.failed,
        _ => null,
      };

  /// Null: not for the radio. A wardrive channel, or somebody who is not in the contacts (the radio could not name them).
  Future<List<int>?> _offerKey(String conv) async {
    if (ConvKey.kindOf(conv) != ConvKind.channel && store.contacts.byPrefix(radioId, ConvKey.body(conv)) == null) return null;
    if (ConvKey.kindOf(conv) == ConvKind.channel && (store.channels.getById(int.parse(ConvKey.body(conv)))?.isSystem ?? true)) return null;
    return _keyFor(conv);
  }

  Future<List<int>?> _keyFor(String conv) async {
    if (ConvKey.kindOf(conv) != ConvKind.channel) return fromHex(ConvKey.body(conv));
    final c = store.channels.getById(int.parse(ConvKey.body(conv)));
    final slot = c?.slot;
    if (c == null || slot == null) return null;
    final s = await store.channels.secretOf(c);
    return s == null ? null : [slot, ...fromHex(historyChannelTag(s))];
  }
}
