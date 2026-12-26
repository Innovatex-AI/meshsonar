// The Chats list (messaging plan r2, 4.1; MeshCore One's conversation list): ONE list of people, channels and rooms,
// newest first. With something pinned it has two headed sections, "Pinned" and "Chats"; with nothing pinned no header.
// A filter (All, Unread, DMs, Channels, Rooms; Unread leaves muted chats out) and search sit in the tab's chrome; search
// finds chat names and saved message text, in two groups ("Conversations", "Messages").
//
// A SLIVER, so the Chat tab shell can scroll it under the large title and the search field.
//
// Swipe (iOS and Android): leading, read toggle and pin; trailing, delete and mute. Long-press: read toggle, Mentions only
// (channels), Mute, Pin, Delete (the iOS context menu with the newest messages as the preview; a bottom sheet on
// Android). Screen readers get the same actions.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../app/chat_controller.dart';
import '../../chat/chat_copy.dart';
import '../../chat/contact_manager.dart' show SyncPhase;
import '../../chat/conversation_row.dart';
import '../../chat/models.dart';
import '../../chat/quick_replies.dart' show ChatPref, loadChatPref;
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/state_views.dart';
import '../design/tokens.dart';
import 'channel_flows.dart';
import 'chat_list_actions.dart';
import 'chat_navigation.dart';
import 'chat_search_screen.dart';
import 'conversation_tile.dart';
import 'message_bubble.dart';

/// The empty state of each filter (MeshCore One's wording, in MeshSonar's words).
({String title, String body}) filterEmptyText(ChatFilter f) => switch (f) {
      ChatFilter.all => (title: 'No conversations', body: 'Start one from the Contacts tab, or join a channel.'),
      ChatFilter.unread => (title: 'No unread messages', body: 'You\'re all caught up.'),
      ChatFilter.dms => (title: 'No direct messages', body: 'Start one from the Contacts tab.'),
      ChatFilter.channels => (title: 'No channels', body: 'Join one with the compose button.'),
      ChatFilter.rooms => (title: 'No rooms', body: 'Join a room from its page in Contacts.'),
    };

/// The filter's name in its menu and on the tab.
String filterLabel(ChatFilter f) => switch (f) {
      ChatFilter.all => 'All',
      ChatFilter.unread => 'Unread',
      ChatFilter.dms => 'Direct messages',
      ChatFilter.channels => 'Channels',
      ChatFilter.rooms => 'Rooms',
    };

class ChatsListView extends StatefulWidget {
  final ChatController controller;
  final ChatNavigator navigator;

  /// Search text from the shell; empty = the whole list.
  final String query;

  /// The conversation open in the detail pane on a wide screen (highlighted).
  final String? selectedKey;

  /// "Connect radio" in the no-radio state.
  final VoidCallback? onConnect;

  /// New Channel (the empty state offers it).
  final VoidCallback? onNewChannel;

  /// Called after the person opens a conversation (the shell clears its search).
  final VoidCallback? onOpened;

  final ChatFilter filter;
  final VoidCallback? onClearFilter;

  const ChatsListView({
    super.key,
    required this.controller,
    required this.navigator,
    this.query = '',
    this.selectedKey,
    this.onConnect,
    this.onNewChannel,
    this.onOpened,
    this.filter = ChatFilter.all,
    this.onClearFilter,
  });

  @override
  State<ChatsListView> createState() => _ChatsListViewState();
}

