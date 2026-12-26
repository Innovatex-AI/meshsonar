// What the Chats list can do to a conversation (messaging plan r2, 4.1 rules 10, 11, 13 and 4.10 rule 1; MeshCore One
// ConversationRowActions): mark read / unread, Mentions only (channels), mute / unmute, pin / unpin, delete. Shared by the
// swipe actions, the long-press menu and the screen-reader actions, so all three behave the same.
//
//   * Mute is on or off (no durations); a channel can also be "Mentions only". A timed mute from an older build counts as
//     muted until its time passes;
//   * Delete of a direct message clears its history on this phone at once; a toast offers Undo (the snapshot is kept in
//     memory, never on disk). The contact stays;
//   * Delete of a room asks first, then clears its history and logs out of it;
//   * Delete of a channel asks first (it also removes the channel from the radio);
//   * every action gives the light haptic.
import 'package:flutter/material.dart';

import '../../app/chat_controller.dart';
import '../../chat/conversation_row.dart';
import '../../chat/db/message_repository.dart' show MessageCursor;
import '../../chat/models.dart';
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import 'chat_navigation.dart';

/// One entry of a conversation's long-press menu.
enum ChatMenuId { markUnread, mentionsOnly, mute, pin, delete }

class ChatMenuEntry {
  final ChatMenuId id;
  final String label;
  final AppSymbol symbol;
  final bool destructive;
  const ChatMenuEntry(this.id, this.label, this.symbol, {this.destructive = false});
}

/// What to do with a deleted channel's messages.
enum ChannelDelete { keepMessages, everything }

/// Asks before a channel goes, the same question in the Chats list and on the channel's page. Like the official app, the
/// messages can stay: the chat then stays in the list, readable, marked as not on the radio. Null = canceled.
Future<ChannelDelete?> askDeleteChannel(BuildContext context, Channel ch, {required bool hasMessages}) {
  final canKeep = ch.slot != null && hasMessages;
  return showAppActionSheet<ChannelDelete>(
    context,
    title: 'Delete ${ch.name}?',
    message: canKeep
        ? 'The channel is removed from your radio. Its messages can stay on this phone, where you can still read them in Chats.'
        : ch.slot == null
            ? 'The channel and its messages are removed from this phone.'
            : 'The channel is removed from your radio and this phone.',
    actions: [
      if (canKeep) const AppAction('Delete channel, keep messages', ChannelDelete.keepMessages, destructive: true, key: Key('delete-channel-keep')),
      AppAction(hasMessages ? 'Delete channel and messages' : 'Delete channel', ChannelDelete.everything,
          destructive: true, key: const Key('delete-channel-confirm')),
    ],
  );
}

class ChatListActions {
  /// Test/escape-hatch seam: false = long-press opens the action-sheet fallback instead of the context menu (spike S6).
  static bool useContextMenu = true;

  final ChatController chat;

  /// Needed for "Contact info" / "Route" (opens the profile); null in tests that only exercise the data actions.
  final ChatNavigator? navigator;
  ChatListActions(this.chat, {this.navigator});

  /// "Mark unread" / "Mark read": a conversation that shows unread (real or manual) is marked read; otherwise it is marked
  /// unread (it then shows as one unread until it is opened).
  void toggleUnread(ConversationRow r) {
    final id = chat.radioId;
    if (id == null) return;
    AppHaptics.light();
    if (r.unread > 0 || r.markedUnread) {
      chat.service.markRead(r.key);
    } else {
      chat.service.markUnread(id, r.key);
    }
    chat.refresh();
  }

  static String unreadLabel(ConversationRow r) => (r.unread > 0 || r.markedUnread) ? 'Mark read' : 'Mark unread';

  /// The long-press menu for [r], in MeshCore One's order: read toggle, Mentions only (channels), Mute, Pin, Delete.
  List<ChatMenuEntry> menuEntries(ConversationRow r) => [
        ChatMenuEntry(ChatMenuId.markUnread, unreadLabel(r), AppSymbols.message),
        if (r.isChannel) ChatMenuEntry(ChatMenuId.mentionsOnly, r.mentionsOnly ? 'All messages' : 'Mentions only', AppSymbols.bell),
        ChatMenuEntry(ChatMenuId.mute, r.muted ? 'Unmute' : 'Mute', r.muted ? AppSymbols.bell : AppSymbols.bellSlash),
        ChatMenuEntry(ChatMenuId.pin, r.pinned ? 'Unpin' : 'Pin', r.pinned ? AppSymbols.pinFill : AppSymbols.pin),
        const ChatMenuEntry(ChatMenuId.delete, 'Delete', AppSymbols.trash, destructive: true),
      ];

