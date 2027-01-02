// The Chat tab's content, from the chat controller. Set into ChatTabHost.provider by lib/app/chat_wiring.dart.
import 'package:flutter/material.dart';

import '../../app/chat_controller.dart';
import '../../chat/quick_replies.dart' show ChatPref, loadChatPref, saveChatPref;
import '../contacts/add_contact_screen.dart';
import '../contacts/contacts_map_screen.dart';
import '../contacts/contacts_controller.dart' show ContactFilter;
import '../contacts/contacts_view.dart';
import '../contacts/heard_view.dart';
import '../shell/chat_tab_host.dart';
import 'chat_list_extras.dart';
import 'chat_navigation.dart';
import 'chat_search_screen.dart';
import 'chats_list_view.dart';
import 'new_chat_sheet.dart';

class ChatTabProviderImpl implements ChatTabProvider, ChatListExtras {
  final ChatController controller;
  late final ChatNavigator navigator = ChatNavigator(controller);
  ChatTabProviderImpl(this.controller);

  void dispose() {
    navigator.dispose();
    filter.dispose();
  }

  @override
  final ValueNotifier<ChatFilter> filter = ValueNotifier<ChatFilter>(ChatFilter.all);

  @override
  bool get channelsByName => loadChatPref(controller.store, ChatPref.channelsByName);

  @override
  set channelsByName(bool on) {
    saveChatPref(controller.store, ChatPref.channelsByName, on);
    controller.refresh();
  }

  @override
  Listenable get changes => controller;

  @override
  int get unreadMessages => controller.unreadMessages;

  @override
  String? get radioId => controller.radioId;

  @override
  bool get isEmpty => controller.isEmpty;

  @override
  Widget chatsSliver(BuildContext context, ChatTabArgs args) => ValueListenableBuilder<ChatFilter>(
        valueListenable: filter,
        builder: (context, f, _) => ChatsListView(
          controller: controller,
          navigator: navigator,
          filter: f,
          onClearFilter: () => filter.value = ChatFilter.all,
          onNewChannel: () => newChannel(context),
          query: args.query,
          selectedKey: args.selectedKey,
          onConnect: args.onConnect,
          onOpened: args.onOpened,
        ),
      );

  @override
  Listenable get contactChanges => navigator.contacts;

  @override
  int get contactCount => navigator.contacts.totalContacts;

  @override
  int get newHeard => navigator.contacts.manager.newHeard;

  @override
  Widget contactsSegment(BuildContext context, {VoidCallback? seeHeard, VoidCallback? onConnect}) =>
      ContactsView(controller: navigator.contacts, onSeeHeard: seeHeard, onConnect: onConnect == null ? null : (_) => onConnect());

  @override
  Widget heardSegment(BuildContext context, {VoidCallback? onConnect}) => HeardView(controller: navigator.contacts, onConnect: onConnect);

  @override
  void showRepeaters() => navigator.contacts
    ..setQuery('')
    ..setFilter(ContactFilter.repeaters);

  @override
  VoidCallback? addContactAction(BuildContext context) => () =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AddContactScreen(controller: navigator.contacts)));

  @override
  VoidCallback? contactsMapAction(BuildContext context) => () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ContactsMapScreen(
          controller: navigator.contacts,
          onMessage: navigator.openContact,
          onProfile: navigator.openProfile,
        ),
      ));

  @override
  Future<void> refresh() => controller.refreshFromRadio();

  @override
  Future<void> newChat(BuildContext context) => showNewChatSheet(context, controller, navigator: navigator, sheet: NewSheet.chat);

  @override
  Future<void> newChannel(BuildContext context) => showNewChatSheet(context, controller, navigator: navigator, sheet: NewSheet.channel);

  @override
  Future<void> quickSwitch(BuildContext context) => showQuickSwitcher(context, controller, navigator);

  @override
  void openMessageSearch(BuildContext context) => ChatSearchScreen.open(context, controller);
}
