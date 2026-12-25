import 'package:sqlite3/sqlite3.dart';

import '../models.dart';
import 'chat_database.dart';

class MessageCursor {
  final int tsLocalMs;
  final int seq;
  const MessageCursor(this.tsLocalMs, this.seq);
}

class MessagePage {
  /// Newest first.
  final List<ChatMessage> messages;

  /// Pass back to [MessageRepository.page] for the next older page; null when there are no older messages.
  final MessageCursor? next;
  const MessagePage(this.messages, this.next);
}

/// Messages, conversation rows (denormalised last message and unread count), search and deletion.
/// Every write that changes a conversation updates its row in the same call, so the list never scans messages.
class MessageRepository {
  final ChatDatabase db;
  MessageRepository(this.db);

  static const int previewChars = 120;

  late final PreparedStatement _insert = db.raw.prepare('''
INSERT OR IGNORE INTO messages(id, radio_id, conv_kind, conv_key, direction, sender_name, sender_prefix, ts_sender, ts_local_ms, text, snr, path_len,
  route, state, attempt, expected_ack, ack_ms, repeats_heard, fail_reason, dedupe_key, read, txt_type, rssi, path_hashes, hash_size, air_ms,
  history_id, filed, on_radio)
VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
''');

  late final PreparedStatement _upsertConv = db.raw.prepare('''
INSERT INTO conversations(conv_key, radio_id, kind, last_msg_id, last_ts_ms, last_preview, unread) VALUES (?,?,?,?,?,?,?)
ON CONFLICT(conv_key) DO UPDATE SET
  last_msg_id = CASE WHEN excluded.last_ts_ms >= coalesce(last_ts_ms, 0) THEN excluded.last_msg_id ELSE last_msg_id END,
  last_preview = CASE WHEN excluded.last_ts_ms >= coalesce(last_ts_ms, 0) THEN excluded.last_preview ELSE last_preview END,
  last_ts_ms = max(coalesce(last_ts_ms, 0), excluded.last_ts_ms),
  unread = unread + excluded.unread
''');

  static ChatMessage fromRow(Row r) => ChatMessage(
        id: r['id'] as String,
        seq: r['seq'] as int,
        radioId: r['radio_id'] as String,
        convKind: ConvKind.values.firstWhere((k) => k.name == r['conv_kind']),
        convKey: r['conv_key'] as String,
        direction: r['direction'] == 'out' ? Direction.outgoing : Direction.incoming,
        senderName: r['sender_name'] as String?,
        senderPrefix: r['sender_prefix'] as String?,
        tsSender: r['ts_sender'] as int,
        tsLocalMs: r['ts_local_ms'] as int,
        text: r['text'] as String,
        snr: (r['snr'] as num?)?.toDouble(),
        pathLen: r['path_len'] as int?,
        route: r['route'] == null ? null : Route.values.firstWhere((x) => x.name == r['route']),
        state: MessageState.values.firstWhere((s) => s.name == r['state'], orElse: () => MessageState.failed),
        attempt: r['attempt'] as int,
        expectedAck: r['expected_ack'] as int?,
        ackMs: r['ack_ms'] as int?,
        repeatsHeard: r['repeats_heard'] as int,
        failReason: r['fail_reason'] == null ? null : FailReason.values.firstWhere((x) => x.name == r['fail_reason'], orElse: () => FailReason.cancelled),
        dedupeKey: r['dedupe_key'] as String,
        read: (r['read'] as int) != 0,
        txtType: r['txt_type'] as int,
        rssi: r['rssi'] as int?,
        pathHashes: r['path_hashes'] as String?,
        hashSize: r['hash_size'] as int?,
        airMs: r['air_ms'] as int?,
        sentPath: r['sent_path'] as String?,
        sentHashSize: r['sent_hash_size'] as int?,
        historyId: r['history_id'] as int?,
        filed: FiledTime.values[(r['filed'] as int).clamp(0, FiledTime.values.length - 1)],
        onRadio: (r['on_radio'] as int) != 0,
      );

  // ------------------------------------------------------------- repeats (v4)

  /// Records one heard copy of message [messageId]. The same path heard again is not a new copy: returns false then.
  bool addRepeat(MessageRepeat x) {
    db.raw.execute(
        'INSERT OR IGNORE INTO message_repeats (message_id, heard_ms, path_hashes, hash_size, hops, snr, rssi) VALUES (?, ?, ?, ?, ?, ?, ?)',
        [x.messageId, x.heardMs, x.pathHashes, x.hashSize, x.hops, x.snr, x.rssi]);
    return db.raw.updatedRows > 0;
  }

  /// Every distinct copy of [messageId], first heard first.
  List<MessageRepeat> repeatsFor(String messageId) => db.raw
      .select('SELECT * FROM message_repeats WHERE message_id = ? ORDER BY heard_ms, id', [messageId])
      .map((r) => MessageRepeat(
            messageId: r['message_id'] as String,
            heardMs: r['heard_ms'] as int,
            pathHashes: r['path_hashes'] as String,
            hashSize: r['hash_size'] as int,
            hops: r['hops'] as int,
            snr: (r['snr'] as num?)?.toDouble(),
            rssi: r['rssi'] as int?,
          ))
      .toList();

