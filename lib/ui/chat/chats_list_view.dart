// The Chats inbox and the Channels list (plan 4.1; chat + radio round CR1). Chats is the inbox: Direct messages, Channels,
// Rooms and System in labelled sections, each pinned first then newest. Channels lists every channel (also ones with no
// messages yet): Public first, then by recent activity or by name, the System (wardrive) channel last. Both are SLIVERS so
// the Chat tab shell can scroll them under the large title, the pinned segment control and the collapsing search field.
//
// Swipe (flutter_slidable): trailing Mute and Delete, leading Pin. Long-press: the iOS context menu with the last two
// messages as the preview. Screen readers get the same three actions. States: no radio, nothing yet, reading from the radio,
// no search results, populated (offline shows the list; the shell shows the banner).
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../chat/quick_replies.dart' show ChatPref, loadChatPref;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../app/chat_controller.dart';
import '../../chat/chat_copy.dart';
import '../../chat/contact_manager.dart' show SyncPhase;
import '../../chat/conversation_row.dart';
import '../../chat/models.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/state_views.dart';
import '../design/tokens.dart';
import '../meshtrack/meshtrack_entry.dart' show MeshTrackChatCard;
import '../tools/adverts_screen.dart';
import 'channel_flows.dart';
import 'chat_list_actions.dart';
import 'chat_navigation.dart';
import 'chat_search_screen.dart';
import 'conversation_tile.dart';
import 'message_bubble.dart';
import 'message_format.dart';

/// Which list [ChatsListView] draws.
enum ChatsListMode { inbox, channels }

/// How the Channels list is ordered (remembered for the session).
enum ChannelSort { recent, name }

/// The Channels sort for this session; a cold launch is Recent.
ChannelSort _channelSort = ChannelSort.recent;

/// Back to a cold launch (tests).
@visibleForTesting
void resetChannelSort() => _channelSort = ChannelSort.recent;

class ChatsListView extends StatefulWidget {
  final ChatController controller;
  final ChatNavigator navigator;
  final ChatsListMode mode;

  /// Search text from the shell; empty = the whole list.
  final String query;

  /// The conversation open in the detail pane on a wide screen (highlighted).
  final String? selectedKey;

  /// "Connect radio" in the no-radio state.
  final VoidCallback? onConnect;
  final VoidCallback? onNew;

  /// Called after the person opens a conversation (the shell clears its search).
  final VoidCallback? onOpened;

  /// C-U5: only chats with something unread (the "Unread" chip beside search). [onShowAll] turns it off again.
  final bool unreadOnly;
  final VoidCallback? onShowAll;
  const ChatsListView({
    super.key,
    required this.controller,
    required this.navigator,
    this.mode = ChatsListMode.inbox,
    this.query = '',
    this.selectedKey,
    this.onConnect,
    this.onNew,
    this.onOpened,
    this.unreadOnly = false,
    this.onShowAll,
  });

  @override
  State<ChatsListView> createState() => _ChatsListViewState();
}

class _ChatsListViewState extends State<ChatsListView> {
  bool get _channels => widget.mode == ChatsListMode.channels;
  late final ChatListActions _actions = ChatListActions(widget.controller, navigator: widget.navigator);
  StreamSubscription<dynamic>? _sync;
  SyncPhase _phase = SyncPhase.offline;

  @override
  void initState() {
    super.initState();
    final cm = widget.controller.service.contacts;
    _phase = cm.state.phase;
    _sync = cm.states.listen((s) {
      if (s.phase != _phase && mounted) setState(() => _phase = s.phase);
    });
  }

  @override
  void dispose() {
    unawaited(_sync?.cancel());
    super.dispose();
  }

  ChatController get _c => widget.controller;

