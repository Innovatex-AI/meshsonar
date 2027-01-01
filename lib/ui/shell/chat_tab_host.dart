// The seam between the shell's Chat tab and the chat services (lib/chat, wave 1B). Nothing in the shell imports
// lib/chat. When chat lands, its wiring code sets [ChatTabHost.provider] once at startup; until then the Chat tab shows
// the honest "messages arrive once you connect a radio" states (and, in debug builds only, fixtures behind
// [ChatTabHost.debugFixtures]).
//
//   ChatTabHost.provider.value = MyChatTabProvider(chatService);
//
// A provider supplies the lists and the unread count; the host adds the title, the segmented control, search, the New
// button, the status banner, the connect call to action and the empty states around them.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../design/adaptive_tiles.dart';

/// What the host passes to the segment views of the redesigned tab.
class ChatTabArgs {
  /// Search text (the segment filters its list by it).
  final String query;

  /// The conversation open in the detail pane of the wide layout, if any.
  final String? selectedKey;

  /// "Connect radio".
  final VoidCallback? onConnect;

  /// A conversation was opened from the list (the host clears the search).
  final VoidCallback? onOpened;

  /// Opens the New chat sheet (the empty states offer it).
  final VoidCallback? onNew;
  const ChatTabArgs({this.query = '', this.selectedKey, this.onConnect, this.onOpened, this.onNew});
}

/// What the chat services give the Chat tab. All views are built inside the tab's own scaffold body.
abstract class ChatTabProvider {
  /// Notifies when [unreadMessages] or the lists change (the tab badge and lists listen to it).
  Listenable get changes;

  /// Unread messages (muted and system conversations excluded), shown as the badge on the Chat tab (D19).
  int get unreadMessages;

  /// The radio whose chats are listed; null before one was ever connected.
  String? get radioId => null;

  /// True when there are no conversations at all (the host then shows its own first-run empty state).
  bool get isEmpty;


  // ---- the tabs
  /// The Chats list, as a sliver: people, channels and rooms in one list (messaging plan r2, 4.1).
  Widget chatsSliver(BuildContext context, ChatTabArgs args);

  /// Notifies when [contactCount] or [newHeard] change.
  Listenable get contactChanges => changes;

  /// How many contacts there are, and how many were heard since the Heard list was last open: the labels of the two lists.
  int get contactCount => 0;
  int get newHeard => 0;

  /// The Contacts list (a box widget with its own scrolling). [seeHeard] opens the Heard list.
  Widget contactsSegment(BuildContext context, {VoidCallback? seeHeard, VoidCallback? onConnect});

  /// The Heard list: who is around and not a contact yet.
  Widget heardSegment(BuildContext context, {VoidCallback? onConnect});

  /// The Contacts list shows repeaters only, the next time it is built.
  void showRepeaters() {}

  /// Add contact (QR code, link or key), shown as the nav button on the Contacts segment. Null = no such button.
  VoidCallback? addContactAction(BuildContext context) => null;

  /// The contacts map (build 92), shown as a nav button on the Contacts segment. Null = no such button.
  VoidCallback? contactsMapAction(BuildContext context) => null;

  /// Pull to refresh: reads the radio again.
  Future<void> refresh();

  /// The compose button's "New Chat": pick a person or room.
  Future<void> newChat(BuildContext context);

  /// The compose button's "New Channel": create, join, scan, Public, #.
  Future<void> newChannel(BuildContext context);

  /// Opens the all-messages search.
  void openMessageSearch(BuildContext context);

  /// The Cmd-K quick switcher (iPad). Default: nothing.
  Future<void> quickSwitch(BuildContext context) async {}
}

class ChatTabHost {
  ChatTabHost._();

  /// Set by the chat wiring when lib/chat is available; null means "chat not built into this app yet".
  static final ValueNotifier<ChatTabProvider?> provider = ValueNotifier<ChatTabProvider?>(null);

  /// Opens one conversation full screen from anywhere (a tapped notification or banner). Set by the chat wiring; null before
  /// chat is up, when a tap only brings the Chat tab to the front.
  static void Function(BuildContext context, String convKey)? openConversation;

  /// Debug builds only: show fixture conversations so the structure can be reviewed without a radio.
  static final ValueNotifier<bool> debugFixtures = ValueNotifier<bool>(false);

  static int get unread => provider.value?.unreadMessages ?? 0;
}

/// Fixture provider for the debug flag. Lists are static text; nothing here is stored or sent.
class DebugFixtureChat implements ChatTabProvider {
  @override
  VoidCallback? addContactAction(BuildContext context) => null;
  @override
  VoidCallback? contactsMapAction(BuildContext context) => null;
  @override
  Listenable get changes => ChangeNotifier();
  @override
  int get unreadMessages => 2;
  @override
  String? get radioId => null;
  @override
  bool get isEmpty => false;
  @override
  Widget chatsSliver(BuildContext context, ChatTabArgs args) => SliverList(
        delegate: SliverChildListDelegate([
          for (final r in const [('Fixture: Alex', '9:41'), ('Fixture: Public', '9:12')])
            AppListTile(title: Text(r.$1), subtitle: const Text('Debug fixture, not a real message'), trailing: Text(r.$2)),
        ]),
      );

  @override
  Listenable get contactChanges => ChangeNotifier();
  @override
  int get contactCount => 1;
  @override
  int get newHeard => 1;
  @override
  void showRepeaters() {}

  @override
  Widget heardSegment(BuildContext context, {VoidCallback? onConnect}) => const Center(child: AppListTile(title: Text('Fixture: North Ridge repeater')));

  @override
  Widget contactsSegment(BuildContext context, {VoidCallback? seeHeard, VoidCallback? onConnect}) =>
      const Center(child: AppListTile(title: Text('Fixture: Alex'), subtitle: Text('Debug fixture, not a real message')));

  @override
  Future<void> refresh() async {}

  @override
  Future<void> newChat(BuildContext context) async {}
  @override
  Future<void> newChannel(BuildContext context) async {}

  @override
  Future<void> quickSwitch(BuildContext context) async {}

  @override
  void openMessageSearch(BuildContext context) {}
}

bool get chatFixturesAllowed => kDebugMode;