  int repeatCount(String messageId) =>
      db.raw.select('SELECT count(*) AS n FROM message_repeats WHERE message_id = ?', [messageId]).first['n'] as int;

  /// The newest channel message in [convKey] (either direction) that a heard group text with this sender [tsSender] and
  /// on-air [airText] (`<name>: <body>`) is a copy of. Outgoing rows store the body without the name; incoming rows store
  /// the name and the body apart.
  ChatMessage? findChannelCopyTarget(String convKey, int tsSender, String airText) {
    final rows = db.raw.select('SELECT * FROM messages WHERE conv_key = ? AND ts_sender = ? ORDER BY seq DESC LIMIT 8', [convKey, tsSender]);
    for (final r in rows) {
      final m = fromRow(r);
      if (m.isOutgoing) {
        if (airText == m.text || airText.endsWith(': ${m.text}')) return m;
      } else {
        final name = m.senderName;
        if (airText == m.text || (name != null && airText == '$name: ${m.text}')) return m;
      }
    }
    return null;
  }

  /// Inserts [m] unless (radioId, dedupeKey) already exists. Returns true when a new row was written.
  /// The conversation row is updated in the same transaction.
  bool insert(ChatMessage m) {
    return db.transaction(() {
      _insert.execute([
        m.id, m.radioId, m.convKind.name, m.convKey, m.isOutgoing ? 'out' : 'in', m.senderName, m.senderPrefix, m.tsSender, m.tsLocalMs, m.text,
        m.snr, m.pathLen, m.route?.name, m.state.name, m.attempt, m.expectedAck, m.ackMs, m.repeatsHeard, m.failReason?.name, m.dedupeKey,
        m.read ? 1 : 0, m.txtType, m.rssi, m.pathHashes, m.hashSize, m.airMs, m.historyId, m.filed.index, m.onRadio ? 1 : 0,
      ]);
      if (db.raw.updatedRows == 0) return false;
      // The message exists again (an Undo, a restore, a new send): it is no longer one the person deleted.
      db.raw.execute('DELETE FROM deleted_messages WHERE radio_id = ? AND dedupe_key = ?', [m.radioId, m.dedupeKey]);
      final preview = m.text.length > previewChars ? m.text.substring(0, previewChars) : m.text;
      _upsertConv.execute([m.convKey, m.radioId, m.convKind.name, m.id, m.tsLocalMs, preview, m.read ? 0 : 1]);
      return true;
    });
  }

  /// [insert] for a message that came from the radio: false, and nothing written, when the person deleted this message
  /// (same radio, conversation, sender time and text) in the last [deletedKeepDays] days. A sender's next try, the radio
  /// handing a message out again after a dropped link, or a late channel copy must not bring a deleted message back.
  bool insertInbound(ChatMessage m) => db.transaction(() => isDeleted(m.radioId, m.dedupeKey) ? false : insert(m));

  /// True when the person deleted the message with this key (and it has not come back through Undo or a restore).
  bool isDeleted(String radioId, String dedupeKey) =>
      db.raw.select('SELECT 1 FROM deleted_messages WHERE radio_id = ? AND dedupe_key = ? LIMIT 1', [radioId, dedupeKey]).isNotEmpty;

  /// How long a deleted message's key is kept. Every re-delivery path (sender retries, the radio inbox after a dropped
  /// link, room catch-up) happens within hours; a month is generous.
  static const int deletedKeepDays = 30;

  /// Forgets deleted-message keys older than [cutoffMs]. Returns how many were forgotten.
  int pruneDeleted(int cutoffMs) {
    db.raw.execute('DELETE FROM deleted_messages WHERE deleted_ms < ?', [cutoffMs]);
    return db.raw.updatedRows;
  }

  int get deletedCount => db.raw.select('SELECT count(*) AS n FROM deleted_messages').first['n'] as int;

  void _remember(String where, List<Object?> args, int nowMs) => db.raw.execute(
      'INSERT OR REPLACE INTO deleted_messages(radio_id, dedupe_key, deleted_ms) SELECT radio_id, dedupe_key, ? FROM messages WHERE $where',
      [nowMs, ...args]);

  ChatMessage? get(String id) {
    final r = db.raw.select('SELECT * FROM messages WHERE id = ?', [id]);
    return r.isEmpty ? null : fromRow(r.first);
  }

  bool existsDedupe(String radioId, String dedupeKey) =>
      db.raw.select('SELECT 1 FROM messages WHERE radio_id = ? AND dedupe_key = ? LIMIT 1', [radioId, dedupeKey]).isNotEmpty;