  void _open(ConversationRow r) {
    widget.navigator.openRow(context, r);
    widget.onOpened?.call();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final all = _c.conversationRows();
        final q = widget.query.trim().toLowerCase();
        if (_channels) {
          final chans = all.where((r) => r.isChannel).toList();
          if (chans.isEmpty) return all.isEmpty ? _emptyState() : _noChannels();
          final hits = q.isEmpty ? chans : chans.where((r) => r.title.toLowerCase().contains(q)).toList();
          if (hits.isEmpty) return _noChannelMatch();
          return _channelList(hits, filtered: q.isNotEmpty);
        }
        final rows = q.isEmpty ? all : all.where((r) => _matches(r, q)).toList();
        if (all.isEmpty) return _emptyState();
        if (q.isNotEmpty) return _searchResults(rows, all, q); // search still finds channels and their messages
        // Overhaul 12-13 (like the official app): channels live in the Channels segment only; Chats holds people,
        // rooms and System. "Unread n" counts every unread message, so its filtered view lists unread channels too.
        final chats = rows.where((r) => !r.isChannel).toList();
        if (widget.unreadOnly) {
          final unread = rows.where((r) => r.unread > 0).toList();
          if (unread.isEmpty) return _noUnread();
          return _list(unread, withChannels: true);
        }
        if (chats.isEmpty) return _noDirectChats();
        return _list(chats);
      },
    );
  }

  bool _matches(ConversationRow r, String q) =>
      r.title.toLowerCase().contains(q) || r.preview.toLowerCase().contains(q) || (r.contactKey ?? '').toLowerCase().startsWith(q);

  // ------------------------------------------------------------------ states

  Widget _emptyState() {
    final connected = _c.radioConnected;
    if (connected && _phase == SyncPhase.syncing) return const SliverToBoxAdapter(child: ChatsSkeleton());
    if (!connected && _c.radioId == null) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: AppEmptyView(
          key: const Key('chats-empty-no-radio'),
          symbol: AppSymbols.antenna,
          title: 'Connect a radio to start chatting',
          message: 'Messages go out over your MeshCore radio.',
          actionLabel: 'Connect radio',
          onAction: widget.onConnect,
        ),
      );
    }
    return SliverFillRemaining(
      hasScrollBody: false,
      child: _NothingYet(controller: _c, connected: connected, onNew: widget.onNew, onConnect: widget.onConnect),
    );
  }

  Widget _noDirectChats() => const SliverFillRemaining(
        hasScrollBody: false,
        child: AppEmptyView(
          key: Key('chats-no-direct'),
          symbol: AppSymbols.checkmarkBubble,
          title: 'No direct chats yet',
          message: 'Channel messages are under Channels. Tap a person in Contacts to start a chat.',
        ),
      );

  Widget _noUnread() => SliverFillRemaining(
        hasScrollBody: false,
        child: AppEmptyView(
          key: const Key('chats-no-unread'),
          symbol: AppSymbols.checkmarkBubble,
          title: 'Nothing unread',
          message: 'Every chat is read.',
          actionLabel: 'Show all chats',
          onAction: widget.onShowAll,
        ),
      );

  Widget _searchResults(List<ConversationRow> rows, List<ConversationRow> all, String q) {
    final hits = q.length >= 2 ? _c.service.search(widget.query.trim(), limit: 20) : const <ChatMessage>[];
    final byKey = {for (final r in all) r.key: r};
    if (rows.isEmpty && hits.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: AppEmptyView(
          key: const Key('chats-no-results'),
          symbol: AppSymbols.magnifyingglass,
          title: noMatchesTitle(widget.query),
          message: 'Try a shorter word.',
          actionLabel: 'Search every message',
          onAction: () => ChatSearchScreen.open(context, _c),
        ),
      );
    }
    return SliverMainAxisGroup(
      slivers: [
        if (rows.isNotEmpty) ...[
          const SliverToBoxAdapter(child: _SectionHeader('Conversations')),
          SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, i) => Column(children: [_tile(rows[i]), const RowDivider()]),
          ),
        ],
        if (hits.isNotEmpty) ...[
          const SliverToBoxAdapter(child: _SectionHeader('Messages')),
          SliverList.builder(
            key: const Key('chats-message-hits'),
            itemCount: hits.length,
            itemBuilder: (context, i) {
              final m = hits[i];
              final row = byKey[m.convKey];
              return Column(
                children: [
                  _MessageHit(
                    message: m,
                    title: row?.title ?? _c.service.conversation(m.convKey)?.title ?? 'Conversation',
                    now: _c.now(),
                    onTap: () {
                      if (row != null) {
                        _open(row);
                      } else {
                        ChatSearchScreen.open(context, _c);
                      }
                    },
                  ),
                  const RowDivider(),
                ],
              );
            },
          ),
        ],
      ],
    );
  }

  // ------------------------------------------------------------------ the list

  /// The inbox: one labelled section per kind of conversation, so people, channels and rooms never mix. Each keeps the
  /// list's order (pinned first, then newest).
  Widget _list(List<ConversationRow> rows, {bool withChannels = false}) {
    final channels = withChannels ? rows.where((r) => !r.isSystem && r.isChannel).toList() : const <ConversationRow>[];
    final direct = rows.where((r) => !r.isSystem && r.convKind == ConvKind.dm).toList();
    final rooms = rows.where((r) => !r.isSystem && r.convKind == ConvKind.room).toList();
    final system = rows.where((r) => r.isSystem).toList();
    return SliverMainAxisGroup(
      slivers: [
        if (direct.isNotEmpty) ..._section('People', 'direct', direct),
        if (channels.isNotEmpty) ..._section('Channels', 'channels', channels),
        if (rooms.isNotEmpty) ..._section('Rooms', 'rooms', rooms),
        if (system.isNotEmpty) ..._section('System', 'system', system),
        const SliverToBoxAdapter(child: SizedBox(height: Gap.xl)),
      ],
    );
  }

  /// A header and its rows. Every row has the same height (fixed two-line preview slot), so long sections cost nothing
  /// off screen.
  List<Widget> _section(String title, String id, List<ConversationRow> rows, {bool header = true}) {
    final proto = ConversationRow(key: 'proto', convKind: ConvKind.dm, kind: RowKind.person, title: 'Prototype', avatarSeed: 'proto', preview: 'Prototype');
    return [
      if (header) SliverToBoxAdapter(child: _SectionHeader(title, key: Key('section-$id'))) else const SliverToBoxAdapter(child: SizedBox(height: Gap.s)),
      SliverPrototypeExtentList(
        prototypeItem: Column(children: [ConversationTile(row: proto, stamp: '9:41'), const RowDivider()]),
        delegate: SliverChildBuilderDelegate(
          (context, i) => Column(children: [_tile(rows[i]), const RowDivider()]),
          childCount: rows.length,
          findChildIndexCallback: (key) {
            if (key is ValueKey<String>) {
              final i = rows.indexWhere((r) => 'row-${r.key}' == key.value);
              return i < 0 ? null : i;
            }
            return null;
          },
        ),
      ),
    ];
  }

  // ------------------------------------------------------------------ channels

  /// Public first, then the others by the chosen sort, the System (wardrive) channel last. While searching the sort
  /// control is hidden (the matches keep the chosen order).
  Widget _channelList(List<ConversationRow> rows, {required bool filtered}) {
    final public = rows.where((r) => r.kind == RowKind.publicChannel).toList();
    final system = rows.where((r) => r.isSystem).toList();
    final rest = rows.where((r) => r.kind != RowKind.publicChannel && !r.isSystem).toList();
    if (_channelSort == ChannelSort.name) {
      rest.sort((a, b) {
        final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    }
    return SliverMainAxisGroup(
      slivers: [
        // MeshTrack: friends on the map, found where people look for groups (build 69). Hidden while searching.
        if (!filtered) const SliverToBoxAdapter(child: MeshTrackChatCard()),
        // The sort only shows when it can change the order (two or more channels besides Public).
        if (!filtered && rest.length >= 2)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, 0),
              child: Row(children: [
                Expanded(
                  child: Text('${rows.where((r) => !r.isSystem).length} ${rows.where((r) => !r.isSystem).length == 1 ? 'channel' : 'channels'}',
                      style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted)),
                ),
                MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
                  child: CupertinoSlidingSegmentedControl<ChannelSort>(
                    key: const Key('channels-sort'),
                    groupValue: _channelSort,
                    // 44 pt tall: the two halves are thumb targets, not a desktop toggle.
                    children: const {
                      ChannelSort.recent: Padding(padding: EdgeInsets.symmetric(horizontal: Gap.m, vertical: 10), child: Text('Recent', key: Key('channels-sort-recent'))),
                      ChannelSort.name: Padding(padding: EdgeInsets.symmetric(horizontal: Gap.m, vertical: 10), child: Text('A–Z', key: Key('channels-sort-name'))),
                    },
                    onValueChanged: (v) {
                      if (v != null && v != _channelSort) setState(() => _channelSort = v);
                    },
                  ),
                ),
              ]),
            ),
          ),
        if (public.isNotEmpty || rest.isNotEmpty) ..._section('Channels', 'channel-list', [...public, ...rest], header: system.isNotEmpty),
        if (system.isNotEmpty) ..._section('System', 'system', system),
        const SliverToBoxAdapter(child: SizedBox(height: Gap.xl)),
      ],
    );
  }

  Widget _noChannels() {
    final connected = _c.radioConnected;
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Column(children: [
        const MeshTrackChatCard(),
        Expanded(
          child: AppEmptyView(
            key: const Key('channels-empty'),
            symbol: AppSymbols.message,
            title: 'No channels yet',
            message: connected ? 'Public reaches everyone in range.' : 'Connect your radio to join one.',
            actionLabel: connected ? 'Join Public channel' : (_c.radioId == null && widget.onConnect != null ? 'Connect radio' : 'New channel'),
            onAction: connected
                ? () => runChannelAction(context, _c, () => _c.admin.joinPublic(_c.radioId ?? ''), what: 'Public')
                : (_c.radioId == null && widget.onConnect != null ? widget.onConnect : widget.onNew),
          ),
        ),
      ]),
    );
  }

  Widget _noChannelMatch() => SliverFillRemaining(
        hasScrollBody: false,
        child: AppEmptyView(
          key: const Key('channels-no-results'),
          symbol: AppSymbols.magnifyingglass,
          title: noMatchesTitle(widget.query),
          message: 'Not one of your channels.',
          actionLabel: widget.onNew == null ? null : 'Join or make a channel',
          onAction: widget.onNew,
        ),
      );

  Widget _tile(ConversationRow r) {
    final stamp = listStamp(context, r.lastTsMs, now: _c.now());
    final actions = {
      CustomSemanticsAction(label: r.pinned ? 'Unpin' : 'Pin'): () => _actions.togglePin(r),
      CustomSemanticsAction(label: r.muted ? 'Unmute' : 'Mute'): () => _actions.mute(context, r),
      if (!r.isSystem) CustomSemanticsAction(label: ChatListActions.unreadLabel(r)): () => _actions.toggleUnread(r),
      if (!r.isSystem && (r.isChannel ? r.channelId != null : r.contactKey != null))
        CustomSemanticsAction(label: r.isChannel ? 'Channel info' : 'Contact info'): () => _actions.perform(context, r, ChatMenuId.info, open: () => _open(r)),
      if (!r.isSystem) const CustomSemanticsAction(label: 'Delete'): () => _actions.delete(context, r),
    };
    final tile = ConversationTile(
      key: Key('conv-${r.key}'),
      row: r,
      stamp: stamp,
      selected: widget.selectedKey == r.key,
      onTap: () => _open(r),
      actions: actions,
      showPreview: loadChatPref(_c.store, ChatPref.showChatPreviews),
    );
    if (r.isSystem) return tile;
    return KeyedSubtree(
      key: ValueKey('row-${r.key}'),
      child: Slidable(
        key: ValueKey('slide-${r.key}'),
        startActionPane: ActionPane(
          motion: const DrawerMotion(),
          extentRatio: 0.48,
          children: [
            _SwipeAction(
              key: Key('swipe-pin-${r.key}'),
              color: AppColors.of(context).accent,
              symbol: r.pinned ? AppSymbols.pin : AppSymbols.pinFill,
              label: r.pinned ? 'Unpin' : 'Pin',
              onTap: () => _actions.togglePin(r),
            ),
            _SwipeAction(
              key: Key('swipe-unread-${r.key}'),
              color: AppColors.of(context).textMuted,
              symbol: AppSymbols.message,
              label: ChatListActions.unreadLabel(r),
              onTap: () => _actions.toggleUnread(r),
            ),
          ],
        ),
        endActionPane: ActionPane(
          motion: const DrawerMotion(),
          extentRatio: 0.48,
          children: [
            _SwipeAction(
              key: Key('swipe-mute-${r.key}'),
              color: AppColors.of(context).warning,
              symbol: AppSymbols.bellSlash,
              label: r.muted ? 'Unmute' : 'Mute',
              onTap: () => _actions.mute(context, r),
            ),
            _SwipeAction(
              key: Key('swipe-delete-${r.key}'),
              color: AppColors.of(context).danger,
              symbol: AppSymbols.trash,
              label: 'Delete',
              onTap: () => _actions.delete(context, r),
            ),
          ],
        ),
        child: _contextMenu(r, tile),
      ),
    );
  }

  /// Long-press. Apple: the iOS context menu with the last two messages as the preview (spike S6). Elsewhere, or when
  /// [ChatListActions.useContextMenu] is off: the same entries in an action sheet.
  Widget _contextMenu(ConversationRow r, Widget tile) {
    final apple = Theme.of(context).platform == TargetPlatform.iOS || Theme.of(context).platform == TargetPlatform.macOS;
    if (!apple || !ChatListActions.useContextMenu) {
      return GestureDetector(
        key: Key('longpress-${r.key}'),
        behavior: HitTestBehavior.opaque,
        onLongPress: () => _actions.showMenuSheet(context, r, open: () => _open(r)),
        child: tile,
      );
    }
    final entries = _actions.menuEntries(r);
    return CupertinoContextMenu.builder(
      enableHapticFeedback: true,
      actions: [
        for (final e in entries)
          CupertinoContextMenuAction(
            key: Key('menu-${_menuKeyName(e.id)}-${r.key}'),
            isDestructiveAction: e.destructive,
            trailingIcon: e.symbol.apple,
            onPressed: () {
              Navigator.of(context, rootNavigator: true).pop();
              _actions.perform(context, r, e.id, open: () => _open(r));
            },
            child: Text(e.label),
          ),
      ],
      // The same builder serves the row in the list (which must keep its height) and the open menu (a PopupRoute): only the
      // menu shows the preview.
      builder: (context, animation) =>
          animation.value >= CupertinoContextMenu.animationOpensAt && ModalRoute.of(context) is PopupRoute ? _Preview(controller: _c, row: r) : tile,
    );
  }

  static String _menuKeyName(ChatMenuId id) => switch (id) {
        ChatMenuId.copyKey => 'copykey',
        ChatMenuId.markUnread => 'unread',
        _ => id.name,
      };
}

