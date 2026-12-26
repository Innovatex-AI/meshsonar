// ConversationRow: the pure-Dart row model of the Chats list (messaging plan r2, 4.1; MeshCore One's conversation list).
// Everything the list draws is decided here, once per change, from plain data; the widget only paints it. No Flutter
// imports.
//
//   * one list: people, channels and rooms (the wardrive System channel is not a chat; it lives in Tools);
//   * sources: conversation summaries (those with history), the joined channels (listed even with no messages yet),
//     contacts (for the avatar kind) and drafts (a chat with a draft is listed even before its first message; the draft is
//     not shown on the row, as MeshCore One);
//   * order: pinned first, then newest first (title, then key, break ties so the order never shuffles);
//   * the row: avatar, name, mute mark, time; the last message text (an own reaction is skipped), the red disc for a
//     failed send not seen yet, the "@" disc for an unread mention, the unread count;
//   * badge: unread MESSAGES of unmuted, non-system conversations (D19), summed by [unreadMessageTotal].
import 'reactions.dart' show reactionReadable;
import '../core/meshtrack/mt_wire.dart' show mtReadable;
import 'mesh_links.dart' show withMeshLinkNames;
import 'models.dart';

/// What the avatar and its small type badge show.
enum RowKind { person, repeater, sensor, room, publicChannel, hashtagChannel, privateChannel, system }

/// The Chats filter (MeshCore One ChatFilter): All, Unread (muted chats left out), DMs, Channels, Rooms.
enum ChatFilter { all, unread, dms, channels, rooms }

/// The last message of a conversation, as far as the list cares.
class LastMessageInfo {
  final Direction direction;
  final MessageState state;
  final String? senderName;
  const LastMessageInfo({required this.direction, required this.state, this.senderName});
}

class ConversationRow {
  final String key;
  final ConvKind convKind;
  final RowKind kind;
  final String title;

  /// Key the avatar colour is derived from (the contact's public key, or the channel's local id).
  final String avatarSeed;
  final int? lastTsMs;

  /// The last message text (empty: "No messages yet").
  final String preview;
  final bool hasDraft;
  final int unread;

  /// The chat has a failed own message the person has not seen (the red disc).
  final bool failedUnseen;

  /// An unread message mentions this radio (the "@" disc).
  final bool mentionUnread;

  /// All, mentions only (channels) or muted.
  final NotifyMode notifyMode;

  /// Unread because the person chose "Mark unread" (shows as one unread; [unread] is then at least 1).
  final bool markedUnread;
  final bool muted;
  final bool pinned;
  final bool isSystem;

  /// A channel that only lives on the phone (evicted from the radio).
  final bool offRadio;
  final bool hasHistory;
  final int? channelId;
  final String? contactKey;

  const ConversationRow({
    required this.key,
    required this.convKind,
    required this.kind,
    required this.title,
    required this.avatarSeed,
    this.lastTsMs,
    this.preview = '',
    this.hasDraft = false,
    this.unread = 0,
    this.failedUnseen = false,
    this.mentionUnread = false,
    this.notifyMode = NotifyMode.all,
    this.markedUnread = false,
    this.muted = false,
    this.pinned = false,
    this.isSystem = false,
    this.offRadio = false,
    this.hasHistory = false,
    this.channelId,
    this.contactKey,
  });

  bool get isChannel => convKind == ConvKind.channel;
  bool get isRoom => convKind == ConvKind.room;
  bool get mentionsOnly => notifyMode == NotifyMode.mentionsOnly && !muted;

  /// Counts toward the tab badge.
  bool get countsForBadge => !muted && !isSystem && unread > 0;

  /// The unread count is drawn in the accent colour (notifications All) or grey (muted, mentions only).
  bool get loudUnread => !muted && !mentionsOnly;

  /// Whether this row is shown under [f].
  bool shownUnder(ChatFilter f) => switch (f) {
        ChatFilter.all => true,
        ChatFilter.unread => unread > 0 && !muted,
        ChatFilter.dms => convKind == ConvKind.dm,
        ChatFilter.channels => isChannel,
        ChatFilter.rooms => isRoom,
      };
}

RowKind _kindOfContact(ContactType t) => switch (t) {
      ContactType.companion => RowKind.person,
      ContactType.repeater => RowKind.repeater,
      ContactType.room => RowKind.room,
      ContactType.sensor => RowKind.sensor,
    };

RowKind _kindOfChannel(Channel c) => switch (c.kind) {
      ChannelKind.public => RowKind.publicChannel,
      ChannelKind.hashtag => RowKind.hashtagChannel,
      ChannelKind.private => RowKind.privateChannel,
      ChannelKind.system => RowKind.system,
    };