  /// Keyset paging, newest first. Cost is independent of how deep the page is.
  MessagePage page(String convKey, {MessageCursor? before, int limit = 50}) {
    final lim = limit.clamp(1, 500);
    final rows = before == null
        ? db.raw.select('SELECT * FROM messages WHERE conv_key = ? ORDER BY ts_local_ms DESC, seq DESC LIMIT ?', [convKey, lim + 1])
        : db.raw.select(
            'SELECT * FROM messages WHERE conv_key = ? AND (ts_local_ms < ? OR (ts_local_ms = ? AND seq < ?)) ORDER BY ts_local_ms DESC, seq DESC LIMIT ?',
            [convKey, before.tsLocalMs, before.tsLocalMs, before.seq, lim + 1]);
    final list = rows.take(lim).map(fromRow).toList();
    final more = rows.length > lim;
    return MessagePage(list, more ? MessageCursor(list.last.tsLocalMs, list.last.seq) : null);
  }

  /// A window of [before] older and [after] newer messages around [anchorId] (newest first, like [page]), for opening a
  /// conversation on a search hit. [MessagePage.next] pages further back from the oldest returned message; [newerCursor]
  /// is true when messages newer than the window exist (the caller then reloads the normal page when it scrolls down).
  /// Null when the message is not in [convKey].
  ({MessagePage page, bool hasNewer})? pageAround(String convKey, String anchorId, {int before = 20, int after = 20}) {
    final a = db.raw.select('SELECT ts_local_ms, seq FROM messages WHERE id = ? AND conv_key = ?', [anchorId, convKey]);
    if (a.isEmpty) return null;
    final ts = a.first['ts_local_ms'] as int;
    final seq = a.first['seq'] as int;
    final newer = db.raw
        .select('SELECT * FROM messages WHERE conv_key = ? AND (ts_local_ms > ? OR (ts_local_ms = ? AND seq > ?)) ORDER BY ts_local_ms ASC, seq ASC LIMIT ?',
            [convKey, ts, ts, seq, after + 1])
        .toList();
    final hasNewer = newer.length > after;
    final newerList = newer.take(after).map(fromRow).toList().reversed.toList(); // newest first
    final older = db.raw.select(
        'SELECT * FROM messages WHERE conv_key = ? AND (ts_local_ms < ? OR (ts_local_ms = ? AND seq <= ?)) ORDER BY ts_local_ms DESC, seq DESC LIMIT ?',
        [convKey, ts, ts, seq, before + 2]);
    final olderList = older.take(before + 1).map(fromRow).toList(); // includes the anchor itself
    final more = older.length > before + 1;
    final all = [...newerList, ...olderList];
    return (page: MessagePage(all, more ? MessageCursor(olderList.last.tsLocalMs, olderList.last.seq) : null), hasNewer: hasNewer);
  }

  /// Updates delivery fields of one message. Only passed fields change.
  void update(String id,
      {MessageState? state,
      int? attempt,
      Route? route,
      int? expectedAck,
      int? ackMs,
      int? repeatsHeard,
      FailReason? failReason,
      bool clearFailReason = false,
      String? sentPath,
      int? sentHashSize,
      bool clearSentPath = false}) {
    final sets = <String>[];
    final args = <Object?>[];
    void add(String col, Object? v) {
      sets.add('$col = ?');
      args.add(v);
    }

    if (state != null) add('state', state.name);
    // A new failure is news for the Chats row's red disc until the person sees its chat.
    if (state == MessageState.failed) add('failure_seen', 0);
    if (attempt != null) add('attempt', attempt);
    if (route != null) add('route', route.name);
    if (expectedAck != null) add('expected_ack', expectedAck);
    if (ackMs != null) add('ack_ms', ackMs);
    if (repeatsHeard != null) add('repeats_heard', repeatsHeard);
    if (failReason != null) add('fail_reason', failReason.name);
    if (clearFailReason) add('fail_reason', null);
    if (sentPath != null) add('sent_path', sentPath);
    if (sentHashSize != null) add('sent_hash_size', sentHashSize);
    if (clearSentPath) {
      add('sent_path', null);
      add('sent_hash_size', null);
    }
    if (sets.isEmpty) return;
    args.add(id);
    db.raw.execute('UPDATE messages SET ${sets.join(', ')} WHERE id = ?', args);
  }

  /// A session may stamp its own timestamp when it sends; adopt it so echo matching and receivers agree.
  /// If the new dedupe key is taken (cannot happen in practice) the old one is kept.
  void retimestamp(String id, int tsSender, String dedupeKey) {
    db.raw.execute('UPDATE OR IGNORE messages SET ts_sender = ?, dedupe_key = ? WHERE id = ?', [tsSender, dedupeKey, id]);
  }

  /// Newest outgoing channel message in [convKey] with this sender timestamp and text (to attach a heard-repeat).
  ChatMessage? findOutgoing(String convKey, int tsSender, String text) {
    final r = db.raw.select(
        "SELECT * FROM messages WHERE conv_key = ? AND direction = 'out' AND ts_sender = ? AND text = ? ORDER BY seq DESC LIMIT 1", [convKey, tsSender, text]);
    return r.isEmpty ? null : fromRow(r.first);
  }

  // ------------------------------------------------------------- the radio's history (v9)