class _SwipeAction extends StatelessWidget {
  final Color color;
  final AppSymbol symbol;
  final String label;
  final VoidCallback onTap;
  const _SwipeAction({super.key, required this.color, required this.symbol, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return CustomSlidableAction(
      onPressed: (_) => onTap(),
      backgroundColor: color,
      foregroundColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Semantics(
        label: label,
        button: true,
        excludeSemantics: true,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppSymbolIcon(symbol, size: 22, color: Colors.white),
            const SizedBox(height: 4),
            Text(label, maxLines: 1, style: AppType.footnote.copyWith(color: Colors.white, fontWeight: FontWeight.w600), textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3)),
          ],
        ),
      ),
    );
  }
}

/// The long-press preview: the last two messages as static bubbles.
class _Preview extends StatelessWidget {
  final ChatController controller;
  final ConversationRow row;
  const _Preview({required this.controller, required this.row});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final msgs = controller.service.page(row.key, limit: 2).messages.reversed.toList();
    // `CupertinoContextMenu.builder` builds this both in the list slot (tight, one row high) and in the open menu, so the
    // preview takes whatever size it is given (up to 300 x 260 when loose) and clips: a window onto the newest messages.
    final wanted = msgs.isEmpty ? 72.0 : (28.0 + 84.0 * msgs.length).clamp(72.0, 260.0);
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.hasTightWidth ? box.maxWidth : box.maxWidth.clamp(0.0, 300.0);
        final h = box.hasTightHeight ? box.maxHeight : (box.hasBoundedHeight ? box.maxHeight.clamp(0.0, wanted) : wanted);
        return SizedBox(
          width: w,
          height: h,
          child: Container(
            key: const Key('chat-preview'),
            clipBehavior: Clip.antiAlias,
            padding: const EdgeInsets.all(Gap.m),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Corners.card)),
            child: msgs.isEmpty
                ? Center(child: Text('No messages yet', style: AppType.body.copyWith(color: c.textMuted)))
                : ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.bottomCenter,
                      minHeight: 0,
                      maxHeight: double.infinity,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final m in msgs)
                            IgnorePointer(child: MessageBubble.single(message: m, showSender: row.isChannel || row.kind == RowKind.room, radioConnected: controller.radioConnected)),
                        ],
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.l, Layout.screenMargin, Gap.xs),
        child: Text(text.toUpperCase(), style: AppType.footnote.copyWith(color: c.textMuted, letterSpacing: 0.4)),
      ),
    );
  }
}

