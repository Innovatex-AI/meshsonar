// The Chats list's filter (messaging plan r2, 4.1 rule 4; MeshCore One ChatFilter). The shell's Chat tab
// (lib/ui/shell/chat_tab.dart) finds it on the provider when it has one; a provider without it (the debug fixtures) shows no
// filter.
import 'package:flutter/foundation.dart';

import '../../chat/conversation_row.dart' show ChatFilter;

export '../../chat/conversation_row.dart' show ChatFilter;

abstract interface class ChatListExtras {
  /// All, Unread, DMs, Channels or Rooms. For the session only (never saved).
  ValueNotifier<ChatFilter> get filter;

  /// Under the Channels filter: by name (Public first) instead of newest first. Saved on the phone.
  bool get channelsByName;
  set channelsByName(bool on);
}