  static String _dir(Direction d) => d == Direction.outgoing ? 'out' : 'in';

  List<ChatMessage> _where(String where, List<Object?> args) => db.raw.select('SELECT * FROM messages WHERE $where', args).map(fromRow).toList();

  ChatMessage? byHistoryId(String radioId, int historyId) => _where('radio_id = ? AND history_id = ? LIMIT 1', [radioId, historyId]).firstOrNull;

  /// Messages of one conversation and direction with this sender time and text, oldest first.
  List<ChatMessage> sameContent(String radioId, String convKey, Direction d, int tsSender, String text) =>
      _where('conv_key = ? AND ts_sender = ? AND radio_id = ? AND direction = ? AND text = ? ORDER BY seq', [convKey, tsSender, radioId, _dir(d), text]);

  /// Messages of one conversation and direction with this text, filed within [windowMs] of [aroundMs], nearest first.
  List<ChatMessage> sameTextNear(String radioId, String convKey, Direction d, String text, int aroundMs, int windowMs) => _where(
      'conv_key = ? AND ts_local_ms BETWEEN ? AND ? AND radio_id = ? AND direction = ? AND text = ? ORDER BY abs(ts_local_ms - ?)',
      [convKey, aroundMs - windowMs, aroundMs + windowMs, radioId, _dir(d), text, aroundMs]);

  /// The own message one of whose tries went out with sender time [tsSender] ("Send again" gives a message a new one).
  ChatMessage? byTryTimestamp(String radioId, String convKey, int tsSender, String text) => _where(
      "conv_key = ? AND radio_id = ? AND direction = 'out' AND text = ? AND id IN (SELECT message_id FROM delivery_attempts WHERE ts_sender = ?) LIMIT 1",
      [convKey, radioId, text, tsSender]).firstOrNull;

  /// The newest longer sender name in [convKey] that starts with [cut] (the radio's history cuts long names), or null.
  String? longerSenderName(String convKey, String cut) {
    final r = db.raw.select(
        'SELECT sender_name FROM messages WHERE conv_key = ? AND length(sender_name) > length(?) AND substr(sender_name, 1, length(?)) = ? ORDER BY seq DESC LIMIT 1',
        [convKey, cut, cut, cut]);
    return r.isEmpty ? null : r.first['sender_name'] as String;
  }

  void setHistoryId(String id, int historyId) => db.raw.execute('UPDATE messages SET history_id = ? WHERE id = ?', [historyId, id]);

  /// Moves a message to another time. The caller rebuilds the conversation row.
  /// The newest message that came in over a live link to [radioId] (rooms aside: they send old posts), unix ms.
  int? lastLiveMs(String radioId) => db.raw.select(
      'SELECT MAX(ts_local_ms) AS t FROM messages WHERE radio_id = ? AND direction = ? AND filed = ? AND conv_kind != ?',
      [radioId, _dir(Direction.incoming), FiledTime.phone.index, ConvKind.room.name]).first['t'] as int?;

  void setFiledTime(String id, int tsLocalMs, FiledTime filed) =>
      db.raw.execute('UPDATE messages SET ts_local_ms = ?, filed = ? WHERE id = ?', [tsLocalMs, filed.index, id]);

  void setSenderName(String id, String name) => db.raw.execute('UPDATE messages SET sender_name = ? WHERE id = ?', [name, id]);

  /// The person sent a message of the radio's history again from this phone: from now on it is this phone's own.
  void takeOver(String id) => db.raw.execute('UPDATE messages SET on_radio = 0, filed = 0, history_id = NULL WHERE id = ?', [id]);

  /// Marks one message read. The caller rebuilds the conversation row.
  void setRead(String id) => db.raw.execute('UPDATE messages SET read = 1 WHERE id = ?', [id]);

  /// The newest [limit] messages of [radioId], newest first.
  List<ChatMessage> newestOf(String radioId, int limit) => _where('radio_id = ? ORDER BY ts_local_ms DESC, seq DESC LIMIT ?', [radioId, limit]);

  /// The number of the last row written.
  int lastSeq() => db.raw.select('SELECT max(seq) AS n FROM messages').first['n'] as int? ?? 0;

  /// The radio started a new history: its record ids mean nothing any more.
  void forgetHistoryIds(String radioId) => db.raw.execute('UPDATE messages SET history_id = NULL WHERE radio_id = ? AND history_id IS NOT NULL', [radioId]);

  /// Per conversation, the newest history record up to which everything received is read on the phone.
  Map<String, int> historyReadUpTo(String radioId) => {
        for (final r in db.raw.select('SELECT m.conv_key k, max(m.history_id) h FROM messages m '
            "WHERE m.radio_id = ? AND m.history_id IS NOT NULL AND m.direction = 'in' AND m.read = 1 "
            "AND NOT EXISTS (SELECT 1 FROM messages u WHERE u.conv_key = m.conv_key AND u.radio_id = m.radio_id AND u.direction = 'in' AND u.read = 0 "
            'AND u.history_id < m.history_id) GROUP BY m.conv_key', [radioId]))
          r['k'] as String: r['h'] as int,
      };

