// ChatService: the one object the UI talks to for everything chat. Pure Dart.
//
// Rules it keeps:
//  * Persist first, then notify. An event is emitted only after the row is committed.
//  * Idempotent: the same inbound frame twice (a reconnect re-syncs) changes nothing the second time.
//  * Chat never leaves the phone: nothing in here touches the network.
//  * The wardrive channel (ChannelKind.system) is never chat: its traffic is stored read, counted, capped, and announced only as
//    ChatEventKind.systemChanged.
//  * Registered [ChannelTextTap]s see every inbound channel text before it is stored; one that consumes it takes it out of
//    chat entirely (MeshTrack positions). With no tap registered nothing changes.
import 'blocked_senders.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../radio/tx_arbiter.dart' show TrackTxGate;
import 'channel_secret.dart';
import 'channel_text_tap.dart';
import 'contact_manager.dart';
import 'db/message_repository.dart';
import 'db/outbox_repository.dart' show DeliveryAttempt;
import 'delivery_settings.dart';
import 'message_log.dart';
import 'events.dart';
import 'mesh_links.dart';
import 'message_time.dart';
import 'models.dart';
import 'people.dart';
import 'outbox.dart';
import 'radio_bridge.dart';
import 'radio_history_book.dart';
import 'store.dart';

/// A new message was refused because the radio is not connected (messaging plan r2 D5, as MeshCore One's send admission):
/// nothing is stored; the caller keeps the text.
class RadioNotConnectedForSend implements Exception {
  const RadioNotConnectedForSend();
  @override
  String toString() => 'the radio is not connected';
}

class MessageTooLong implements Exception {
  final int maxBytes;
  final int actualBytes;
  const MessageTooLong(this.maxBytes, this.actualBytes);
  @override
  String toString() => 'message is $actualBytes bytes, the limit is $maxBytes';
}

/// What importing a link produced.
sealed class LinkImportResult {
  const LinkImportResult();
}

class ChannelImported extends LinkImportResult {
  final Channel channel;
  final bool created;
  const ChannelImported(this.channel, this.created);
}

class ContactImported extends LinkImportResult {
  final Contact contact;
  final bool created;
  const ContactImported(this.contact, this.created);
}

/// A legacy advert-packet link: the radio layer must send it with CMD_IMPORT_CONTACT.
class AdvertToImport extends LinkImportResult {
  final AdvertLink advert;
  const AdvertToImport(this.advert);
}

class LinkRejected extends LinkImportResult {
  final LinkError error;
  const LinkRejected(this.error);
}

class ChatService {
  final ChatStore store;
  final int Function() nowMs;
  final String? Function() selfName;
  final String Function() newId;
  final OutboundMessageSink? sink;
  final InboundMessageSource? source;
  final RetryPolicy policy;
  final Random? _random;
  late final Outbox? _ob = sink == null
      ? null
      : Outbox(store: store, sink: sink!, nowMs: nowMs, policy: policy, random: _random, notify: _emit, settings: () => deliverySettings, log: log, beforeFirst: _introduce);

  /// The message log (defect M12): one line per command and reply code, per confirmation (code, matched or not) and per
  /// step of a message. Viewable ([MessageLog.recent], [MessageLog.forMessage]) and exportable ([exportMessageLog]).
  late final MessageLog log = MessageLog(store.db, nowMs: nowMs);

  late final DeliverySettingsStore _deliveryStore = DeliverySettingsStore(store.db);
  DeliverySettings? _delivery;

  /// How many tries a direct message gets: attempts on the path 1-4 (4), fall back to flood on/off (on), flood attempts
  /// 1-4 (4), as MeshCore One. Stored in the chat database. A message already on its way keeps the plan it started with.
  DeliverySettings get deliverySettings => _delivery ??= _deliveryStore.load();
  set deliverySettings(DeliverySettings v) {
    final c = DeliverySettings.clamped(directTries: v.directTries, floodTries: v.floodTries, floodFallback: v.floodFallback);
    _deliveryStore.save(c);
    _delivery = c;
    log.addChat('delivery settings: ${c.directTries} on the path, flood ${c.floodFallback ? c.floodTries : 'off'}');
  }

  /// How far the connected radio's clock is AHEAD of the phone, seconds (0 = it took the phone's time). The session adapter
  /// sets it on connect. A radio refuses to set its clock backwards, and a room server ignores a post that is not newer
  /// than the last thing the radio sent it, so room posts are stamped from the radio's clock when it is ahead (defect M11).
  int radioClockAheadSecs = 0;

  /// Longest direct message or room post: 150 bytes, as MeshCore One (ProtocolLimits.maxDirectMessageLength). It sits
  /// under the firmware's MAX_TEXT_LEN of 160 and under the 158 a fifth or later try can carry, so every DM gets all its
  /// tries.
  static const int maxDirectTextBytes = 150;

  /// The whole "name: text" of a channel message: 139 bytes, as MeshCore One (maxChannelMessageTotalLength): the last size
  /// that stays in 9 AES blocks, so a region and one hop still fit the radio's log frame.
  static const int maxChannelTotalBytes = 139;

  /// Longest radio name (firmware char[32] minus the terminator): used for the channel limit while the name is unknown.
  static const int maxRadioNameBytes = 31;
  static const int maxInboundChars = 2000;

  /// System (wardrive) channel traffic kept per channel.
  final int systemTrafficCap;

  /// The phone's contact book and its sync with the radio (M2). One per service; the UI reads and drives it from here.
  late final ContactManager contacts;

  final StreamController<ChatEvent> _events = StreamController<ChatEvent>.broadcast();
  StreamSubscription<InboundEvent>? _sub;
  Timer? _timer;
  /// Run the retry timer and start sends as soon as a message is queued. Tests turn this off and call [pump].
  final bool autoTimer;
  bool _started = false;
  bool _disposed = false;
  int _systemInserts = 0;

  /// Inbound hooks, asked in registration order before a channel text is stored ([addChannelTextTap]).
  final List<ChannelTextTap> _taps = [];

  /// One-line diagnostics sink (never given message text). Set by the app wiring; null = silent.
  void Function(String line)? diagLog;

  /// The transmit arbiter's MeshTrack door, for [sendChannelTextSilently]. Set by the app wiring; null = such sends fail.
  TrackTxGate? trackGate;

