// Where a tap in the new Chat tab goes: one place for "open this row / this contact", shared by the Chats list, the
// Network lists and the context menus. Opens through [ConversationScreen.open], so on a wide screen the conversation lands in
// the right-hand pane (ConversationPaneScope) and on a phone it is pushed.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/chat_controller.dart';
import '../../chat/conversation_row.dart';
import '../../chat/models.dart';
import '../contacts/contact_profile_screen.dart';
import '../contacts/contacts_controller.dart';
import '../radios/admin_launcher.dart' show adminUnavailableReason, openRepeaterAdmin;
import 'conversation_screen.dart';

class ChatNavigator {
  final ChatController chat;
  ChatNavigator(this.chat);

  /// Serves the contact profile and route header while the contacts screens keep their own controller type (WP6a/6b
  /// replace these). One per Chat tab.
  late final ContactsController contacts = ContactsController(
    chat: chat.service,
    openConversation: openContact,
    openAdmin: (context, c) => openRepeaterAdmin(context, keyHex: c.publicKey, name: c.displayName, isRoom: c.type == ContactType.room),
    canOpenRooms: true,
  );

  void dispose() => contacts.dispose();

  /// A row of the Chats list.
  void openRow(BuildContext context, ConversationRow r) {
    if (r.isChannel) {
      ConversationScreen.open(
        context,
        controller: chat,
        convKey: r.key,
        title: r.title,
      );
      return;
    }
    final key = r.contactKey;
    final contact = key == null || chat.radioId == null ? null : chat.store.contacts.get(chat.radioId!, key);
    if (contact != null) {
      openContact(context, contact);
    } else {
      ConversationScreen.open(context, controller: chat, convKey: r.key, title: r.title);
    }
  }

  /// A search hit: its chat, opened at that message.
  void openMessage(BuildContext context, String convKey, String messageId, {String? title}) =>
      ConversationScreen.open(context, controller: chat, convKey: convKey, title: title, anchorMessageId: messageId);

  /// A person or room: its conversation (a room's thread carries its login bar). A repeater: its login, as in the official MeshCore app.
  void openContact(BuildContext context, Contact c) {
    if (c.type == ContactType.repeater) return openRepeater(context, c);
    if (c.type != ContactType.companion && c.type != ContactType.room) {
      openProfile(context, c);
      return;
    }
    final room = c.type == ContactType.room;
    ConversationScreen.open(
      context,
      controller: chat,
      convKey: room ? ConvKey.room(c.prefix) : ConvKey.dm(c.prefix),
      title: c.displayName,
    );
  }

  /// The login, or its page while no radio is connected: a login needs one.
  void openRepeater(BuildContext context, Contact c) =>
      unawaited(adminUnavailableReason(context) == null ? openRepeaterAdmin(context, keyHex: c.publicKey, name: c.displayName) : openProfile(context, c));

  Future<void> openProfile(BuildContext context, Contact c) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ContactProfileScreen(controller: contacts, publicKey: c.publicKey)));
}
