// Chat data models (pure Dart, no Flutter imports). Design: docs/planning/meshsonar-one-app-one-radio-design section 2.
// Nothing in here is ever uploaded: chat is app-only (HANDOFF section 71, D5).
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;

/// MeshCore advert / contact types (docs/qr_codes.md: 1 companion, 2 repeater, 3 room server, 4 sensor).
enum ContactType {
  companion(1),
  repeater(2),
  room(3),
  sensor(4);

  final int code;
  const ContactType(this.code);

  static ContactType? fromCode(int? code) {
    for (final t in values) {
      if (t.code == code) return t;
    }
    return null;
  }
}

/// Where a contact row came from. The phone is the master copy; the radio's table is a cache.
enum ContactSource { radio, discovered, imported, manual }

class Contact {
  final String radioId;

  /// 64 lowercase hex characters.
  final String publicKey;
  final ContactType type;
  final String name;
  final String? customName;
  final bool favourite;
  final bool blocked;
  final double? lat;
  final double? lon;

  /// Unix seconds of the last advert heard (sender clock).
  final int? lastAdvertTs;
  final int? lastMod;

  /// Learned route to the contact; null or [outPathLen] < 0 means unknown (flood).
  final Uint8List? outPath;
  final int outPathLen;
  final String notes;
  final ContactSource source;

  /// True while the radio's contact table holds this contact (the radio is a cache; see ContactSync). Only meaningful for
  /// the radio that is connected now.
  final bool onRadio;

  /// The radio's own flag byte for this contact (bit 0 = favourite; the other bits are the radio's telemetry permissions and
  /// are carried through untouched).
  final int radioFlags;

  /// Local time (ms) this phone last heard the contact: an advert, a message or an acknowledgement.
  final int? lastHeardMs;

  /// When the radio last told us it learned a route to this contact (PUSH_CODE_PATH_UPDATED).
  final int? pathLearnedMs;

  /// When the first delivery confirmation from this contact arrived; null = they have never confirmed a message from us.
  /// A contact that has never confirmed may not have us in THEIR contact list, and then their radio cannot decrypt what
  /// we send (round 3 rule 16: "They need to add you as a contact before they can receive this").
  final int? confirmedMs;
  bool get everConfirmed => confirmedMs != null;

  /// The last ping: when, round trip, success (null = never pinged).
  final int? lastPingMs;
  final int? lastPingRttMs;
  final bool? lastPingOk;

  const Contact({
    required this.radioId,
    required this.publicKey,
    required this.type,
    required this.name,
    this.customName,
    this.favourite = false,
    this.blocked = false,
    this.lat,
    this.lon,
    this.lastAdvertTs,
    this.lastMod,
    this.outPath,
    this.outPathLen = -1,
    this.notes = '',
    this.source = ContactSource.radio,
    this.onRadio = false,
    this.radioFlags = 0,
    this.lastHeardMs,
    this.pathLearnedMs,
    this.lastPingMs,
    this.lastPingRttMs,
    this.lastPingOk,
    this.confirmedMs,
  });

  /// First 6 bytes of the key as 12 hex characters: what DM frames carry.
  String get prefix => publicKey.substring(0, 12);

  /// When this contact was last heard: by this phone's radio, else its last advert as the radio stored it. Null = never.
  int? get heardAtMs => lastHeardMs ?? (lastAdvertTs == null ? null : lastAdvertTs! * 1000);

  String get displayName => (customName != null && customName!.trim().isNotEmpty) ? customName! : name;
  bool get hasPath => outPathLen >= 0;
  bool get hasPosition => lat != null && lon != null;