  ChatService({
    required this.store,
    this.source,
    this.sink,
    int Function()? nowMs,
    String? Function()? selfName,
    String Function()? newId,
    this.policy = const RetryPolicy(),
    Random? random,
    this.systemTrafficCap = 500,
    this.autoTimer = true,
    ContactManager? contactManager,
    bool Function()? deferContactSync,
  })  : nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch),
        selfName = selfName ?? (() => null),
        newId = newId ?? _randomId,
        // ignore: prefer_initializing_formals
        _random = random {
    contacts = contactManager ?? ContactManager(store: store, nowMs: this.nowMs, onChanged: () => _emit(const ChatEvent.contacts()), shouldDefer: deferContactSync);
    blockedSenders = BlockedSenders(store, alsoBlocked: people.isBlockedName);
    _taps.add(blockedSenders);
  }

  /// Nicknames, notes and blocks by key (lib/chat/people.dart).
  PeopleStore get people => contacts.people;

  /// Sends this radio's own advert across the network; true when it went out (or one just had). Set by the app wiring.
  Future<bool> Function()? sendOwnAdvert;

  /// How long a first message waits behind our advert, so it does not overtake it at the repeaters.
  static const Duration introHold = Duration(seconds: 6);
  static String _kIntroNote(String messageId) => 'chat.intro:$messageId';

  /// The first message to somebody added here: their radio needs our key to read it, and our advert carries it.
  Future<Duration?> _introduce(Contact to, ChatMessage m) async {
    final send = sendOwnAdvert;
    if (m.convKind != ConvKind.dm || send == null || !contacts.needsIntro(to.publicKey)) return null;
    contacts.introDone(to.publicKey);
    var ok = false;
    try {
      ok = await send();
    } catch (_) {}
    if (_disposed || store.db.isClosed) return null;
    store.db.putSetting(_kIntroNote(m.id), ok ? '1' : '0');
    log.addChat(ok ? 'our advert went out first' : 'our advert could not be sent first', messageId: m.id);
    _emit(ChatEvent.updated(m.convKey, m.id));
    return ok ? introHold : null;
  }

  /// Whether our advert went out ahead of message [id]: null = that was not needed.
  bool? introOf(String id) => switch (store.db.setting(_kIntroNote(id))) { '1' => true, '0' => false, _ => null };

  /// The name to show for the sender of a channel message ([PeopleStore.shownName]).
  String shownSender(String name) => people.shownName(name);

  /// Who wrote [m], as the person knows them: the nickname when there is one. Null for an own message or a nameless one.
  String? senderShown(ChatMessage m) {
    final name = m.senderName?.trim();
    if (m.isOutgoing) return null;
    if (m.convKind == ConvKind.dm) return store.contacts.byPrefix(m.radioId, ConvKey.body(m.convKey))?.displayName ?? name;
    if (name == null || name.isEmpty) return null;
    // A room names an author it only knows by key with the first four bytes of it.
    if (m.convKind == ConvKind.room && name.length == 8 && isHex(name)) return store.contacts.byPrefix(m.radioId, name)?.displayName ?? name;
    return shownSender(name);
  }

  /// [m] was written by somebody the person blocked.
  bool isHidden(ChatMessage m) {
    if (m.isOutgoing) return false;
    if (m.convKind == ConvKind.dm) return people.isBlocked(ConvKey.body(m.convKey));
    return blockedSenders.isBlocked(m.senderName);
  }

  /// Channel senders the person hid (lib/chat/blocked_senders.dart). First in the tap chain.
  late final BlockedSenders blockedSenders;

  static final Random _rng = Random.secure();
  static String _randomId() {
    final b = List<int>.generate(12, (_) => _rng.nextInt(256));
    return toHex(b);
  }

  Stream<ChatEvent> get events => _events.stream;

  void _emit(ChatEvent e) {
    if (_disposed || _events.isClosed) return;
    _events.add(e);
    if (e.kind == ChatEventKind.messageUpdated || e.kind == ChatEventKind.messageAdded) {
      _rearm();
      // A copy heard before its message existed (the radio logs a packet just before it hands the message over; our own
      // send is stamped after the radio answers) may match now.
      if (_heldCopies.isNotEmpty) _retryHeldCopies();
    }
  }

  // ------------------------------------------------------------------ lifecycle

  /// Subscribes to the radio, recovers the outbox after a restart and starts the retry timer.
  void start() {
    if (_started) return;
    _started = true;
    _ob?.recover();
    _sub = source?.events.listen(_onInbound, onError: (_) {});
    _rearm();
    _kick();
  }

  Future<void> dispose() async {
    _disposed = true;
    log.flush();
    contacts.dispose();
    _timer?.cancel();
    await _sub?.cancel();
    await _events.close();
  }

  /// The radio linked up (or came back): try everything that was waiting.
  void notifyRadioReady() {
    // Whatever waited for the radio (parked with a recheck timer, or backing off from a busy radio) goes now.
    if (!_disposed && !store.db.isClosed) store.outbox.releaseWaiting(nowMs());
    _kick();
  }

  /// Starts a pump without waiting for it. Off when [autoTimer] is false (tests drive [pump] by hand).
  void _kick() {
    if (autoTimer) unawaited(pump());
  }

  /// Runs every send that is due. The timer calls this; tests call it with a fake clock.
  Future<void> pump() async {
    final ob = _ob;
    if (ob == null || _disposed) return;
    try {
      await ob.tick();
    } catch (_) {
      if (!_disposed && !store.db.isClosed) rethrow;
    }
    _rearm();
  }

  void _rearm() {
    // The store can be closed under a running pump (a restore swaps it, a test tears it down): nothing to schedule then.
    if (!autoTimer || _disposed || store.db.isClosed) return;
    _timer?.cancel();
    final due = _ob?.nextDueMs;
    if (due == null) return;
    final wait = max(0, due - nowMs());
    _timer = Timer(Duration(milliseconds: wait), () => unawaited(pump()));
  }

  // ------------------------------------------------------------------ inbound

  void _onInbound(InboundEvent e) {
    if (_disposed) return;
    try {
      handleInbound(e);
    } catch (_) {
      // One bad frame must never kill the stream subscription.
    }
  }

  // ------------------------------------------------------------------ the radio's own history (MeshSonar Firmware 2.4.0+)

  /// Called when messages were read on this phone; the session adapter passes it on to the radio. Null without a radio that
  /// keeps read marks.
  void Function()? onReadOnPhone;

  /// Where the history of radio [radioId] goes (lib/radio/radio_history.dart). One per link.
  ChatHistoryBook historyBook(String radioId) => ChatHistoryBook(
        store,
        radioId,
        HistoryHooks(
          nowMs: nowMs,
          newId: newId,
          selfName: selfName,
          emit: _emit,
          shouldNotify: (conv, m) => _shouldNotify(conv, m, blocked: false),
          keptOutOfChat: _tapsKeepOut,
          outbox: _ob,
        ),
        radioClockAheadSecs: radioClockAheadSecs,
      );

  /// The message sync hands over a channel message the history already brought in. Its text can differ only in a sender name
  /// the radio's history had cut: the full name is kept.
  bool _fromHistoryAlready(String radioId, String convKey, int ts, String? name, String body) {
    if (name == null) return false;
    for (final m in store.messages.sameContent(radioId, convKey, Direction.incoming, ts, body)) {
      final cut = m.senderName;
      if (m.historyId == null || cut == null || cut == name || !ChatHistoryBook.sameSender(name, cut)) continue;
      store.messages.setSenderName(m.id, name);
      _emit(ChatEvent.updated(convKey, m.id));
      return true;
    }
    return false;
  }

  /// Applies one inbound event. Synchronous and idempotent; exposed for tests and for adapters that push directly.
  void handleInbound(InboundEvent e) {
    switch (e) {
      case InboundChannelText():
        _onChannelText(e);
      case InboundDirectText():
        _onDirectText(e);
      case InboundAck():
        _ob?.onAck(e.radioId, e.ackCode, tripMs: e.tripMs);
      case InboundRepeatHeard():
        _onRepeatHeard(e);
      case InboundAdvert():
        _onAdvert(e);
      case InboundPathUpdate():
        store.contacts.setPath(e.radioId, e.publicKey, e.path, e.pathLen);
      case InboundContactSnapshot():
        applyRadioContacts(e.radioId, e.contacts);
    }
  }

  static String _clamp(String s) => s.length > maxInboundChars ? s.substring(0, maxInboundChars) : s;

  /// "name: body" -> (name, body). Channel frames carry the sender only as this prefix.
  static (String?, String) splitSender(String raw) {
    final i = raw.indexOf(': ');
    if (i > 0 && i <= 40 && !raw.substring(0, i).contains('\n')) return (raw.substring(0, i), raw.substring(i + 2));
    return (null, raw);
  }

  Channel _channelForSlot(String radioId, int slot) {
    final existing = store.channels.bySlot(radioId, slot);
    if (existing != null) return existing;
    // A channel we have never been told about (set up outside the app). Keep its traffic; the user can rename it.
    final c = store.channels.db.transaction(() {
      store.db.raw.execute('INSERT OR IGNORE INTO channels(radio_id, slot, name, kind, sort_order) VALUES (?,?,?,?,?)',
          [radioId, slot, 'Channel $slot', ChannelKind.private.name, slot]);
      return store.channels.bySlot(radioId, slot)!;
    });
    _emit(const ChatEvent.channels());
    return c;
  }

  // ------------------------------------------------------------------ channel text taps

  /// Registers [tap] (after the ones already there). Registering the same tap twice has no effect.
  void addChannelTextTap(ChannelTextTap tap) {
    if (!_taps.any((t) => identical(t, tap))) _taps.add(tap);
  }

  /// Removes [tap]; true when it was registered.
  bool removeChannelTextTap(ChannelTextTap tap) {
    final i = _taps.indexWhere((t) => identical(t, tap));
    if (i < 0) return false;
    _taps.removeAt(i);
    return true;
  }

  /// True when a tap took the message out of chat. A throwing tap counts as pass (logged without the text).
  bool _tapConsumes(InboundChannelText e, Channel ch, String? name, String body, int now) {
    if (_taps.isEmpty) return false;
    final ev = ChannelTextEvent(
      radioId: e.radioId,
      channelId: ch.id ?? -1,
      channelSlot: e.channelSlot,
      channelKind: ch.kind,
      convKey: ch.convKey,
      senderName: name,
      body: body,
      senderTs: e.timestamp,
      snr: e.snr,
      pathLen: e.pathLen,
      rssi: e.rssi,
      receivedMs: now,
      backlog: ChannelTextEvent.looksBacklogged(e.timestamp, now),
    );
    return _tapsKeepOut(ev);
  }

  bool _tapsKeepOut(ChannelTextEvent ev) {
    for (final t in List.of(_taps)) {
      TapVerdict v;
      try {
        v = t.onChannelText(ev);
      } catch (err) {
        diagLog?.call('chat: channel text tap ${t.runtimeType} failed (${err.runtimeType}); message kept as chat');
        v = TapVerdict.pass;
      }
      if (v == TapVerdict.consume) return true;
    }
    return false;
  }

  void _onChannelText(InboundChannelText e) {
    final now = nowMs();
    final raw = _clamp(e.text);
    final ch = _channelForSlot(e.radioId, e.channelSlot);
    final convKey = ch.convKey;
    final (name, body) = splitSender(raw);
    if (_tapConsumes(e, ch, name, body, now)) return; // not chat: no row, no event, no unread, no backup, no search
    final system = ch.isSystem;
    if (_fromHistoryAlready(e.radioId, convKey, e.timestamp, name, body)) return;
    final waited = e.linkUpMs != null && e.backlog;
    final m = ChatMessage(
      id: newId(),
      radioId: e.radioId,
      convKind: ConvKind.channel,
      convKey: convKey,
      direction: Direction.incoming,
      senderName: name,
      tsSender: e.timestamp,
      tsLocalMs: _fileMs(e.radioId, e.timestamp, now, e.linkUpMs, backlog: e.backlog),
      filed: waited ? FiledTime.waited : FiledTime.phone,
      text: body,
      snr: e.snr,
      pathLen: e.pathLen,
      state: MessageState.received,
      dedupeKey: dedupeKeyFor(convKey, e.timestamp, raw),
      read: system,
      txtType: e.txtType,
      rssi: e.rssi,
      pathHashes: e.pathHashes,
      hashSize: e.hashSize,
      airMs: e.airMs,
    );
    if (!store.messages.insertInbound(m)) return; // replay, or one the person deleted
    if (system) {
      store.systemStats.heard(ch.id!, now);
      if (++_systemInserts % 32 == 0) store.messages.pruneToNewest(convKey, systemTrafficCap);
      _emit(ChatEvent.system(convKey));
      return;
    }
    _emit(ChatEvent.added(m, notify: _shouldNotify(convKey, m, blocked: false), backlog: waited));
  }

  void _onDirectText(InboundDirectText e) {
    if (e.txtType == 1) return; // CLI data: a repeater/room admin reply, owned by the claim/admin flows
    final now = nowMs();
    final raw = _clamp(e.text);
    final prefix = e.senderPrefix.toLowerCase();
    if (prefix.length != 12 || !isHex(prefix)) return;
    final contact = store.contacts.byPrefix(e.radioId, prefix);
    // Only a room server sends signed text (type 2): a room also before its contact has been read from the radio.
    final isRoom = contact?.type == ContactType.room || (contact == null && e.txtType == 2);
    final convKey = isRoom ? ConvKey.room(prefix) : ConvKey.dm(prefix);
    // Their own name, never the nickname: a reply mentions it, and the other side reads that.
    String? author = contact?.name;
    var authorBlocked = false;
    if (isRoom && e.signerPrefix != null) {
      final a = store.contacts.byPrefix(e.radioId, e.signerPrefix!);
      author = a?.name ?? e.signerPrefix;
      authorBlocked = a?.blocked ?? false;
    }
    final blocked = (contact?.blocked ?? false) || authorBlocked;
    if (contact != null) store.contacts.touchHeard(e.radioId, contact.publicKey, now);
    final waited = e.linkUpMs != null && e.backlog;
    final m = ChatMessage(
      id: newId(),
      radioId: e.radioId,
      convKind: isRoom ? ConvKind.room : ConvKind.dm,
      convKey: convKey,
      direction: Direction.incoming,
      senderName: author,
      senderPrefix: prefix,
      tsSender: e.timestamp,
      tsLocalMs: _fileMs(e.radioId, e.timestamp, now, e.linkUpMs, backlog: e.backlog, room: isRoom),
      filed: waited ? FiledTime.waited : FiledTime.phone,
      text: raw,
      snr: e.snr,
      pathLen: e.pathLen,
      state: MessageState.received,
      dedupeKey: dedupeKeyFor(convKey, e.timestamp, raw),
      read: blocked,
      txtType: e.txtType,
      rssi: e.rssi,
      pathHashes: e.pathHashes,
      hashSize: e.hashSize,
      airMs: e.airMs,
    );
    if (!store.messages.insertInbound(m)) return; // replay, a sender retry of a DM we already have, or one the person deleted
    _emit(ChatEvent.added(m, notify: _shouldNotify(convKey, m, blocked: blocked), backlog: waited));
    // Build 77 (decision D2): a reply from them no longer marks our unconfirmed messages "Probably delivered". Only a
    // confirmation means delivered, and one that arrives late still does (Outbox.onAck).
  }

  /// The receive time a new incoming message is filed under (ts_local_ms: the thread order, the Chats list stamp, search).
  /// MeshCore keeps messages it received while no app was connected in its queue WITHOUT a receive time, in the order they
  /// arrived, and the app takes them off when it reconnects, maybe hours later. Filing them at the moment they were taken
  /// put a morning's messages in one lump at the reconnect time, below what you sent meanwhile (Andy, 2026-12-20). So:
  ///  * a message that waited ([backlog]: the first sync of the link opened at [linkUpMs] handed it over) is filed under its
  ///    sender time, as MeshCore One does (SyncCoordinator.correctTimestampIfNeeded);
  ///  * when that clock is clearly wrong (message_time.dart: more than 5 minutes ahead or 6 months behind), right after the
  ///    message before it in the queue ([afterMs]), or at link-up when it is the first;
  ///  * never before [floorMs], when the phone was last with this radio (a sender clock hours or days slow);
  ///  * a sender time still ahead of the phone: at link-up. A message that waited is never filed later than now;
  ///  * a message that arrived while the link was up keeps the phone's time, whatever the sender's clock says. A room is the
  ///    exception ([room]): after a login it sends old posts, which are filed under their post time.
  /// On a radio with its own history the radio's receive time replaces all this (radio_history_book.dart).
  static int receivedAtMs(int senderSecs, int nowMs, {int? linkUpMs, bool backlog = true, bool room = false, int? afterMs, int? floorMs}) {
    if (linkUpMs == null) return nowMs;
    final t = correctedSenderTime(senderSecs, nowMs);
    if (!backlog) return room && !t.adjusted && t.ms < linkUpMs ? t.ms : nowMs;
    if (t.adjusted) return min(afterMs ?? linkUpMs, nowMs);
    // It cannot have arrived before the phone left the radio: a sender clock that is hours or days slow.
    if (floorMs != null && t.ms < floorMs) return min(max(floorMs, afterMs ?? 0), nowMs);
    return t.ms <= nowMs ? t.ms : min(linkUpMs, nowMs);
  }

  /// The link whose waiting messages are being filed, and the time the last of them got.
  int? _waitedLink;
  int? _waitedMs;
  int? _waitedFloor;

  /// When this phone was last with [radioId]: the end of the last link, or the last message that came in over one (the app
  /// may have been closed without an end). What waits on the radio arrived after that.
  int? _lastLive(String radioId) {
    final ended = int.tryParse(store.db.setting('$_linkEndSetting$radioId') ?? '');
    final heard = store.messages.lastLiveMs(radioId);
    if (ended == null || heard == null) return ended ?? heard;
    return max(ended, heard);
  }

  static const String _linkEndSetting = 'link_end:';

  /// The link to [radioId] ended now.
  void linkEnded(String radioId) {
    try {
      store.db.putSetting('$_linkEndSetting$radioId', '${nowMs()}');
    } catch (_) {} // the store is closing
  }

  int _fileMs(String radioId, int senderSecs, int now, int? linkUpMs, {required bool backlog, bool room = false}) {
    if (linkUpMs == null) return now;
    if (linkUpMs != _waitedLink) {
      _waitedLink = linkUpMs;
      _waitedMs = null;
      _waitedFloor = _lastLive(radioId);
    }
    final ms = receivedAtMs(senderSecs, now, linkUpMs: linkUpMs, backlog: backlog, room: room, afterMs: _waitedMs, floorMs: room ? null : _waitedFloor);
    if (backlog) _waitedMs = ms;
    return ms;
  }

  bool _shouldNotify(String convKey, ChatMessage m, {required bool blocked}) {
    if (blocked || isRepeaterConversation(convKey, radioId: m.radioId)) return false;
    final cv = store.messages.conversation(convKey);
    if (cv == null) return true;
    if (cv.isMutedAt(nowMs())) return false;
    if (cv.notifyMode == NotifyMode.mentionsOnly && m.convKind == ConvKind.channel) {
      final me = selfName();
      return me != null && me.isNotEmpty && m.text.toLowerCase().contains('@[${me.toLowerCase()}]');
    }
    return true;
  }

  /// Copies of channel messages heard before the message itself was in the store, kept for [heldCopyMs].
  final List<InboundRepeatHeard> _heldCopies = [];
  static const int heldCopyMs = 60000;
  static const int _heldCopyMax = 64;
  bool _retryingCopies = false;

  void _onRepeatHeard(InboundRepeatHeard e) {
    final at = e.heardMs == 0 ? nowMs() : e.heardMs;
    final ev = e.heardMs == 0
        ? InboundRepeatHeard(
            radioId: e.radioId,
            channelSlot: e.channelSlot,
            timestamp: e.timestamp,
            text: e.text,
            pathHashes: e.pathHashes,
            hashSize: e.hashSize,
            hops: e.hops,
            snr: e.snr,
            rssi: e.rssi,
            heardMs: at)
        : e;
    if (_applyCopy(ev)) return;
    _heldCopies.add(ev);
    if (_heldCopies.length > _heldCopyMax) _heldCopies.removeAt(0);
  }

  void _retryHeldCopies() {
    if (_retryingCopies) return;
    _retryingCopies = true;
    try {
      final cutoff = nowMs() - heldCopyMs;
      _heldCopies.removeWhere((c) => c.heardMs < cutoff);
      for (final c in List.of(_heldCopies)) {
        if (_applyCopy(c)) _heldCopies.remove(c);
      }
    } finally {
      _retryingCopies = false;
    }
  }

  /// Attaches a heard copy to its message. True when it was handled (attached, a duplicate, our own transmission, or for a
  /// channel we do not know); false when its message is not in the store yet.
  bool _applyCopy(InboundRepeatHeard e) {
    final ch = store.channels.bySlot(e.radioId, e.channelSlot);
    if (ch == null) return true;
    final m = store.messages.findChannelCopyTarget(ch.convKey, e.timestamp, e.text);
    if (m == null) return false;
    // Our own transmission heard with no path is not a repeat.
    if (m.isOutgoing && e.pathHashes.isEmpty) return true;
    final added = store.messages.addRepeat(MessageRepeat(
        messageId: m.id, heardMs: e.heardMs, pathHashes: e.pathHashes, hashSize: e.hashSize, hops: e.hops, snr: e.snr, rssi: e.rssi));
    if (!added) return true;
    final n = store.messages.repeatCount(m.id);
    final heard = m.isOutgoing && (m.state == MessageState.sent || m.state == MessageState.heard);
    store.messages.update(m.id, repeatsHeard: n, state: heard ? MessageState.heard : null);
    _emit(ChatEvent.updated(ch.convKey, m.id));
    return true;
  }

  /// Merges contacts read from the radio. The radio's fields (name, type, position, path, last advert) win; the phone's own
  /// (favourite, blocked, custom name, notes) are kept. Contacts missing from the batch are left alone (a batch can be partial).
  void applyRadioContacts(String radioId, Iterable<Contact> batch) {
    store.db.transaction(() {
      for (final c in batch) {
        final ex = store.contacts.get(radioId, c.publicKey);
        store.contacts.upsert(ex == null
            ? c
            : c.withRouteOf(ex).copyWith(favourite: ex.favourite, blocked: ex.blocked, customName: ex.customName, notes: ex.notes, source: ex.source));
      }
    });
    _emit(const ChatEvent.contacts());
  }

  void _onAdvert(InboundAdvert e) {
    final now = nowMs();
    final key = e.publicKey.toLowerCase();
    if (!isHex(key, 64)) return;
    final firstTime = store.adverts.get(e.radioId, key) == null || _fromLog.remove(key);
    store.adverts.record(AdvertSeen(
        radioId: e.radioId, publicKey: key, type: e.type, name: e.name, lat: e.lat, lon: e.lon, firstTsMs: now, lastTsMs: now, pathLen: e.pathLen, snr: e.snr, advertTs: e.advertTimestamp));
    final existing = store.contacts.get(e.radioId, key);
    if (existing != null) {
      store.contacts.upsert(existing.copyWith(
        name: e.name.isEmpty ? existing.name : e.name,
        type: e.type ?? existing.type,
        lat: e.lat ?? existing.lat,
        lon: e.lon ?? existing.lon,
        lastAdvertTs: e.advertTimestamp ?? existing.lastAdvertTs,
        lastHeardMs: now,
      ));
    }
    // A key-only ADVERT (the radio added the node by itself, or a contact advertised again) is read back from the radio by
    // ContactManager.advertHeard; a NEW_ADVERT (e.isContact false) stays in "New nodes nearby" until the user decides.
    people.invalidateNames();
    _emit(const ChatEvent.contacts());
    if (firstTime && existing == null && e.name.trim().isNotEmpty) _emit(ChatEvent.discovered(key, e.name.trim()));
  }

  /// Nodes first noticed in the radio's packet log: the radio's own push, a moment later, still counts as the first time.
  final Set<String> _fromLog = {};

  /// An advert seen in the radio's packet log. The radio pushes only what it may add; this is everybody it hears, so a name
  /// in a channel can be found. Copies of one advert within a minute count once.
  void noteLoggedAdvert(InboundAdvert e) {
    final key = e.publicKey.toLowerCase();
    if (_disposed || e.name.trim().isEmpty || key == e.radioId || !isHex(key, 64) || store.contacts.get(e.radioId, key) != null) return;
    final now = nowMs();
    final was = store.adverts.get(e.radioId, key);
    if (was != null && was.name == e.name && now - was.lastTsMs < 60000) return;
    store.adverts.record(AdvertSeen(
        radioId: e.radioId, publicKey: key, type: e.type, name: e.name, lat: e.lat, lon: e.lon, firstTsMs: now, lastTsMs: now, pathLen: e.pathLen, snr: e.snr, advertTs: e.advertTimestamp));
    people.invalidateNames();
    if (was == null) {
      if (_fromLog.length > 500) _fromLog.clear();
      _fromLog.add(key);
      _emit(const ChatEvent.contacts());
    }
  }

  // ------------------------------------------------------------------ sending

  /// Longest body that fits for [convKey]: 150 for a person or a room; for a channel 139 minus the radio name's bytes minus
  /// 2 (the "name: " prefix the firmware adds), as MeshCore One.
  int maxTextBytes(String convKey) {
    if (ConvKey.kindOf(convKey) != ConvKind.channel) return maxDirectTextBytes;
    final n = utf8.encode(selfName() ?? '').length;
    return max(0, maxChannelTotalBytes - (n == 0 ? maxRadioNameBytes : n.clamp(0, maxRadioNameBytes)) - 2);
  }

  /// True when a new message can be accepted now: the radio is connected and ready.
  bool get canSend => sink?.canSend ?? false;

  /// Stores an outgoing message and queues it. Returns at once; delivery state arrives as events.
  /// Throws [RadioNotConnectedForSend] (nothing stored, as MeshCore One), [MessageTooLong] or [ArgumentError] (empty text,
  /// unknown conversation).
  /// [forceFlood]: long-press Send, "flood" chosen for this one direct message. Done the official way: one reset path
  /// before the first try, then the normal send (the radio then floods because it holds no route). Choosing "direct" there
  /// is the normal send: [forceFlood] false.
  ChatMessage send({required String radioId, required String convKey, required String text, bool forceFlood = false}) {
    final body = text.trim();
    if (body.isEmpty) throw ArgumentError('empty message');
    final bytes = utf8.encode(body).length;
    final max = maxTextBytes(convKey);
    if (bytes > max) throw MessageTooLong(max, bytes);
    final kind = ConvKey.kindOf(convKey);
    if (kind == null) throw ArgumentError('bad conversation $convKey');
    final ob = _ob;
    if (ob == null) throw StateError('no radio sink configured');
    if (!canSend) throw const RadioNotConnectedForSend();
    if (kind != ConvKind.channel) {
      final c = store.contacts.byPrefix(radioId, ConvKey.body(convKey));
      if (c == null) throw ArgumentError('unknown contact');
    } else {
      final ch = store.channels.getById(int.parse(ConvKey.body(convKey)));
      if (ch == null || ch.radioId != radioId) throw ArgumentError('unknown channel');
      if (ch.isSystem) throw ArgumentError('the system channel is not a chat');
    }
    final now = nowMs();
    var ts = now ~/ 1000;
    // A room server only takes a post newer than the last thing this radio sent it, by the RADIO's clock: when that
    // clock is ahead of the phone the post is stamped from it. Direct messages keep phone time, as the official app does.
    if (kind == ConvKind.room && radioClockAheadSecs > 0) ts += radioClockAheadSecs;
    var key = dedupeKeyFor(convKey, ts, body);
    // Receivers dedupe on (conversation, timestamp, text): two identical sends in one second need different timestamps.
    while (store.messages.existsDedupe(radioId, key)) {
      ts++;
      key = dedupeKeyFor(convKey, ts, body);
    }
    final m = ChatMessage(
      id: newId(),
      radioId: radioId,
      convKind: kind,
      convKey: convKey,
      direction: Direction.outgoing,
      senderName: selfName(),
      tsSender: ts,
      tsLocalMs: now,
      text: body,
      state: MessageState.queued,
      dedupeKey: key,
      read: true,
    );
    store.db.transaction(() {
      store.messages.insert(m);
      ob.enqueue(m, forceFlood: forceFlood && kind != ConvKind.channel);
      store.drafts.clear(convKey);
    });
    _emit(ChatEvent.added(m, notify: false));
    _kick();
    return m;
  }

  /// Sends [text] on channel [channelId] WITHOUT a chat bubble (no stored message, no outbox entry, no event): MeshTrack's
  /// position / request / meet-up / stop messages. Goes through the transmit arbiter as TxPriority.track: a send the arbiter
  /// refuses comes back [SilentSendStatus.skipped] and is never queued. Never throws.
  Future<SilentSendResult> sendChannelTextSilently({required String radioId, required int channelId, required String text}) async {
    final body = text.trim();
    final bytes = utf8.encode(body).length;
    if (body.isEmpty) return SilentSendResult.failed('empty message', bytes);
    final ch = store.channels.getById(channelId);
    if (ch == null || ch.radioId != radioId) return SilentSendResult.failed('unknown channel', bytes);
    if (ch.isSystem) return SilentSendResult.failed('the system channel is not a chat', bytes);
    final slot = ch.slot;
    if (slot == null) return SilentSendResult.failed('channel not on the radio', bytes);
    final max = maxTextBytes(ch.convKey);
    if (bytes > max) {
      diagLog?.call('chat: silent channel send skipped, $bytes bytes over the $max-byte limit');
      return SilentSendResult.failed('message is $bytes bytes, the limit is $max', bytes);
    }
    final out = sink;
    if (out == null || !out.canSend) return SilentSendResult.failed('radio not connected', bytes);
    final gate = trackGate;
    if (gate == null) return SilentSendResult.failed('no transmit arbiter', bytes);
    final d = gate.requestTrack(bytes);
    if (!d.go) return SilentSendResult.skipped(d.reason!.name, d.message, bytes, airtimeLimited: d.airtimeLimited);
    try {
      final ts = await gate.runTrackSend(bytes, () => out.sendChannel(radioId: radioId, slot: slot, text: body, timestamp: nowMs() ~/ 1000, priority: CommandPriority.ping));
      return SilentSendResult.sent(ts, bytes);
    } on OutboundFailure catch (f) {
      return SilentSendResult.failed(f.message, bytes);
    } catch (err) {
      return SilentSendResult.failed('send failed (${err.runtimeType})', bytes);
    }
  }

  /// The retry arrow on a failed message: a NEW send, as in the official app. The message gets a new timestamp and its tries
  /// start again from the first (build 76 reused the old timestamp, so the mesh dropped every retry as a packet already
  /// seen). [forceFlood] as in [send].
  bool retryFailed(String messageId, {bool forceFlood = false}) {
    final ob = _ob;
    if (ob == null) return false;
    final ok = ob.retryFailed(messageId, forceFlood: forceFlood);
    if (ok) _kick();
    return ok;
  }

  /// "Send again" from the message sheet: the same bubble sent again as a new send (any own message that is not still being
  /// tried). Refused while the radio is not connected.
  bool sendAgain(String messageId) {
    final ok = _ob?.sendAgain(messageId) ?? false;
    if (ok) _kick();
    return ok;
  }

  /// Cancel on a message that is still retrying (or waiting): no more tries. A confirmation that still arrives for a try
  /// already made marks it delivered all the same.
  bool cancel(String messageId) => _ob?.cancel(messageId) ?? false;

  /// "Try n of m" and every try of [messageId] with its number, the route the radio reported (direct / flood) and its
  /// outcome. For the status line and the message details.
  DeliveryProgress deliveryProgress(String messageId) {
    final ob = _ob;
    if (ob != null) return ob.progress(messageId);
    final all = store.outbox.attemptsFor(messageId);
    return DeliveryProgress(tryNumber: store.messages.get(messageId)?.attempt ?? all.length, tries: all);
  }

  /// Every try of [messageId] ever made, oldest first (all sends of it).
  List<DeliveryAttempt> deliveryTries(String messageId) => store.outbox.attemptsFor(messageId);

  /// Rule 16: true when the thread [convKey] is a direct message with a person who has never confirmed a message from us.
  /// The thread then shows [needsToAddYouText] ("They need to add you as a contact before they can receive this"): their
  /// radio can only decrypt and confirm our messages when it has us as a contact.
  bool needsToAddYou(String radioId, String convKey) {
    if (ConvKey.kindOf(convKey) != ConvKind.dm) return false;
    final c = store.contacts.byPrefix(radioId, ConvKey.body(convKey));
    return c != null && c.type == ContactType.companion && !c.everConfirmed;
  }

  /// Decision D1: the radio refused a contact because its list is full, and nothing has made room since. Show
  /// [radioContactListFullText] with a button to the radio's contact list; the app does not make room by itself.
  bool get radioContactListFull => contacts.radioListFull;

  /// The message log as shareable text (no message text, no secrets). [messageId] limits it to the lines of one message,
  /// for a failed message's details; without it the newest lines, for Settings > Storage & diagnostics. [formatTime] is
  /// the app's time formatter (unix ms in, text out).
  String exportMessageLog({String? messageId, String Function(int ms)? formatTime, List<String> header = const []}) {
    final s = deliverySettings;
    return log.exportText(messageId: messageId, formatTime: formatTime, header: [
      ...header,
      'Delivery settings: ${s.directTries} direct attempts, ${s.floodTries} flood attempts',
      if (radioClockAheadSecs > 0) 'Radio clock: ${radioClockAheadSecs}s ahead of the phone',
    ]);
  }

  /// Sends again a channel message no repeater relayed (CR2 Resend).
  bool resendChannel(String messageId) {
    final ok = _ob?.resendChannel(messageId) ?? false;
    if (ok) _kick();
    return ok;
  }

  // ------------------------------------------------------------------ reading

  /// Tells a repeater by the start of its key when it is not a contact on the radio (the network's list).
  bool Function(String prefix)? knownRepeater;

  /// Texts with a repeater are commands and answers. They are never a chat: no row, no count, no alert. What is stored stays, and shows
  /// under Commands on the repeater's page.
  bool isRepeaterConversation(String convKey, {String? radioId}) {
    if (ConvKey.kindOf(convKey) != ConvKind.dm) return false;
    final id = radioId ?? store.messages.conversation(convKey)?.radioId ?? listRadioId, prefix = ConvKey.body(convKey);
    final type = id == null ? null : store.contacts.byPrefix(id, prefix)?.type;
    return type == null ? knownRepeater?.call(prefix) ?? false : type == ContactType.repeater;
  }

  List<ConversationSummary> conversations({String? radioId, bool includeEmpty = false}) => [
        for (final c in store.messages.conversations(radioId: radioId, includeEmpty: includeEmpty))
          if (!isRepeaterConversation(c.key, radioId: radioId)) c,
      ];
  ConversationSummary? conversation(String convKey) => store.messages.conversation(convKey);
  MessagePage page(String convKey, {MessageCursor? before, int limit = 50}) => store.messages.page(convKey, before: before, limit: limit);
  ({MessagePage page, bool hasNewer})? pageAround(String convKey, String anchorId, {int before = 20, int after = 20}) =>
      store.messages.pageAround(convKey, anchorId, before: before, after: after);
  List<ChatMessage> search(String query, {String? convKey, int limit = 50, int offset = 0}) => [
        for (final m in store.messages.search(query, convKey: convKey, limit: limit, offset: offset))
          if (!isRepeaterConversation(m.convKey, radioId: m.radioId) && !isHidden(m)) m,
      ];
  /// The radio whose Chats list is on screen: the connected one, else the last one used (ChatController keeps it in the
  /// settings table). Badges count only its conversations: exactly what the list shows.
  static const String lastRadioSetting = 'last_radio_id';
  String? get listRadioId => store.db.setting(lastRadioSetting);
  /// The app-icon badge: the same number as the Chat tab badge (one rule, docs/FEATURES.md "Unread count").
  int unreadBadge() => unreadMessages();

  /// THE unread rule: unread incoming messages in non-muted, non-system, non-blocked conversations of the radio on screen (a
  /// "Mentions only" channel: only messages that mention this radio); a conversation marked unread with nothing unread
  /// counts one. Everything that shows a count derives from this.
  int unreadMessages() {
    _readRepeaterTexts();
    return store.messages.unreadMessageCount(radioId: listRadioId, nowMs: nowMs(), selfName: selfName());
  }

  /// A text with a repeater is in no chat, so nobody could open it to read it.
  void _readRepeaterTexts() {
    for (final c in store.messages.conversations(radioId: listRadioId)) {
      if ((c.unread > 0 || c.markedUnread) && isRepeaterConversation(c.key, radioId: listRadioId)) store.messages.markConversationRead(c.key);
    }
  }

  /// "Mark all as read" on the radio whose list is on screen.
  void markAllRead() {
    final id = listRadioId;
    if (id == null) return;
    final changed = store.messages.markAllRead(id);
    for (final k in changed) {
      _emit(ChatEvent.conversation(k));
    }
    if (changed.isNotEmpty) onReadOnPhone?.call();
  }

  /// The person read [convKey]: its messages are read and its failed messages seen (the Chats row's red disc goes).
  void markRead(String convKey) {
    final wasMarked = store.messages.conversation(convKey)?.markedUnread ?? false;
    final failures = store.messages.markFailuresSeen(convKey);
    final n = store.messages.markConversationRead(convKey);
    if (n > 0 || wasMarked || failures) _emit(ChatEvent.conversation(convKey));
    if (n > 0) onReadOnPhone?.call();
  }

  /// "Mark unread": the list shows the conversation as unread (one) until it is opened.
  void markUnread(String radioId, String convKey) {
    store.messages.setMarkedUnread(convKey, radioId, true);
    _emit(ChatEvent.conversation(convKey));
  }

  // ------------------------------------------------------------------ per-conversation settings

  void setNotifyMode(String radioId, String convKey, NotifyMode mode, {Duration? muteFor}) {
    store.messages.setNotify(convKey, radioId, mode, mutedUntilMs: muteFor == null ? null : nowMs() + muteFor.inMilliseconds);
    _emit(ChatEvent.conversation(convKey));
  }

  void setPinned(String radioId, String convKey, bool pinned) {
    store.messages.setPinned(convKey, radioId, pinned);
    _emit(ChatEvent.conversation(convKey));
  }

  void saveDraft(String convKey, String text) {
    store.drafts.save(convKey, text, nowMs());
    _emit(ChatEvent.conversation(convKey));
  }

  String? loadDraft(String convKey) => store.drafts.load(convKey);

  // ------------------------------------------------------------------ retention and deletion

  static const _defaultRetentionKey = 'retention_default_days';

  int? get defaultRetentionDays {
    final v = store.db.setting(_defaultRetentionKey);
    return v == null ? null : int.tryParse(v);
  }

  /// null = keep everything (the default).
  void setDefaultRetentionDays(int? days) => store.db.putSetting(_defaultRetentionKey, days == null || days <= 0 ? null : '$days');

  void setConversationRetentionDays(String radioId, String convKey, int? days) => store.messages.setRetentionDays(convKey, radioId, days);

  /// Deletes messages older than each conversation's retention (its own, else the default). Returns the number deleted.
  /// System channels are bounded by count instead ([systemTrafficCap]).
  int applyRetention() {
    final now = nowMs();
    final def = defaultRetentionDays;
    var total = 0;
    store.db.transaction(() {
      for (final c in store.messages.conversations(includeSystem: true, includeEmpty: true)) {
        if (c.isSystem) {
          total += store.messages.pruneToNewest(c.key, systemTrafficCap);
          continue;
        }
        final days = c.retentionDays ?? def;
        if (days == null || days <= 0) continue;
        total += store.messages.deleteOlderThan(c.key, now - days * 86400000);
      }
      store.messages.pruneDeleted(now - MessageRepository.deletedKeepDays * 86400000);
    });
    if (total > 0) _emit(ChatEvent.deleted(null));
    return total;
  }

  /// Removes one message from this phone (it is not recalled from anyone else). A message still being tried stops first
  /// (official app v1.44: deleting an outgoing message stops its retries). The message is remembered as deleted, so a
  /// later copy of it from the radio (a sender's next try, the radio's inbox after a dropped link) does not bring it back.
  bool deleteMessage(String messageId) => deleteMessages([messageId]) == 1;

  /// [deleteMessage] for several messages at once (Select > Delete). Returns how many were deleted.
  int deleteMessages(Iterable<String> messageIds) {
    final ids = messageIds.toSet();
    final convs = <String>{};
    for (final id in ids) {
      final m = store.messages.get(id);
      if (m == null) continue;
      convs.add(m.convKey);
      if (m.isOutgoing && (m.isPending || m.state == MessageState.sent)) _ob?.cancel(id);
    }
    final n = store.messages.deleteMessages(ids, nowMs: nowMs());
    if (n > 0) {
      for (final c in convs) {
        _emit(ChatEvent.deleted(c));
      }
    }
    return n;
  }

  /// Undo of [deleteMessages]: puts every message back (see [restoreMessage]).
  void restoreMessages(Iterable<ChatMessage> ms) {
    final convs = <String>{};
    store.db.transaction(() {
      for (final m in ms) {
        store.messages.insert(m.isPending ? _asCancelled(m) : m);
        convs.add(m.convKey);
      }
      // insert() makes each restored message the conversation's last one; the list must show the newest again.
      for (final c in convs) {
        store.messages.rebuildConversation(c);
      }
    });
    for (final c in convs) {
      _emit(ChatEvent.deleted(c));
    }
  }

  /// Undo of [deleteMessage]: puts [m] back and tells the open screens (same event as a delete: they re-read the thread).
  ///
  /// Deleting a message that was still waiting to be sent also dropped its outbox entry, so it cannot be sent again from
  /// here: it comes back as failed ("Cancelled."), which the person can retry, never as a queued message that never goes.
  void restoreMessage(ChatMessage m) => restoreMessages([m]);

  static ChatMessage _asCancelled(ChatMessage m) => ChatMessage(
        id: m.id,
        seq: m.seq,
        radioId: m.radioId,
        convKind: m.convKind,
        convKey: m.convKey,
        direction: m.direction,
        senderName: m.senderName,
        senderPrefix: m.senderPrefix,
        tsSender: m.tsSender,
        tsLocalMs: m.tsLocalMs,
        text: m.text,
        snr: m.snr,
        pathLen: m.pathLen,
        route: m.route,
        state: MessageState.failed,
        attempt: m.attempt,
        repeatsHeard: m.repeatsHeard,
        failReason: FailReason.cancelled,
        dedupeKey: m.dedupeKey,
        read: m.read,
        txtType: m.txtType,
      );

  int deleteHistory(String convKey) {
    final n = store.messages.deleteHistory(convKey, nowMs: nowMs());
    _emit(ChatEvent.deleted(convKey));
    return n;
  }

  /// Wipes everything chat holds on the phone: messages, contacts, channels and their secrets, drafts, settings.
  Future<void> wipeAll() async {
    final secretRefs = store.db.raw.select('SELECT secret_ref FROM channels WHERE secret_ref IS NOT NULL').map((r) => r['secret_ref'] as String).toList();
    // The place in each radio's history stays (record numbers only) and so does the time of the wipe, so the wiped messages
    // do not come back from the radio, also when its whole history is read again.
    final places = store.db.raw.select('SELECT key, value FROM settings WHERE key LIKE ?', ['${ChatHistoryBook.settingPrefix}%']);
    store.db.transaction(() {
      for (final t in ['message_log', 'outbox', 'delivery_attempts', 'messages', 'deleted_messages', 'conversations', 'drafts', 'adverts_seen', 'system_stats', 'contacts', 'people', 'channels', 'settings']) {
        store.db.raw.execute('DELETE FROM $t');
      }
      for (final p in places) {
        store.db.putSetting(p['key'] as String, p['value'] as String);
      }
      store.db.putSetting(ChatHistoryBook.wipedSetting, '${nowMs()}');
    });
    for (final r in secretRefs) {
      await store.secrets.delete(r);
    }
    _delivery = null;
    _emit(ChatEvent.deleted(null));
  }

  // ------------------------------------------------------------------ system (wardrive) channel

  List<SystemChannelStats> systemChannels(String radioId) => [
        for (final c in store.channels.systemChannels(radioId))
          () {
            final s = store.systemStats.get(c.id!);
            return SystemChannelStats(channel: c, pingsSent: s.pingsSent, lastPingTsMs: s.lastPingMs, heardFromOthers: s.heardOthers, lastHeardTsMs: s.lastHeardMs);
          }()
      ];

  /// The wardrive engine calls this when it sends a ping (we do not store our own pings as messages; the drive file has them).
  void recordOwnPing(String radioId, int channelSlot) {
    final ch = store.channels.bySlot(radioId, channelSlot);
    if (ch == null || !ch.isSystem) return;
    store.systemStats.ping(ch.id!, nowMs());
    _emit(ChatEvent.system(ch.convKey));
  }

  /// Read-only 'View traffic' for the System section: what others posted on the wardrive channel. Newest first.
  MessagePage systemTraffic(int channelId, {MessageCursor? before, int limit = 50}) => store.messages.page(ConvKey.channel(channelId), before: before, limit: limit);

  // ------------------------------------------------------------------ links

  String channelLink(Channel c, List<int> secret) => MeshLinks.encodeChannel(name: c.name, secret: secret, regionScope: c.regionScope);
  String contactLink(Contact c) => MeshLinks.encodeContact(name: c.name, publicKey: c.publicKey, type: c.type);

  /// Parses a pasted/scanned link and stores what it describes. Channels get no radio slot here (the radio layer assigns one
  /// and saves the channel again); the secret goes to the SecretStore. Never throws on hostile input.
  Future<LinkImportResult> importLink(String radioId, String link) async {
    final p = MeshLinks.parse(link);
    switch (p) {
      case LinkParseError():
        return LinkRejected(p.error);
      case AdvertLink():
        return AdvertToImport(p);
      case ContactLink():
        final existing = store.contacts.get(radioId, p.publicKey);
        final c = (existing ?? Contact(radioId: radioId, publicKey: p.publicKey, type: p.type ?? ContactType.companion, name: p.name.isEmpty ? p.publicKey.substring(0, 8) : p.name, source: ContactSource.imported))
            .copyWith(type: p.type, name: p.name.isEmpty ? null : p.name);
        store.contacts.upsert(c);
        _emit(const ChatEvent.contacts());
        return ContactImported(c, existing == null);
      case ChannelLink():
        final kind = _kindFor(p.name, p.secret);
        final existing = store.db.raw.select(
            'SELECT id FROM channels WHERE radio_id = ? AND hash_byte = ? AND lower(name) = lower(?)', [radioId, channelHashByte(p.secret), p.name]);
        final already = existing.isEmpty ? null : store.channels.getById(existing.first['id'] as int);
        final saved = await store.channels.save(
            already?.copyWith(regionScope: p.regionScope) ?? Channel(radioId: radioId, name: p.name, kind: kind, regionScope: p.regionScope),
            secret: p.secret);
        _emit(const ChatEvent.channels());
        return ChannelImported(saved, already == null);
    }
  }

  static ChannelKind _kindFor(String name, List<int> secret) {
    bool same(List<int> a, List<int> b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }

    if (same(secret, publicChannelSecret16)) return ChannelKind.public;
    if (name.startsWith('#') && same(secret, hashtagSecret16(name))) return ChannelKind.hashtag;
    return ChannelKind.private;
  }
}