class _MessageHit extends StatelessWidget {
  final ChatMessage message;
  final String title;
  final DateTime now;
  final VoidCallback onTap;
  const _MessageHit({required this.message, required this.title, required this.now, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final stamp = listStamp(context, message.tsLocalMs, now: now);
    return Semantics(
      button: true,
      container: true,
      label: '$title, $stamp. ${message.text}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: Hit.min),
            padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.headline)),
                  Text(stamp, style: AppType.subhead.copyWith(color: c.textMuted)),
                ]),
                Text(message.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.subhead.copyWith(color: c.textMuted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Three static placeholder rows while the radio's contacts and channels are being read (not the empty state).
class ChatsSkeleton extends StatelessWidget {
  const ChatsSkeleton({super.key});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final bar = c.textMuted.withValues(alpha: 0.18);
    return Semantics(
      liveRegion: true,
      label: 'Reading channels from your radio',
      child: Column(
        key: const Key('chats-skeleton'),
        children: [
          Padding(
            padding: const EdgeInsets.all(Layout.screenMargin),
            child: Row(children: [
              const CupertinoActivityIndicator(),
              const SizedBox(width: Gap.s),
              Expanded(child: Text('Reading channels from your radio…', style: AppType.subhead.copyWith(color: c.textMuted))),
            ]),
          ),
          for (var i = 0; i < 3; i++)
            ExcludeSemantics(
              child: Container(
                height: kRowMinHeight + 8,
                padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: 10),
                child: Row(children: [
                  Container(width: kAvatarSize, height: kAvatarSize, decoration: BoxDecoration(color: bar, shape: BoxShape.circle)),
                  const SizedBox(width: Gap.m),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      FractionallySizedBox(widthFactor: 0.5, child: Container(height: 14, decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(7)))),
                      const SizedBox(height: 10),
                      FractionallySizedBox(widthFactor: 0.8, child: Container(height: 12, decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(6)))),
                    ]),
                  ),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}

/// Connected (or at least known) radio, nothing in the list yet.
class _NothingYet extends StatelessWidget {
  final ChatController controller;
  final bool connected;
  final VoidCallback? onNew;
  final VoidCallback? onConnect;
  const _NothingYet({required this.controller, required this.connected, this.onNew, this.onConnect});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final t = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            key: const Key('chats-empty'),
            mainAxisSize: MainAxisSize.min,
            children: [
              AppSymbolIcon(AppSymbols.message, size: 56, color: c.textMuted),
              const SizedBox(height: Gap.m),
              Text('No conversations yet', style: t.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: Gap.xs),
              Text(
                connected ? 'Join Public to talk with everyone in range.' : 'Your radio is not connected.',
                style: t.textTheme.bodyMedium?.copyWith(color: c.textMuted),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Gap.l),
              CupertinoButton.filled(
                key: const Key('join-public-empty'),
                minimumSize: const Size(Hit.min, Hit.min),
                onPressed: connected
                    ? () => runChannelAction(context, controller, () => controller.admin.joinPublic(controller.radioId ?? ''), what: 'Public')
                    : onNew,
                child: Text(connected ? 'Join Public channel' : 'New chat'),
              ),
              if (!connected && onConnect != null)
                CupertinoButton(
                  key: const Key('connect-empty'),
                  minimumSize: const Size(Hit.min, Hit.min),
                  onPressed: onConnect,
                  child: const Text('Connect radio'),
                ),
              if (connected)
                CupertinoButton(
                  key: const Key('announce-empty'),
                  minimumSize: const Size(Hit.min, Hit.min),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AdvertsScreen())),
                  child: const Text('Announce'),
                ),
              const MeshTrackChatCard(padding: EdgeInsets.only(top: Gap.l)),
            ],
          ),
        ),
      ),
    );
  }
}