  /// The person saw [convKey]'s failed messages (its chat is open): the Chats row's red disc goes. True when one changed.
  bool markFailuresSeen(String convKey) {
    db.raw.execute('UPDATE messages SET failure_seen = 1 WHERE conv_key = ? AND failure_seen = 0', [convKey]);
    return db.raw.updatedRows > 0;
  }

  /// Conversations with a failed own message the person has not seen yet (the red disc on the Chats row).
  Set<String> unseenFailures() => {
        for (final r in db.raw.select("SELECT DISTINCT conv_key FROM messages WHERE direction = 'out' AND state = 'failed' AND failure_seen = 0 AND (fail_reason IS NULL OR fail_reason != 'cancelled')"))
          r['conv_key'] as String,
      };

  List<ChatMessage> byState(Iterable<MessageState> states, {int limit = 1000}) {
    final marks = List.filled(states.length, '?').join(',');
    return db.raw
        .select("SELECT * FROM messages WHERE direction = 'out' AND state IN ($marks) ORDER BY seq LIMIT ?", [...states.map((s) => s.name), limit])
        .map(fromRow)
        .toList();
  }

  // ------------------------------------------------------------------ conversations

  void ensureConversation(String convKey, String radioId) {
    final kind = ConvKey.kindOf(convKey);
    if (kind == null) throw ArgumentError('bad conversation key $convKey');
    db.raw.execute('INSERT OR IGNORE INTO conversations(conv_key, radio_id, kind) VALUES (?,?,?)', [convKey, radioId, kind.name]);
  }

  static const String _listSql = '''
SELECT cv.*,
  CASE WHEN cv.kind = 'channel' THEN (SELECT name FROM channels WHERE 'c:' || id = cv.conv_key)
       ELSE coalesce((SELECT coalesce(nullif(custom_name, ''), name) FROM contacts WHERE radio_id = cv.radio_id AND substr(pubkey, 1, 12) = substr(cv.conv_key, 3) LIMIT 1), cv.last_name) END AS title,
  (SELECT kind FROM channels WHERE 'c:' || id = cv.conv_key) AS channel_kind,
  (SELECT count(*) FROM messages m WHERE m.conv_key = cv.conv_key AND m.read = 0 AND m.direction = 'in') AS unread_live
FROM conversations cv
''';

  /// A chat belongs to the radio it began on and to every radio with a message in it: the same person or room reached
  /// over two radios is one chat, shown and counted on both. Takes the radio id twice.
  static const String _onRadio = '(cv.radio_id = ? OR EXISTS (SELECT 1 FROM messages mr WHERE mr.conv_key = cv.conv_key AND mr.radio_id = ?))';

  static ConversationSummary _summary(Row r) {
    final key = r['conv_key'] as String;
    final kind = ConvKind.values.firstWhere((k) => k.name == r['kind']);
    return ConversationSummary(
      key: key,
      kind: kind,
      radioId: r['radio_id'] as String,
      title: (r['title'] as String?) ?? (kind == ConvKind.channel ? 'Channel ${ConvKey.body(key)}' : ConvKey.body(key).substring(0, 6).toUpperCase()),
      lastPreview: r['last_preview'] as String?,
      lastTsMs: r['last_ts_ms'] as int?,
      unread: (r['unread_live'] as int?) ?? (r['unread'] as int),
      notifyMode: NotifyMode.values.firstWhere((n) => n.name == r['notify_mode'], orElse: () => NotifyMode.all),
      mutedUntilMs: r['muted_until_ms'] as int?,
      pinned: (r['pinned'] as int) != 0,
      retentionDays: r['retention_days'] as int?,
      isSystem: r['channel_kind'] == 'system',
      markedUnread: ((r['marked_unread'] as int?) ?? 0) != 0,
    );
  }

  /// Conversation list: pinned first, then newest. System (wardrive) conversations are excluded unless asked for.
  /// Conversations with no messages are included only when [includeEmpty] (e.g. a muted contact with no history).
  List<ConversationSummary> conversations({String? radioId, bool includeSystem = false, bool includeEmpty = false}) {
    final all = db.raw
        .select('$_listSql ${radioId == null ? '' : 'WHERE $_onRadio'} ORDER BY cv.pinned DESC, coalesce(cv.last_ts_ms, 0) DESC', [?radioId, ?radioId])
        .map(_summary)
        .where((c) => (includeSystem || !c.isSystem) && (includeEmpty || c.lastTsMs != null));
    return all.toList();
  }

  ConversationSummary? conversation(String convKey) {
    final r = db.raw.select('$_listSql WHERE cv.conv_key = ?', [convKey]);
    return r.isEmpty ? null : _summary(r.first);
  }