class _ChatsListViewState extends State<ChatsListView> {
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
    // Swiping one row closes the row that was open.
    return SlidableAutoCloseBehavior(
      child: ListenableBuilder(
        listenable: Listenable.merge([_c, _c.rooms]),
        builder: (context, _) {
          final all = _c.conversationRows();
          final q = widget.query.trim().toLowerCase();
          if (all.isEmpty) return _emptyState();
          if (q.isNotEmpty) return _searchResults(all.where((r) => _matches(r, q)).toList(), all, q);
          var rows = [for (final r in all) if (r.shownUnder(widget.filter)) r];
          if (widget.filter == ChatFilter.channels && loadChatPref(_c.store, ChatPref.channelsByName)) rows = channelsByName(rows);
          if (rows.isEmpty) return _filterEmpty();
          return _list(rows);
        },
      ),
    );
  }

  bool _matches(ConversationRow r, String q) => r.title.toLowerCase().contains(q) || (r.contactKey ?? '').toLowerCase().startsWith(q);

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
    final t = filterEmptyText(ChatFilter.all);
    return SliverFillRemaining(
      hasScrollBody: false,
      child: AppEmptyView(
        key: const Key('chats-empty'),
        symbol: AppSymbols.message,
        title: t.title,
        message: t.body,
        actionLabel: connected ? 'Join the Public channel' : null,
        onAction: connected ? () => runChannelAction(context, _c, () => _c.admin.joinPublic(_c.radioId ?? ''), what: 'Public') : null,
      ),
    );
  }

  Widget _filterEmpty() {
    final t = filterEmptyText(widget.filter);
    return SliverFillRemaining(
      hasScrollBody: false,
      child: AppEmptyView(
        key: Key('chats-empty-${widget.filter.name}'),
        symbol: widget.filter == ChatFilter.unread ? AppSymbols.checkmarkBubble : AppSymbols.message,
        title: t.title,
        message: t.body,
        actionLabel: widget.onClearFilter == null ? null : 'Clear filter',
        onAction: widget.onClearFilter,
      ),
    );
  }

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
          SliverList.builder(itemCount: rows.length, itemBuilder: (context, i) => Column(children: [_tile(rows[i]), const RowDivider()])),
        ],
        if (hits.isNotEmpty) ...[
          const SliverToBoxAdapter(child: _SectionHeader('Messages')),
          SliverList.builder(
            key: const Key('chats-message-hits'),
            itemCount: hits.length,
            itemBuilder: (context, i) {
              final m = hits[i];
              final row = byKey[m.convKey];
              return Column(children: [
                _MessageHit(
                  message: m,
                  title: row?.title ?? _c.service.conversation(m.convKey)?.title ?? 'Conversation',
                  now: _c.now(),
                  // A message hit opens the chat at that message (MeshCore One GlobalSearchResultsView).
                  onTap: () {
                    widget.navigator.openMessage(context, m.convKey, m.id, title: row?.title);
                    widget.onOpened?.call();
                  },
                ),
                const RowDivider(),
              ]);
            },
          ),
        ],
      ],
    );
  }

  // ------------------------------------------------------------------ the list

  Widget _list(List<ConversationRow> rows) {
    final pinned = [for (final r in rows) if (r.pinned) r];
    final rest = [for (final r in rows) if (!r.pinned) r];
    return SliverMainAxisGroup(
      slivers: [
        if (pinned.isNotEmpty) ...[
          const SliverToBoxAdapter(child: _SectionHeader('Pinned', key: Key('section-pinned'))),
          _rows(pinned),
          if (rest.isNotEmpty) const SliverToBoxAdapter(child: _SectionHeader('Chats', key: Key('section-chats'))),
        ] else
          const SliverToBoxAdapter(child: SizedBox(height: Gap.xs)),
        if (rest.isNotEmpty) _rows(rest),
        const SliverToBoxAdapter(child: SizedBox(height: Gap.xl)),
      ],
    );
  }

  Widget _rows(List<ConversationRow> rows) => SliverList(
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
      );

  Widget _tile(ConversationRow r) {
    final stamp = rowStamp(context, r.lastTsMs, now: _c.now());
    final actions = {
      CustomSemanticsAction(label: ChatListActions.unreadLabel(r)): () => _actions.toggleUnread(r),
      CustomSemanticsAction(label: r.pinned ? 'Unpin' : 'Pin'): () => _actions.togglePin(r),
      CustomSemanticsAction(label: r.muted ? 'Unmute' : 'Mute'): () => _actions.toggleMute(r.key, muted: r.muted),
      if (r.isChannel) CustomSemanticsAction(label: r.mentionsOnly ? 'All messages' : 'Mentions only'): () => _actions.toggleMentionsOnly(r),
      const CustomSemanticsAction(label: 'Delete'): () => _actions.delete(context, r),
    };
    final key = r.contactKey;
    final tile = ConversationTile(
      key: Key('conv-${r.key}'),
      row: r,
      stamp: stamp,
      selected: widget.selectedKey == r.key,
      onTap: () => _open(r),
      actions: actions,
      showPreview: loadChatPref(_c.store, ChatPref.showChatPreviews),
      roomLoggedIn: r.isRoom && key != null ? _c.rooms.isLoggedIn(key) : null,
    );
    final c = AppColors.of(context);
    return KeyedSubtree(
      key: ValueKey('row-${r.key}'),
      child: Slidable(
        key: ValueKey('slide-${r.key}'),
        startActionPane: ActionPane(
          motion: const DrawerMotion(),
          extentRatio: 0.48,
          children: [
            _SwipeAction(key: Key('swipe-unread-${r.key}'), color: c.accent, symbol: AppSymbols.message, label: r.unread > 0 || r.markedUnread ? 'Read' : 'Unread', onTap: () => _actions.toggleUnread(r)),
            _SwipeAction(
                key: Key('swipe-pin-${r.key}'), color: c.textMuted, symbol: r.pinned ? AppSymbols.pin : AppSymbols.pinFill, label: r.pinned ? 'Unpin' : 'Pin', onTap: () => _actions.togglePin(r)),
          ],
        ),
        endActionPane: ActionPane(
          motion: const DrawerMotion(),
          extentRatio: 0.48,
          children: [
            _SwipeAction(key: Key('swipe-delete-${r.key}'), color: c.danger, symbol: AppSymbols.trash, label: 'Delete', onTap: () => _actions.delete(context, r)),
            _SwipeAction(
                key: Key('swipe-mute-${r.key}'),
                color: c.surfaceHigh,
                ink: c.textPrimary,
                symbol: r.muted ? AppSymbols.bell : AppSymbols.bellSlash,
                label: r.muted ? 'Unmute' : 'Mute',
                onTap: () => _actions.toggleMute(r.key, muted: r.muted)),
          ],
        ),
        child: _contextMenu(r, tile),
      ),
    );
  }

  /// Long-press. Apple: the iOS context menu with the newest messages as the preview. Android (and where the context menu
  /// is switched off): the same items in a bottom sheet.
  Widget _contextMenu(ConversationRow r, Widget tile) {
    final apple = Theme.of(context).platform == TargetPlatform.iOS || Theme.of(context).platform == TargetPlatform.macOS;
    if (!apple || !ChatListActions.useContextMenu) {
      return GestureDetector(key: Key('longpress-${r.key}'), behavior: HitTestBehavior.opaque, onLongPress: () => _actions.showMenuSheet(context, r), child: tile);
    }
    final entries = _actions.menuEntries(r);
    return CupertinoContextMenu.builder(
      enableHapticFeedback: true,
      actions: [
        for (final e in entries)
          CupertinoContextMenuAction(
            key: Key('menu-${e.id.name}-${r.key}'),
            isDestructiveAction: e.destructive,
            trailingIcon: e.symbol.apple,
            onPressed: () {
              Navigator.of(context, rootNavigator: true).pop();
              _actions.perform(context, r, e.id);
            },
            child: Text(e.label),
          ),
      ],
      // The same builder serves the row in the list (which must keep its height) and the open menu (a PopupRoute): only the
      // menu shows the preview.
      builder: (context, animation) => animation.value >= CupertinoContextMenu.animationOpensAt && ModalRoute.of(context) is PopupRoute ? _Preview(controller: _c, row: r) : tile,
    );
  }
}

