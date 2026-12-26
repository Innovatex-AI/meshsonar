// Quick messages: picked from a sheet opened from the composer's "+" (messaging plan r2 4.5 rule 6). Stored in the chat
// `settings` table under `quick_replies` as a JSON list. Also the chat switches of Settings > Messages. Pure Dart.
import 'dart:convert';

import 'store.dart';

const List<String> defaultQuickReplies = ['On my way', 'OK', "Can't talk, driving", 'Need help', 'Arrived', 'Call me'];

const String quickRepliesKey = 'quick_replies';

List<String> loadQuickReplies(ChatStore store) {
  final raw = store.db.setting(quickRepliesKey);
  if (raw == null) return defaultQuickReplies;
  try {
    final v = jsonDecode(raw);
    if (v is List) {
      final out = [for (final e in v) if (e is String && e.trim().isNotEmpty) e.trim()];
      return out;
    }
  } catch (_) {}
  return defaultQuickReplies;
}

/// Saves [replies]; the defaults are stored as "unset" so a future change to them reaches everyone who never edited.
void saveQuickReplies(ChatStore store, List<String> replies) {
  final clean = [for (final r in replies) if (r.trim().isNotEmpty) r.trim()];
  final same = clean.length == defaultQuickReplies.length && [for (var i = 0; i < clean.length; i++) clean[i] == defaultQuickReplies[i]].every((b) => b);
  store.db.putSetting(quickRepliesKey, same ? null : jsonEncode(clean));
}

/// "Keep screen on in chats" (official MeshCore app v1.41 "keep screen on in conversations"): while a conversation is
/// open the screen does not dim. Off by default. Stored in the chat `settings` table.
const String keepScreenOnKey = 'chat_keep_screen_on';

bool loadKeepScreenOn(ChatStore store) => store.db.setting(keepScreenOnKey) == '1';

void saveKeepScreenOn(ChatStore store, bool on) => store.db.putSetting(keepScreenOnKey, on ? '1' : null);

/// The official MeshCore app's Message page switches (overhaul 12-13), stored in the chat `settings` table. Each reads
/// its default when nothing was saved.
enum ChatPref {
  /// Keep what is typed in each chat as a draft. On by default (drafts were always kept before the switch existed).
  saveDrafts('chat_save_drafts', true),

  /// Open a chat at the oldest unread message instead of the newest. On by default (the app did that already, C-U4).
  jumpToOldestUnread('chat_jump_oldest_unread', true),

  /// The last message under each chat in the Chats list. On by default.
  showChatPreviews('chat_show_previews', true),

  /// Channels in the Chats list by name (Public first) instead of newest first. Off by default; set in the list's filter menu.
  channelsByName('chat_channels_by_name', false),

  /// The hop-count chip on incoming channel and room messages. Off by default, as MeshCore One's path chip (plan r2 4.2
  /// rule 13). (Builds before 1.0.22 stored it under another key with "on" as the default; that key is not read.)
  showHops('chat_show_hops_chip', false),

  /// The path hash size chip (1, 2 or 3 bytes). Off by default.
  showPathHashSize('chat_show_hash_size', false),

  /// Link previews (plan r2 4.8): off by default. The two below only count while this is on.
  linkPreviews('chat_link_previews', false),

  /// Previews in direct messages (when previews are on). On by default; off shows "Tap to load preview".
  linkPreviewsDm('chat_link_previews_dm', true),

  /// Previews in channels (when previews are on). On by default; off shows "Tap to load preview".
  linkPreviewsChannels('chat_link_previews_channels', true);

  final String key;
  final bool byDefault;
  const ChatPref(this.key, this.byDefault);
}

bool loadChatPref(ChatStore store, ChatPref p) {
  final v = store.db.setting(p.key);
  return v == null ? p.byDefault : v == '1';
}

void saveChatPref(ChatStore store, ChatPref p, bool on) => store.db.putSetting(p.key, on == p.byDefault ? null : (on ? '1' : '0'));