  /// The conversations a badge may count (Andy, Nov 8 2026: the badge showed 17 with nothing unread in the list).
  /// The SAME rules as the Chats list: only the radio whose list is on screen ([radioId]; null = every radio, tests and
  /// the backup tools only), never muted (while muted), system or blocked-contact conversations. The unread figure is
  /// counted from the messages themselves (incoming, not read), so a stale denormalised counter can never inflate it.
  static const String _countable = '''
FROM conversations cv
WHERE (? IS NULL OR $_onRadio)
  AND NOT (cv.notify_mode = 'muted' AND (cv.muted_until_ms IS NULL OR cv.muted_until_ms > ?))
  AND NOT EXISTS (SELECT 1 FROM channels ch WHERE 'c:' || ch.id = cv.conv_key AND ch.kind = 'system')
  AND NOT EXISTS (SELECT 1 FROM contacts ct WHERE cv.kind <> 'channel' AND ct.radio_id = cv.radio_id AND ct.blocked = 1
                  AND substr(ct.pubkey, 1, 12) = substr(cv.conv_key, 3))
''';
  static const String _liveUnread = "(SELECT count(*) FROM messages m WHERE m.conv_key = cv.conv_key AND m.read = 0 AND m.direction = 'in')";

  /// Badge value: number of conversations with unread messages (or marked unread) the list would show for [radioId].
  int unreadConversationCount({String? radioId, required int nowMs}) {
    final r = db.raw.select('SELECT count(*) c $_countable AND ($_liveUnread > 0 OR cv.marked_unread = 1)', [radioId, radioId, radioId, nowMs]);
    return r.first['c'] as int;
  }

  /// Badge value of the Chat tab (D19): unread MESSAGES in the conversations the list shows for [radioId]; a conversation
  /// marked unread with nothing unread counts one.
  ///
  /// A channel set to "Mentions only" counts only unread messages that mention [selfName] (`@[name]`), as MeshCore One
  /// (PersistenceStore+Metadata); with no name known it counts none.
  int unreadMessageCount({String? radioId, required int nowMs, String? selfName}) {
    final mention = selfName == null || selfName.trim().isEmpty ? null : '@[${selfName.trim()}]';
    final r = db.raw.select(
        'SELECT coalesce(sum(CASE WHEN u > 0 THEN u WHEN mu = 1 THEN 1 ELSE 0 END), 0) c '
        "FROM (SELECT CASE WHEN cv.notify_mode = 'mentionsOnly' AND cv.kind = 'channel' "
        "THEN (SELECT count(*) FROM messages m WHERE m.conv_key = cv.conv_key AND m.read = 0 AND m.direction = 'in' "
        'AND ? IS NOT NULL AND instr(lower(m.text), lower(?)) > 0) '
        'ELSE $_liveUnread END AS u, cv.marked_unread AS mu $_countable)',
        [mention, mention, radioId, radioId, radioId, nowMs]);
    return (r.first['c'] as num).toInt();
  }

  /// Conversations with an unread message that mentions [selfName] (the "@" disc on the Chats row).
  Set<String> unreadMentionKeys(String? selfName) {
    if (selfName == null || selfName.trim().isEmpty) return const {};
    return {
      for (final r in db.raw.select(
          "SELECT DISTINCT conv_key FROM messages WHERE read = 0 AND direction = 'in' AND instr(lower(text), lower(?)) > 0", ['@[${selfName.trim()}]']))
        r['conv_key'] as String,
    };
  }

  /// The newest message of [convKey] that is not an own reaction, for the Chats row preview (MeshCore One skips own sent
  /// reactions there).
  ChatMessage? newestNotOwnReaction(String convKey, bool Function(String text) isReaction) {
    for (final r in db.raw.select('SELECT * FROM messages WHERE conv_key = ? ORDER BY ts_local_ms DESC, seq DESC LIMIT 20', [convKey])) {
      final m = fromRow(r);
      if (m.isOutgoing && isReaction(m.text)) continue;
      return m;
    }
    return null;
  }

  /// Direction, state and sender of the newest message of every conversation (the Chats list glyph and channel prefix).
  Map<String, ({Direction direction, MessageState state, String? senderName})> lastMessages() {
    final out = <String, ({Direction direction, MessageState state, String? senderName})>{};
    for (final r in db.raw.select('''
SELECT cv.conv_key k, m.direction d, m.state s, m.sender_name n FROM conversations cv JOIN messages m ON m.id = cv.last_msg_id
''')) {
      out[r['k'] as String] = (
        direction: r['d'] == 'out' ? Direction.outgoing : Direction.incoming,
        state: MessageState.values.firstWhere((x) => x.name == r['s'], orElse: () => MessageState.received),
        senderName: r['n'] as String?,
      );
    }
    return out;
  }

  int unreadCount(String convKey) {
    final r = db.raw.select('SELECT unread FROM conversations WHERE conv_key = ?', [convKey]);
    return r.isEmpty ? 0 : r.first['unread'] as int;
  }

  /// Marks every message in the conversation read. Returns how many changed.
  int markConversationRead(String convKey) => db.transaction(() {
        db.raw.execute('UPDATE messages SET read = 1 WHERE conv_key = ? AND read = 0', [convKey]);
        final n = db.raw.updatedRows;
        db.raw.execute('UPDATE messages SET failure_seen = 1 WHERE conv_key = ? AND failure_seen = 0', [convKey]);
        db.raw.execute('UPDATE conversations SET unread = 0, marked_unread = 0 WHERE conv_key = ?', [convKey]);
        return n;
      });