class _SwipeAction extends StatelessWidget {
  final Color color;
  final Color? ink;
  final AppSymbol symbol;
  final String label;
  final VoidCallback onTap;
  const _SwipeAction({super.key, required this.color, this.ink, required this.symbol, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fg = ink ?? Colors.white;
    return CustomSlidableAction(
      onPressed: (_) => onTap(),
      backgroundColor: color,
      foregroundColor: fg,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Semantics(
        label: label,
        button: true,
        excludeSemantics: true,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          AppSymbolIcon(symbol, size: 22, color: fg),
          const SizedBox(height: 4),
          Text(label, maxLines: 1, style: AppType.footnote.copyWith(color: fg, fontWeight: FontWeight.w600), textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3)),
        ]),
      ),
    );
  }
}

/// The long-press preview: the newest two messages as static bubbles.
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
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        for (final m in msgs) IgnorePointer(child: MessageBubble.single(message: m, showSender: row.isChannel || row.isRoom)),
                      ]),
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
        child: Text(text, style: AppType.footnote.copyWith(color: c.textMuted, fontWeight: FontWeight.w600)),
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
    final stamp = rowStamp(context, message.tsLocalMs, now: now);
    return Semantics(
      button: true,
      container: true,
      label: '$title, $stamp. ${message.text}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          key: Key('message-hit-${message.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: Hit.min),
            padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.headline)),
                Text(stamp, style: AppType.subhead.copyWith(color: c.textMuted)),
              ]),
              Text(message.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.subhead.copyWith(color: c.textMuted)),
            ]),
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
                height: kRowMinHeight,
                padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: 10),
                child: Row(children: [
                  Container(width: kAvatarSize, height: kAvatarSize, decoration: BoxDecoration(color: bar, shape: BoxShape.circle)),
                  const SizedBox(width: 12),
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