  Contact copyWith({
    ContactType? type,
    String? name,
    Object? customName = _keep,
    bool? favourite,
    bool? blocked,
    Object? lat = _keep,
    Object? lon = _keep,
    Object? lastAdvertTs = _keep,
    Object? lastMod = _keep,
    Object? outPath = _keep,
    int? outPathLen,
    String? notes,
    ContactSource? source,
    bool? onRadio,
    int? radioFlags,
    Object? lastHeardMs = _keep,
    Object? pathLearnedMs = _keep,
    Object? lastPingMs = _keep,
    Object? lastPingRttMs = _keep,
    Object? lastPingOk = _keep,
  }) =>
      Contact(
        radioId: radioId,
        publicKey: publicKey,
        type: type ?? this.type,
        name: name ?? this.name,
        customName: identical(customName, _keep) ? this.customName : customName as String?,
        favourite: favourite ?? this.favourite,
        blocked: blocked ?? this.blocked,
        lat: identical(lat, _keep) ? this.lat : lat as double?,
        lon: identical(lon, _keep) ? this.lon : lon as double?,
        lastAdvertTs: identical(lastAdvertTs, _keep) ? this.lastAdvertTs : lastAdvertTs as int?,
        lastMod: identical(lastMod, _keep) ? this.lastMod : lastMod as int?,
        outPath: identical(outPath, _keep) ? this.outPath : outPath as Uint8List?,
        outPathLen: outPathLen ?? this.outPathLen,
        notes: notes ?? this.notes,
        source: source ?? this.source,
        onRadio: onRadio ?? this.onRadio,
        radioFlags: radioFlags ?? this.radioFlags,
        lastHeardMs: identical(lastHeardMs, _keep) ? this.lastHeardMs : lastHeardMs as int?,
        pathLearnedMs: identical(pathLearnedMs, _keep) ? this.pathLearnedMs : pathLearnedMs as int?,
        lastPingMs: identical(lastPingMs, _keep) ? this.lastPingMs : lastPingMs as int?,
        lastPingRttMs: identical(lastPingRttMs, _keep) ? this.lastPingRttMs : lastPingRttMs as int?,
        lastPingOk: identical(lastPingOk, _keep) ? this.lastPingOk : lastPingOk as bool?,
        confirmedMs: confirmedMs,
      );

  /// This contact with the phone-only route facts of [o] (a fresh copy from the radio does not know them).
  Contact withRouteOf(Contact o) => copyWith(
      pathLearnedMs: o.pathLearnedMs,
      lastPingMs: o.lastPingMs,
      lastPingRttMs: o.lastPingRttMs,
      lastPingOk: o.lastPingOk);

  /// Hops of the saved route (low 6 bits of the path byte), or null when none is saved.
  int? get pathHops => hasPath ? outPathLen & 63 : null;

  /// Bytes per hop id in the saved route (1-3; the top two bits of the path byte hold size - 1).
  int get pathHashBytes => hasPath ? (outPathLen >> 6) + 1 : 1;

  /// The saved route as one hex id per hop, first repeater first; empty when none is saved or the contact is a neighbour.
  List<String> get routeIds {
    final p = outPath;
    if (!hasPath || p == null || p.isEmpty) return const [];
    final size = pathHashBytes;
    return [for (var i = 0; i + size <= p.length; i += size) toHex(p.sublist(i, i + size))];
  }
}

const Object _keep = Object();

/// public: the well-known Public channel. hashtag: key derived from the name (public by construction).
/// private: random secret shared by link/QR. system: the wardrive channel, hidden from conversations.
enum ChannelKind { public, hashtag, private, system }

enum NotifyMode { all, mentionsOnly, muted }

class Channel {
  /// Local stable id (rowid); null before the first save.
  final int? id;
  final String radioId;

  /// Radio slot, or null when the channel only lives on the phone (evicted from the radio).
  final int? slot;
  final String name;
  final ChannelKind kind;

  /// Key in the SecretStore. The secret itself is never in SQLite.
  final String? secretRef;

  /// One-byte on-air hash, SHA-256(secret)[0]. Not secret (it is visible in every packet).
  final int? hashByte;
  final String? regionScope;
  final int sortOrder;

  const Channel({
    this.id,
    required this.radioId,
    this.slot,
    required this.name,
    required this.kind,
    this.secretRef,
    this.hashByte,
    this.regionScope,
    this.sortOrder = 0,
  });

  bool get isSystem => kind == ChannelKind.system;

  /// Conversation key. Stable across slot changes.
  String get convKey {
    if (id == null) throw StateError('channel not saved yet');
    return ConvKey.channel(id!);
  }