/// Builds the Chats list. [summaries] must include system conversations if they should appear in the System group.
List<ConversationRow> buildConversationRows({
  required Iterable<ConversationSummary> summaries,
  required Iterable<Channel> channels,
  required Iterable<Contact> contacts,
  required Map<String, LastMessageInfo> lastMessages,
  required Map<String, String> drafts,
  required int nowMs,
  Set<String> failedUnseen = const {},
  Set<String> mentionUnread = const {},
  Map<String, String> previewFallback = const {},
}) {
  final byChannel = {for (final c in channels) if (c.id != null) c.convKey: c};
  final byPrefix = <String, Contact>{for (final c in contacts) c.prefix: c};
  final seen = <String>{};
  final rows = <ConversationRow>[];

  ConversationRow make({required String key, required ConvKind convKind, ConversationSummary? s, Channel? ch, Contact? contact}) {
    final draft = (drafts[key] ?? '').trim();
    final hasDraft = draft.isNotEmpty;
    final kind = ch != null
        ? _kindOfChannel(ch)
        : contact != null
            ? _kindOfContact(contact.type)
            : (convKind == ConvKind.room ? RowKind.room : RowKind.person);
    final muted = s?.isMutedAt(nowMs) ?? false;
    final title = ch?.name ?? contact?.displayName ?? s?.title ?? key;
    final lastText = previewFallback[key] ?? s?.lastPreview;
    return ConversationRow(
      key: key,
      convKind: convKind,
      kind: kind,
      title: title,
      avatarSeed: ch != null ? '${ch.id}' : (contact?.publicKey ?? ConvKey.body(key)),
      lastTsMs: s?.lastTsMs,
      preview: lastText == null ? '' : (mtReadable(lastText) ?? reactionReadable(lastText) ?? withMeshLinkNames(lastText)),
      hasDraft: hasDraft,
      unread: (s?.unread ?? 0) > 0 ? s!.unread : ((s?.markedUnread ?? false) ? 1 : 0),
      failedUnseen: failedUnseen.contains(key),
      mentionUnread: mentionUnread.contains(key),
      notifyMode: s?.notifyMode ?? NotifyMode.all,
      markedUnread: s?.markedUnread ?? false,
      muted: muted,
      pinned: s?.pinned ?? false,
      isSystem: kind == RowKind.system || (s?.isSystem ?? false),
      offRadio: ch != null && ch.slot == null,
      hasHistory: s?.lastTsMs != null,
      channelId: ch?.id,
      contactKey: contact?.publicKey,
    );
  }

  for (final s in summaries) {
    final isEmpty = s.lastTsMs == null;
    final hasDraft = (drafts[s.key] ?? '').trim().isNotEmpty;
    final ch = s.kind == ConvKind.channel ? byChannel[s.key] : null;
    // A conversation with no messages, no draft and no pin is noise unless it is a joined channel (added below).
    if (isEmpty && !hasDraft && !s.pinned && ch == null) continue;
    final contact = s.kind == ConvKind.channel ? null : byPrefix[ConvKey.body(s.key)];
    seen.add(s.key);
    rows.add(make(key: s.key, convKind: s.kind, s: s, ch: ch, contact: contact));
  }
  for (final ch in channels) {
    if (ch.id == null) continue;
    final k = ch.convKey;
    if (seen.contains(k)) continue;
    seen.add(k);
    rows.add(make(key: k, convKind: ConvKind.channel, ch: ch));
  }
  // Drafts for DMs that have no conversation row yet.
  for (final e in drafts.entries) {
    if (seen.contains(e.key) || e.value.trim().isEmpty) continue;
    final kind = ConvKey.kindOf(e.key);
    if (kind == null || kind == ConvKind.channel) continue;
    seen.add(e.key);
    rows.add(make(key: e.key, convKind: kind, contact: byPrefix[ConvKey.body(e.key)]));
  }

  int cmp(ConversationRow a, ConversationRow b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    final ta = a.lastTsMs ?? 0, tb = b.lastTsMs ?? 0;
    if (ta != tb) return tb.compareTo(ta);
    final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return t != 0 ? t : a.key.compareTo(b.key);
  }

  // The wardrive System channel is not a chat: it is in Tools (plan r2 R10). Nor are commands to a repeater: they are on its page.
  return rows.where((r) => !r.isSystem && r.kind != RowKind.repeater).toList()..sort(cmp);
}

/// The Channels list by name, as the official app's channel list does it: pinned chats stay on top, then Public, then the
/// others from A to Z. The "#" of a hashtag channel does not count, so "#ohio" stands with "Ohio".
List<ConversationRow> channelsByName(Iterable<ConversationRow> rows) {
  String name(ConversationRow r) => r.title.replaceFirst(RegExp(r'^#+'), '').trim().toLowerCase();
  int rank(ConversationRow r) => r.pinned ? 0 : (r.kind == RowKind.publicChannel ? 1 : 2);
  return rows.toList()
    ..sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      final byName = name(a).compareTo(name(b));
      return byName != 0 ? byName : a.key.compareTo(b.key);
    });
}

/// How every unread badge prints [n]: the number, capped at "99+" (tab badge, row pills, mini bars).
String unreadCountLabel(int n) => n > 99 ? '99+' : '$n';

/// The Chat tab badge: unread messages, muted and system conversations excluded (D19).
int unreadMessageTotal(Iterable<ConversationRow> rows) {
  var n = 0;
  for (final r in rows) {
    if (r.countsForBadge) n += r.unread;
  }
  return n;
}