  /// "Mark all as read" for the radio whose list is on screen: every incoming message read, every mark cleared.
  /// Returns the conversations that changed.
  List<String> markAllRead(String radioId) => db.transaction(() {
        final keys = db.raw
            .select("SELECT conv_key FROM conversations cv WHERE $_onRadio AND (marked_unread = 1 OR EXISTS (SELECT 1 FROM messages m WHERE m.conv_key = cv.conv_key AND m.read = 0))", [radioId, radioId])
            .map((r) => r['conv_key'] as String)
            .toList();
        for (final k in keys) {
          db.raw.execute('UPDATE messages SET read = 1 WHERE conv_key = ? AND read = 0', [k]);
          db.raw.execute('UPDATE conversations SET unread = 0, marked_unread = 0 WHERE conv_key = ?', [k]);
        }
        return keys;
      });

  /// Manual "Mark unread" (swipe / menu). Opening the conversation clears it again ([markConversationRead]).
  void setMarkedUnread(String convKey, String radioId, bool marked) {
    ensureConversation(convKey, radioId);
    db.raw.execute('UPDATE conversations SET marked_unread = ? WHERE conv_key = ?', [marked ? 1 : 0, convKey]);
  }

  void setNotify(String convKey, String radioId, NotifyMode mode, {int? mutedUntilMs}) {
    ensureConversation(convKey, radioId);
    db.raw.execute('UPDATE conversations SET notify_mode = ?, muted_until_ms = ? WHERE conv_key = ?',
        [mode.name, mode == NotifyMode.muted ? mutedUntilMs : null, convKey]);
  }

  void setPinned(String convKey, String radioId, bool pinned) {
    ensureConversation(convKey, radioId);
    db.raw.execute('UPDATE conversations SET pinned = ? WHERE conv_key = ?', [pinned ? 1 : 0, convKey]);
  }

  void setRetentionDays(String convKey, String radioId, int? days) {
    ensureConversation(convKey, radioId);
    db.raw.execute('UPDATE conversations SET retention_days = ? WHERE conv_key = ?', [days, convKey]);
  }

  /// Recomputes last message and unread from the messages table (after deletes, or as a repair).
  void rebuildConversation(String convKey) {
    final last = db.raw.select('SELECT id, ts_local_ms, text FROM messages WHERE conv_key = ? ORDER BY ts_local_ms DESC, seq DESC LIMIT 1', [convKey]);
    final unread = db.raw.select("SELECT count(*) c FROM messages WHERE conv_key = ? AND read = 0 AND direction = 'in'", [convKey]).first['c'] as int;
    if (last.isEmpty) {
      db.raw.execute('UPDATE conversations SET last_msg_id = NULL, last_ts_ms = NULL, last_preview = NULL, unread = 0 WHERE conv_key = ?', [convKey]);
    } else {
      final t = last.first['text'] as String;
      db.raw.execute('UPDATE conversations SET last_msg_id = ?, last_ts_ms = ?, last_preview = ?, unread = ? WHERE conv_key = ?',
          [last.first['id'], last.first['ts_local_ms'], t.length > previewChars ? t.substring(0, previewChars) : t, unread, convKey]);
    }
  }

  void rebuildAllConversations() {
    db.transaction(() {
      for (final r in db.raw.select('SELECT conv_key FROM conversations')) {
        rebuildConversation(r['conv_key'] as String);
      }
    });
  }

  // ------------------------------------------------------------------ deletion

  /// Deletes every message of the conversation (keeps mute/pin settings). Pending outgoing messages are removed from the outbox too.
  int deleteHistory(String convKey, {int? nowMs}) => db.transaction(() {
        _dropOutboxFor("conv_key = ?", [convKey]);
        _remember('conv_key = ?', [convKey], nowMs ?? DateTime.now().millisecondsSinceEpoch);
        db.raw.execute('DELETE FROM messages WHERE conv_key = ?', [convKey]);
        final n = db.raw.updatedRows;
        rebuildConversation(convKey);
        return n;
      });

  /// Deletes one message (and its outbox entry and attempts). Returns false if it did not exist.
  bool deleteMessage(String id, {int? nowMs}) => deleteMessages([id], nowMs: nowMs) == 1;

  /// Deletes several messages in one transaction (Select > Delete). Each is remembered as deleted ([insertInbound]).
  /// Returns how many existed.
  int deleteMessages(Iterable<String> ids, {int? nowMs}) => db.transaction(() {
        final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
        final convs = <String>{};
        var n = 0;
        for (final id in ids.toSet()) {
          final m = get(id);
          if (m == null) continue;
          _dropOutboxFor('id = ?', [id]);
          _remember('id = ?', [id], now);
          db.raw.execute('DELETE FROM messages WHERE id = ?', [id]);
          convs.add(m.convKey);
          n++;
        }
        for (final c in convs) {
          rebuildConversation(c);
        }
        return n;
      });