  Channel copyWith({int? id, int? slot, bool clearSlot = false, String? name, ChannelKind? kind, String? secretRef, int? hashByte, Object? regionScope = _keep, int? sortOrder}) => Channel(
        id: id ?? this.id,
        radioId: radioId,
        slot: clearSlot ? null : (slot ?? this.slot),
        name: name ?? this.name,
        kind: kind ?? this.kind,
        secretRef: secretRef ?? this.secretRef,
        hashByte: hashByte ?? this.hashByte,
        regionScope: identical(regionScope, _keep) ? this.regionScope : regionScope as String?,
        sortOrder: sortOrder ?? this.sortOrder,
      );
}

enum ConvKind { dm, channel, room }

/// Conversation keys: `d:<12 hex>` direct message, `r:<12 hex>` room server, `c:<channel id>` channel.
abstract final class ConvKey {
  static String dm(String prefix12) => 'd:${prefix12.toLowerCase().substring(0, 12)}';
  static String room(String prefix12) => 'r:${prefix12.toLowerCase().substring(0, 12)}';
  static String channel(int channelId) => 'c:$channelId';

  static ConvKind? kindOf(String key) {
    if (key.length < 3 || key[1] != ':') return null;
    switch (key[0]) {
      case 'd':
        return ConvKind.dm;
      case 'r':
        return ConvKind.room;
      case 'c':
        return ConvKind.channel;
    }
    return null;
  }

  static String body(String key) => key.substring(2);
}

enum Direction { incoming, outgoing }

/// queued -> sending -> sent (radio accepted, expected ack known) -> acked (DM) | heard (channel: >= 1 repeat) | failed.
/// retrying: an ack did not arrive in time and another attempt is scheduled.
/// [likelyDelivered]: REMOVED in build 77 (decision D2: "Probably delivered (they replied)" is not in the official flow and
/// hid lost confirmations). Nothing sets it any more and migration v6 turns stored rows into failed / no confirmation; the
/// value stays only so old backups parse and build-76 screens compile. Delete with their `likelyDelivered` branches.
enum MessageState { queued, sending, sent, retrying, heard, acked, likelyDelivered, failed, received }

enum Route { flood, direct }

/// Why an outgoing message was given up on. Shown to the user verbatim via [describe].
enum FailReason {
  noAck,
  radioRejected,
  radioBusy,
  notConnected,
  expired,
  textTooLong,
  unknownContact,
  unknownChannel,
  contactListFull,
  cancelled;

  String describe() => switch (this) {
        FailReason.noAck => 'No confirmation came back after every try. They may be out of range or switched off, or they may not have you as a contact.',
        FailReason.radioRejected => 'The radio refused the message.',
        FailReason.radioBusy => 'Your radio stayed busy and could not take the message.',
        FailReason.notConnected => 'Your radio is not connected. Connect it, then try again.',
        FailReason.expired => 'The message waited too long and was dropped.',
        FailReason.textTooLong => 'The message is too long for one packet.',
        FailReason.unknownContact => 'Your radio does not have this contact. Add them to your radio and send again.',
        FailReason.unknownChannel => 'This channel is no longer on the radio.',
        FailReason.contactListFull => '$radioContactListFullText. Remove a contact from the radio to make room, then send again.',
        FailReason.cancelled => 'Canceled.',
      };
}

/// The words for the contact-table-full state (decision D1): shown where the radio refused a contact, with a button to
/// manage the radio's list. The app no longer takes another contact off the radio to make room.
const String radioContactListFullText = 'Your radio\'s contact list is full';

/// Rule 16 (official app v1.51.0): shown in a thread whose contact has never confirmed a message from us.
const String needsToAddYouText = 'They need to add you as a contact before they can receive this';

/// Where [ChatMessage.tsLocalMs] comes from. Stored as the index: append only.
enum FiledTime {
  /// The phone's clock when the message arrived or was sent.
  phone,

  /// The message waited on the radio while no app was connected: worked out from the sender's clock and the order.
  waited,

  /// The radio's own time for it.
  radio,
}

class ChatMessage {
  /// Local id (uuid-ish string).
  final String id;

  /// Monotonic local sequence (rowid); tiebreak for paging. 0 before first save.
  final int seq;
  final String radioId;
  final ConvKind convKind;
  final String convKey;
  final Direction direction;
  final String? senderName;

  /// 12 hex chars of the sender key for DMs / room posts; null for channels.
  final String? senderPrefix;