  Future<void> perform(BuildContext context, ConversationRow r, ChatMenuId id) async {
    switch (id) {
      case ChatMenuId.markUnread:
        toggleUnread(r);
      case ChatMenuId.mentionsOnly:
        toggleMentionsOnly(r);
      case ChatMenuId.mute:
        toggleMute(r.key, muted: r.muted);
      case ChatMenuId.pin:
        togglePin(r);
      case ChatMenuId.delete:
        await delete(context, r);
    }
  }

  /// The long-press menu as a sheet (Android, and wherever the iOS context menu is off).
  Future<void> showMenuSheet(BuildContext context, ConversationRow r) async {
    final choice = await showAppActionSheet<ChatMenuId>(
      context,
      title: r.title,
      actions: [
        for (final e in menuEntries(r)) AppAction(e.label, e.id, destructive: e.destructive, symbol: e.symbol, key: Key('sheet-${e.id.name}-${r.key}')),
      ],
    );
    if (choice == null || !context.mounted) return;
    await perform(context, r, choice);
  }

  void togglePin(ConversationRow r) {
    final id = chat.radioId;
    if (id == null) return;
    AppHaptics.light();
    chat.service.setPinned(id, r.key, !r.pinned);
  }

  /// Mute on or off (MeshCore One: no durations).
  void toggleMute(String key, {required bool muted}) {
    final id = chat.radioId;
    if (id == null) return;
    AppHaptics.light();
    chat.service.setNotifyMode(id, key, muted ? NotifyMode.all : NotifyMode.muted);
  }

  /// A channel's "Mentions only" on or off.
  void toggleMentionsOnly(ConversationRow r) {
    final id = chat.radioId;
    if (id == null || !r.isChannel) return;
    AppHaptics.light();
    chat.service.setNotifyMode(id, r.key, r.mentionsOnly ? NotifyMode.all : NotifyMode.mentionsOnly);
  }

  /// Returns true when something was deleted.
  Future<bool> delete(BuildContext context, ConversationRow r) async {
    if (r.isSystem) return false;
    if (r.isRoom) {
      final ok = await showAppActionSheet<bool>(
        context,
        title: 'Leave ${r.title}?',
        message: 'Clears the room\'s posts on this phone and logs out of it. The room keeps them; log in again to read them.',
        actions: const [AppAction('Leave room', true, destructive: true, symbol: AppSymbols.trash)],
      );
      if (ok != true) return false;
      final key = r.contactKey;
      if (key != null) await chat.logoutRoom(key);
      if (!context.mounted) return false;
    }
    if (r.isChannel) {
      final ch = r.channelId == null ? null : chat.store.channels.getById(r.channelId!);
      if (ch == null) return false;
      final choice = await askDeleteChannel(context, ch, hasMessages: r.hasHistory);
      if (choice == null) return false;
      AppHaptics.light();
      try {
        await chat.admin.delete(ch, keepMessages: choice == ChannelDelete.keepMessages);
      } catch (_) {
        if (context.mounted) showAppToast(context, 'Could not delete the channel. Connect your radio and try again.', kind: AppToastKind.error);
        return false;
      }
      chat.refresh();
      return true;
    }
    if (!r.hasHistory) return false;
    final all = <ChatMessage>[];
    MessageCursor? cursor;
    do {
      final page = chat.service.page(r.key, before: cursor, limit: 500);
      all.addAll(page.messages);
      cursor = page.next;
    } while (cursor != null);
    AppHaptics.light();
    chat.service.deleteHistory(r.key);
    chat.refresh();
    if (context.mounted) {
      showAppToast(
        context,
        r.convKind == ConvKind.room ? 'Room history cleared' : 'Conversation cleared',
        actionLabel: 'Undo',
        onAction: () {
          chat.service.restoreMessages(all.reversed);
          chat.refresh();
        },
      );
    }
    return true;
  }
}