  /// Deletes the conversation completely: messages, draft and settings.
  int deleteConversation(String convKey, {int? nowMs}) => db.transaction(() {
        final n = deleteHistory(convKey, nowMs: nowMs);
        db.raw.execute('DELETE FROM conversations WHERE conv_key = ?', [convKey]);
        db.raw.execute('DELETE FROM drafts WHERE conv_key = ?', [convKey]);
        return n;
      });

  /// Deletes messages older than [cutoffMs] (local time) in one conversation. Pending sends are never deleted.
  int deleteOlderThan(String convKey, int cutoffMs) => db.transaction(() {
        db.raw.execute("DELETE FROM messages WHERE conv_key = ? AND ts_local_ms < ? AND state NOT IN ('queued','sending','retrying')", [convKey, cutoffMs]);
        final n = db.raw.updatedRows;
        if (n > 0) rebuildConversation(convKey);
        return n;
      });

  /// Keeps only the newest [keep] messages of a conversation (used to bound system-channel traffic).
  int pruneToNewest(String convKey, int keep) => db.transaction(() {
        db.raw.execute('''
DELETE FROM messages WHERE conv_key = ? AND seq NOT IN (SELECT seq FROM messages WHERE conv_key = ? ORDER BY ts_local_ms DESC, seq DESC LIMIT ?)
  AND state NOT IN ('queued','sending','retrying')
''', [convKey, convKey, keep]);
        final n = db.raw.updatedRows;
        if (n > 0) rebuildConversation(convKey);
        return n;
      });

  void _dropOutboxFor(String where, List<Object?> args) {
    db.raw.execute('DELETE FROM outbox WHERE message_id IN (SELECT id FROM messages WHERE $where)', args);
    db.raw.execute('DELETE FROM delivery_attempts WHERE message_id IN (SELECT id FROM messages WHERE $where)', args);
  }

  /// Removes everything chat knows about messages (history of all conversations).
  void deleteAllHistory() => db.transaction(() {
        db.raw.execute('DELETE FROM outbox');
        db.raw.execute('DELETE FROM delivery_attempts');
        db.raw.execute('DELETE FROM messages');
        rebuildAllConversations();
      });

  int count({String? convKey}) =>
      (convKey == null ? db.raw.select('SELECT count(*) c FROM messages') : db.raw.select('SELECT count(*) c FROM messages WHERE conv_key = ?', [convKey])).first['c'] as int;

  // ------------------------------------------------------------------ search

  static String _likeEscape(String s) => s.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');

  /// Substring search, case-insensitive, diacritics folded, any script. Terms are AND-ed. Terms of 3+ characters use the
  /// FTS5 trigram index; shorter terms use LIKE (ASCII case-insensitive). Never throws on odd input: quotes, operators and
  /// control characters are neutralised. System (wardrive) traffic is excluded unless [includeSystem].
  List<ChatMessage> search(String query, {String? convKey, int limit = 50, int offset = 0, bool includeSystem = false}) {
    final terms = query.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ').split(RegExp(r'\s+')).where((t) => t.isNotEmpty).take(8).toList();
    if (terms.isEmpty) return const [];
    final fts = terms.where((t) => t.runes.length >= 3).toList();
    final like = terms.where((t) => t.runes.length < 3).toList();
    final where = <String>[];
    final args = <Object?>[];
    if (fts.isNotEmpty) {
      where.add('m.seq IN (SELECT rowid FROM fts_messages WHERE fts_messages MATCH ?)');
      args.add(fts.map((t) => '"${t.replaceAll('"', '""')}"').join(' '));
    }
    for (final t in like) {
      where.add("(m.text LIKE ? ESCAPE '\\' OR coalesce(m.sender_name, '') LIKE ? ESCAPE '\\')");
      final p = '%${_likeEscape(t)}%';
      args..add(p)..add(p);
    }
    if (convKey != null) {
      where.add('m.conv_key = ?');
      args.add(convKey);
    }
    if (!includeSystem) where.add("NOT EXISTS (SELECT 1 FROM channels ch WHERE 'c:' || ch.id = m.conv_key AND ch.kind = 'system')");
    args..add(limit.clamp(1, 500))..add(offset < 0 ? 0 : offset);
    return db.raw
        .select('SELECT m.* FROM messages m WHERE ${where.join(' AND ')} ORDER BY m.ts_local_ms DESC, m.seq DESC LIMIT ? OFFSET ?', args)
        .map(fromRow)
        .toList();
  }

  /// All messages for export, oldest first, in chunks so memory stays bounded.
  Iterable<ChatMessage> allForExport({int chunk = 1000}) sync* {
    var after = 0;
    while (true) {
      final rows = db.raw.select('SELECT * FROM messages WHERE seq > ? ORDER BY seq LIMIT ?', [after, chunk]);
      if (rows.isEmpty) return;
      for (final r in rows) {
        yield fromRow(r);
      }
      after = rows.last['seq'] as int;
    }
  }
}