  /// Sender clock, unix seconds. Kept identical across retries so receivers can dedupe.
  final int tsSender;

  /// Local arrival (incoming) or creation (outgoing) time, unix milliseconds. This orders the conversation.
  final int tsLocalMs;
  final String text;
  final double? snr;
  final int? pathLen;
  final Route? route;
  final MessageState state;
  final int attempt;
  final int? expectedAck;
  final int? ackMs;
  final int repeatsHeard;
  final FailReason? failReason;
  final String dedupeKey;
  final bool read;
  final int txtType;

  /// What the radio told us about an incoming message (migration v3). All null when the frame did not carry it.
  /// RSSI dBm (from the 0x88 log push correlated with the message), hop hashes (hex, hashSize bytes per hop, first hop
  /// first), hash size in bytes (1-3) and airtime in ms.
  final int? rssi;
  final String? pathHashes;
  final int? hashSize;
  final int? airMs;

  /// For a DM sent direct: the route the radio held when it sent (hex hop hashes, [sentHashSize] bytes per hop), migration
  /// v4. Null when it went by flood or was sent before v4.
  final String? sentPath;
  final int? sentHashSize;

  /// The message's id in the radio's own history (MeshSonar Firmware 2.4.0+), migration v9; null when not known.
  final int? historyId;
  final FiledTime filed;

  /// Your own message, typed on the radio's screen. The radio sends and retries it; this app never does by itself.
  final bool onRadio;

  const ChatMessage({
    required this.id,
    this.seq = 0,
    required this.radioId,
    required this.convKind,
    required this.convKey,
    required this.direction,
    this.senderName,
    this.senderPrefix,
    required this.tsSender,
    required this.tsLocalMs,
    required this.text,
    this.snr,
    this.pathLen,
    this.route,
    required this.state,
    this.attempt = 0,
    this.expectedAck,
    this.ackMs,
    this.repeatsHeard = 0,
    this.failReason,
    required this.dedupeKey,
    this.read = false,
    this.txtType = 0,
    this.rssi,
    this.pathHashes,
    this.hashSize,
    this.airMs,
    this.sentPath,
    this.sentHashSize,
    this.historyId,
    this.filed = FiledTime.phone,
    this.onRadio = false,
  });

  /// The same message shown with other words (a reaction read out); never saved.
  ChatMessage shownAs(String text) => ChatMessage(
        text: text,
        id: id,
        seq: seq,
        radioId: radioId,
        convKind: convKind,
        convKey: convKey,
        direction: direction,
        senderName: senderName,
        senderPrefix: senderPrefix,
        tsSender: tsSender,
        tsLocalMs: tsLocalMs,
        snr: snr,
        pathLen: pathLen,
        route: route,
        state: state,
        attempt: attempt,
        expectedAck: expectedAck,
        ackMs: ackMs,
        repeatsHeard: repeatsHeard,
        failReason: failReason,
        dedupeKey: dedupeKey,
        read: read,
        txtType: txtType,
        rssi: rssi,
        pathHashes: pathHashes,
        hashSize: hashSize,
        airMs: airMs,
        sentPath: sentPath,
        sentHashSize: sentHashSize,
        historyId: historyId,
        filed: filed,
        onRadio: onRadio,
      );

  /// The hop hashes as separate hex strings (`a1`, `b2c3`...), empty when unknown.
  List<String> get hopHashes => splitHops(pathHashes, hashSize);

  /// The route a sent DM used, as separate hex hop hashes; empty for flood or unknown.
  List<String> get sentHops => splitHops(sentPath, sentHashSize);

  bool get isOutgoing => direction == Direction.outgoing;
  bool get isPending => state == MessageState.queued || state == MessageState.sending || state == MessageState.retrying;
}

/// Splits packed hex hop hashes into one string per hop ([hashSize] bytes each, default 1).
List<String> splitHops(String? hex, int? hashSize) {
  final size = (hashSize ?? 1) * 2;
  if (hex == null || hex.isEmpty || size <= 0) return const [];
  return [for (var i = 0; i + size <= hex.length; i += size) hex.substring(i, i + size)];
}

/// One distinct copy of a channel message heard on the air (migration v4, table message_repeats). For a message we sent it
/// is a repeat: [firstHop] is the repeater that heard us and relayed it, [lastHop] the one our radio heard it from. For one
/// we received it is one of the paths it arrived by.
class MessageRepeat {
  final String messageId;
  final int heardMs;
  final String pathHashes;
  final int hashSize;
  final int hops;
  final double? snr;
  final int? rssi;
  const MessageRepeat(
      {required this.messageId, required this.heardMs, required this.pathHashes, required this.hashSize, required this.hops, this.snr, this.rssi});

  List<String> get hopHashes => splitHops(pathHashes, hashSize);
  String? get firstHop => hopHashes.isEmpty ? null : hopHashes.first;
  String? get lastHop => hopHashes.isEmpty ? null : hopHashes.last;
}

/// Row of the conversation list.
class ConversationSummary {
  final String key;
  final ConvKind kind;
  final String radioId;
  final String title;
  final String? lastPreview;
  final int? lastTsMs;
  final int unread;
  final NotifyMode notifyMode;
  final int? mutedUntilMs;
  final bool pinned;
  final int? retentionDays;
  final bool isSystem;

  /// The person chose "Mark unread" (cleared when the conversation is opened). Counts as one unread in the list and badge.
  final bool markedUnread;

  const ConversationSummary({
    required this.key,
    required this.kind,
    required this.radioId,
    required this.title,
    this.lastPreview,
    this.lastTsMs,
    this.unread = 0,
    this.notifyMode = NotifyMode.all,
    this.mutedUntilMs,
    this.pinned = false,
    this.retentionDays,
    this.isSystem = false,
    this.markedUnread = false,
  });

  bool isMutedAt(int nowMs) => notifyMode == NotifyMode.muted && (mutedUntilMs == null || mutedUntilMs! > nowMs);
}

/// Stats for the 'System' section (the wardrive channel).
class SystemChannelStats {
  final Channel channel;
  final int pingsSent;
  final int? lastPingTsMs;
  final int heardFromOthers;
  final int? lastHeardTsMs;
  const SystemChannelStats({required this.channel, this.pingsSent = 0, this.lastPingTsMs, this.heardFromOthers = 0, this.lastHeardTsMs});
}

/// A node heard advertising (Discover list).
class AdvertSeen {
  final String radioId;
  final String publicKey;
  final ContactType? type;
  final String name;
  final double? lat;
  final double? lon;
  final int firstTsMs;
  final int lastTsMs;
  final int count;
  final int? pathLen;
  final double? snr;

  /// The advert's own timestamp (sender clock, epoch seconds). Adding the node to the radio must carry exactly this, or the
  /// radio's replay check (BaseChatMesh.cpp 133) would refuse the node's next real advert.
  final int? advertTs;

  /// The user said "not interested": hidden from New nodes nearby until restored.
  final bool ignored;
  const AdvertSeen({
    required this.radioId,
    required this.publicKey,
    this.type,
    required this.name,
    this.lat,
    this.lon,
    required this.firstTsMs,
    required this.lastTsMs,
    this.count = 1,
    this.pathLen,
    this.snr,
    this.advertTs,
    this.ignored = false,
  });
}

/// Dedupe key: first 16 bytes (32 hex) of SHA-256 over `convKey \0 tsSender \0 text`.
/// MeshCore has no message id (doc B section 3 item 9): channel frames carry the sender only as a text prefix and DM
/// frames a 6-byte key prefix, so (conversation, sender timestamp, text) is the identity. Retries of a DM carry the same
/// timestamp and text, so they collapse onto one row (changelog of the official app v1.4.1 does the same).
String dedupeKeyFor(String convKey, int tsSender, String text) {
  final d = c.sha256.convert(utf8.encode('$convKey\u0000$tsSender\u0000$text'));
  return d.toString().substring(0, 32);
}

/// Hex helpers (strict, lowercase).
final RegExp _hexRe = RegExp(r'^[0-9a-fA-F]*$');
bool isHex(String s, [int? length]) => _hexRe.hasMatch(s) && (length == null || s.length == length) && s.length.isEven;

String toHex(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

Uint8List fromHex(String hex) {
  if (!isHex(hex)) throw FormatException('not hex: ${hex.length > 16 ? '${hex.substring(0, 16)}...' : hex}');
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}
