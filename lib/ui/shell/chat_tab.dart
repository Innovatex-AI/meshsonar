// The Chats and Contacts tabs: a large title with its buttons, a collapsing search field and the content as slivers.
//   Chats tab (messaging plan r2, 4.1; MeshCore One): title "Chats", the radio button, a filter (All, Unread, DMs,
//     Channels, Rooms), one compose icon with "New Chat" and "New Channel", search, and ONE list. No segments, no banner,
//     no tips, no "Mark all read".
//   Contacts tab: Contacts | Heard (on the radio; heard and not a contact yet), with the radio's status banner. The labels
//     carry the counts. The first segment is the default; the chosen one is remembered for the session.
//
// Wide screens (>= 900 dp of tab width, Split View and Stage Manager included) keep the two-column layout: this shell in a
// 380 dp sidebar and the open conversation in a detail column ([ConversationPaneScope]).
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../chat/chat_list_extras.dart';
import '../chat/chats_list_view.dart' show filterLabel;
import '../chat/conversation_screen.dart' show ConversationPaneScope;
import '../design/app_surfaces.dart' show AppAction, AppMenuAnchor;
import '../design/app_haptics.dart';
import '../design/app_symbols.dart';
import '../design/app_widgets.dart';
import '../design/state_views.dart';
import '../design/tokens.dart';
import '../drive/drive_controls.dart' show openConnect;
import 'chat_tab_host.dart';
import '../radio/radio_bar_button.dart';

/// The segments. On the Contacts tab: [contacts] is who is on the radio, [heard] who it heard and has not added.
enum ChatShellSegment { chats, contacts, channels, heard }

/// Which of the two tabs a [RedesignedChatTab] is.
enum ChatTabKind {
  messages('Chats', AppTab.chat, [ChatShellSegment.chats]),
  contacts('Contacts', AppTab.contacts, [ChatShellSegment.contacts, ChatShellSegment.heard]);

  final String title;
  final AppTab tab;
  final List<ChatShellSegment> segments;
  const ChatTabKind(this.title, this.tab, this.segments);
}

String _segmentLabel(ChatShellSegment s, ChatTabProvider p) => switch (s) {
      ChatShellSegment.chats => 'Chats',
      ChatShellSegment.channels => 'Channels',
      ChatShellSegment.contacts => p.contactCount == 0 ? 'Contacts' : 'Contacts ${p.contactCount}',
      ChatShellSegment.heard => p.newHeard == 0 ? 'Heard' : 'Heard ${p.newHeard} new',
    };

class ChatTab extends StatelessWidget {
  final ChatTabKind kind;
  const ChatTab({super.key, this.kind = ChatTabKind.messages});
  @override
  Widget build(BuildContext context) => RedesignedChatTab(kind: kind);
}

class RedesignedChatTab extends StatefulWidget {
  final ChatTabKind kind;
  const RedesignedChatTab({super.key, this.kind = ChatTabKind.messages});
  @override
  State<RedesignedChatTab> createState() => RedesignedChatTabState();
}

class RedesignedChatTabState extends State<RedesignedChatTab> {
  /// Remembered for the session (process), never saved: a cold launch starts on each tab's first segment.
  static final Map<ChatTabKind, ChatShellSegment> _sessionSegments = {};

  /// Back to a cold launch (tests).
  @visibleForTesting
  static void resetSession() => _sessionSegments.clear();

  /// From this tab width the Chat tab is two columns.
  static const double splitWidth = 900;
  static const double sidebarWidth = 380;

  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _fixture = DebugFixtureChat();
  Widget? _pane;

  /// The radio whose chat [_pane] shows. Another radio has its own chats: the pane closes when the radio changes.
  String? _paneRadio;
  ShellController? _shell;
  int _seenReselect = 0;

  ChatShellSegment get _segment => _sessionSegments[widget.kind] ?? widget.kind.segments.first;
  int _seenNodesRequest = 0;

  ChatTabProvider? get _provider =>
      ChatTabHost.provider.value ?? (chatFixturesAllowed && ChatTabHost.debugFixtures.value ? _fixture : null);

  @override
  void dispose() {
    _shell?.contactsNodesRequest.removeListener(_onNodesRequest);
    _scroll.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = ShellScope.maybeOf(context);
    if (!identical(shell, _shell)) {
      _shell?.contactsNodesRequest.removeListener(_onNodesRequest);
      _shell = shell;
      _seenReselect = shell?.reselectCount ?? 0;
      if (widget.kind == ChatTabKind.contacts && shell != null) {
        shell.contactsNodesRequest.addListener(_onNodesRequest);
        if (shell.contactsNodesRequest.value != _seenNodesRequest) WidgetsBinding.instance.addPostFrameCallback((_) => _onNodesRequest());
      }
    }
    if (shell != null && shell.reselectCount != _seenReselect) {
      _seenReselect = shell.reselectCount;
      // Tapping the tab again: back to the top of the list.
      if (shell.tab == widget.kind.tab && _scroll.hasClients && _scroll.offset > 0) {
        _scroll.animateTo(0, duration: Motion.of(context, Motion.sheet), curve: Curves.easeOut);
      }
    }
  }

  /// Something asked for the Contacts list (ShellController.showContacts), perhaps for its repeaters.
  void _onNodesRequest() {
    final shell = _shell;
    if (!mounted || shell == null) return;
    _seenNodesRequest = shell.contactsNodesRequest.value;
    if (shell.contactsWantNodes) _provider?.showRepeaters();
    _select(ChatShellSegment.contacts, haptic: false);
  }

  void _select(ChatShellSegment s, {bool haptic = true}) {
    if (s == _segment || !widget.kind.segments.contains(s)) return;
    if (haptic) AppHaptics.selection(); // segment change (plan 2.2)
    setState(() {
      _sessionSegments[widget.kind] = s;
      _search.clear();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([ChatTabHost.provider, ChatTabHost.debugFixtures]),
      builder: (context, _) {
        final p = _provider;
        final c = AppColors.of(context);
        return CallbackShortcuts(
          bindings: {
            if (widget.kind.segments.length > 1) const SingleActivator(LogicalKeyboardKey.digit1, meta: true): () => _select(widget.kind.segments[0]),
            if (widget.kind.segments.length > 1) const SingleActivator(LogicalKeyboardKey.digit2, meta: true): () => _select(widget.kind.segments[1]),
            const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () => _searchFocus.requestFocus(),
            if (p != null && widget.kind == ChatTabKind.messages) SingleActivator(LogicalKeyboardKey.keyN, meta: true): () => p.newChat(context),
            // Quick switcher: iPad width only (the split layout), like the other desktop-style shortcuts.
            if (p != null && MediaQuery.sizeOf(context).width >= splitWidth) SingleActivator(LogicalKeyboardKey.keyK, meta: true): () => p.quickSwitch(context),
          },
          child: Focus(
            autofocus: true,
            child: ColoredBox(
              color: c.bg,
              child: p == null ? _noChatYet(context) : _withProvider(context, p),
            ),
          ),
        );
      },
    );
  }

  Widget _noChatYet(BuildContext context) {
    final s = AppScope.of(context);
    if (widget.kind == ChatTabKind.contacts) {
      return SafeArea(
        child: AppEmptyView(
          key: const Key('contacts-empty'),
          symbol: AppSymbols.person2,
          title: s.connected ? 'Contacts are getting ready' : 'Connect a radio to see your contacts',
          message: s.connected ? 'Your radio is connected. Contacts appear here in a moment.' : 'People, repeaters and rooms come from your MeshCore radio.',
          actionLabel: s.connected ? null : 'Connect radio',
          onAction: s.connected ? null : () => openConnect(context),
        ),
      );
    }
    return SafeArea(
      child: AppEmptyView(
        key: const Key('chat-empty'),
        symbol: AppSymbols.message,
        // Build 76: the same words as the Chats list's own empty state.
        title: s.connected ? 'Chat is getting ready' : 'Connect a radio to start chatting',
        message: s.connected ? 'Your radio is connected. Chats appear here in a moment.' : 'Messages go out over your MeshCore radio.',
        actionLabel: s.connected ? 'Open Map' : 'Connect radio',
        onAction: s.connected ? () => ShellController.of(context)?.select(AppTab.drive) : () => openConnect(context),
      ),
    );
  }

  Widget _withProvider(BuildContext context, ChatTabProvider p) {
    return ListenableBuilder(
      listenable: p.changes,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          // The Contacts tab is one column at every width: a profile opens as its own page.
          if (box.maxWidth < splitWidth || widget.kind == ChatTabKind.contacts) {
            if (_pane != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) setState(() => _pane = null);
              });
            }
            return _scrollView(context, p);
          }
          if (_pane != null && _paneRadio != p.radioId) {
            _pane = null;
          }
          final selected = switch (_pane?.key) {
            ValueKey<String>(value: final v) when v.startsWith('pane-') => v.substring(5),
            _ => null,
          };
          return ConversationPaneScope(
            show: (w) => setState(() {
              _pane = w;
              _paneRadio = p.radioId;
            }),
            child: Row(
              children: [
                SizedBox(width: sidebarWidth, child: _scrollView(context, p, selectedKey: selected)),
                const VerticalDivider(width: 1),
                Expanded(
                  child: _pane ??
                      const AppEmptyView(
                        key: Key('chat-pane-empty'),
                        symbol: AppSymbols.message,
                        title: 'Select a conversation',
                        message: 'Pick one on the left, or start a new one.',
                      ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _searchField() => CupertinoSearchTextField(
        key: const Key('chat-search-field'),
        controller: _search,
        focusNode: _searchFocus,
        placeholder: 'Search conversations',
        onChanged: (_) => setState(() {}),
        onSuffixTap: () => setState(_search.clear),
      );

  /// The filter button (MeshCore One ChatFilter): its menu ticks the filter in use; the button is filled while a filter
  /// other than All is on.
  /// The filter menu's one entry that is not a filter.
  static const _byName = 'by-name';

  Widget _filterButton(BuildContext context, ChatListExtras extras) {
    final c = AppColors.of(context);
    return ValueListenableBuilder<ChatFilter>(
      valueListenable: extras.filter,
      builder: (context, f, _) => AppMenuAnchor<Object>(
        sheetKey: const Key('chat-filter-menu'),
        actions: [
          for (final v in ChatFilter.values) AppAction(filterLabel(v), v, checked: v == f, key: Key('chat-filter-${v.name}')),
          AppAction('Sort channels by name', _byName, checked: extras.channelsByName, key: const Key('chat-channels-by-name')),
        ],
        onSelected: (v) {
          if (v is ChatFilter) {
            extras.filter.value = v;
          } else {
            final on = !extras.channelsByName;
            extras.channelsByName = on;
            if (on) extras.filter.value = ChatFilter.channels; // the list it sorts
          }
          if (_scroll.hasClients) _scroll.jumpTo(0);
        },
        builder: (context, open) => Semantics(
          label: f == ChatFilter.all ? 'Filter' : 'Filter: ${filterLabel(f)}',
          button: true,
          excludeSemantics: true,
          onTap: open,
          child: CupertinoButton(
            key: const Key('chat-filter'),
            padding: EdgeInsets.zero,
            minimumSize: const Size(Hit.min, Hit.min),
            onPressed: open,
            child: Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: f == ChatFilter.all ? null : c.accent, shape: BoxShape.circle),
              child: AppSymbolIcon(AppSymbols.lineDecrease, size: 20, color: f == ChatFilter.all ? c.accent : c.onAccent),
            ),
          ),
        ),
      ),
    );
  }

  /// The compose icon with "New Chat" and "New Channel" (MeshCore One ChatsListModifiers).
  Widget _composeButton(BuildContext context, ChatTabProvider p) {
    final c = AppColors.of(context);
    return AppMenuAnchor<int>(
      sheetKey: const Key('chat-compose-menu'),
      actions: const [
        AppAction('New Chat', 0, symbol: AppSymbols.person, key: Key('compose-new-chat')),
        AppAction('New Channel', 1, symbol: AppSymbols.numberSign, key: Key('compose-new-channel')),
      ],
      onSelected: (v) => v == 0 ? p.newChat(context) : p.newChannel(context),
      builder: (context, open) => Semantics(
        label: 'New',
        button: true,
        excludeSemantics: true,
        onTap: open,
        child: CupertinoButton(
          key: const Key('chat-new'),
          padding: EdgeInsets.zero,
          minimumSize: const Size(Hit.min, Hit.min),
          onPressed: open,
          child: AppSymbolIcon(AppSymbols.squareAndPencil, size: 22, color: c.accent),
        ),
      ),
    );
  }

  Widget _scrollView(BuildContext context, ChatTabProvider p, {String? selectedKey}) {
    final c = AppColors.of(context);
    final seg = _segment;
    final args = ChatTabArgs(
      query: _search.text,
      selectedKey: selectedKey,
      onConnect: () => openConnect(context),
      onOpened: () {
        if (_search.text.isNotEmpty) setState(_search.clear);
      },
    );
    final translucent = !Blur.opaque(context);
    return CustomScrollView(
      key: const Key('chat-scroll'),
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      slivers: [
        CupertinoSliverNavigationBar(
          largeTitle: Text(widget.kind.title),
          transitionBetweenRoutes: false,
          automaticallyImplyLeading: false,
          // Dec 6 2026: the radio is one tap away on every tab (lib/ui/radio/radio_bar_button.dart). On the left, so the
          // actions on the right (Mark all read, New, map, add) keep their room on the narrowest phone.
          // Phones only: on the iPad's wide layout a leading widget took the large title out of the accessibility tree
          // (the AX matrix test); there the radio stays on the Tools and Settings bars.
          leading: MediaQuery.sizeOf(context).width < 700 ? const RadioBarButton(compact: true) : null,
          backgroundColor: translucent ? c.bg.withValues(alpha: Blur.backgroundOpacity) : c.bg,
          enableBackgroundFilterBlur: translucent,
          border: Border(bottom: BorderSide(color: c.outline.withValues(alpha: 0.35), width: 0.5)),
          // Bar buttons keep their size at every text size, as iOS bar buttons do (iOS shows them large in the Large Content
          // Viewer instead): "Mark all read" and "New" then fit beside the large title on every width, the iPad sidebar too.
          trailing: MediaQuery.withNoTextScaling(
            child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (seg == ChatShellSegment.contacts && p.contactsMapAction(context) != null)
              Semantics(
                label: 'Contacts map',
                button: true,
                excludeSemantics: true,
                onTap: p.contactsMapAction(context),
                child: CupertinoButton(
                  key: const Key('chat-contacts-map'),
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(Hit.min, Hit.min),
                  onPressed: p.contactsMapAction(context),
                  child: AppSymbolIcon(AppSymbols.map, size: 22, color: c.accent),
                ),
              ),
            if (widget.kind == ChatTabKind.contacts && p.addContactAction(context) != null)
              Semantics(
                label: 'Add contact',
                button: true,
                excludeSemantics: true,
                onTap: p.addContactAction(context),
                child: CupertinoButton(
                  key: const Key('chat-add-contact'),
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(Hit.min, Hit.min),
                  onPressed: p.addContactAction(context),
                  child: AppSymbolIcon(AppSymbols.personBadgePlus, size: 22, color: c.accent),
                ),
              ),
            if (widget.kind == ChatTabKind.messages && p is ChatListExtras) _filterButton(context, p as ChatListExtras),
            if (widget.kind == ChatTabKind.messages) _composeButton(context, p),
          ]),
          ),
        ),
        if (widget.kind == ChatTabKind.messages) CupertinoSliverRefreshControl(onRefresh: p.refresh),
        if (widget.kind.segments.length > 1)
          SliverPersistentHeader(
            pinned: true,
            delegate: _SegmentHeader(kind: widget.kind, provider: p, selected: seg, onChanged: _select, translucent: translucent, colors: c),
          ),
        // MeshCore One's Chats has no connection banner (the composer says it in a thread); Contacts keeps it.
        if (widget.kind == ChatTabKind.contacts) SliverToBoxAdapter(child: _StatusBanner(onConnect: () => openConnect(context))),
        if (widget.kind == ChatTabKind.messages)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
              child: _searchField(),
            ),
          ),
        switch (seg) {
          ChatShellSegment.chats || ChatShellSegment.channels => p.chatsSliver(context, args),
          ChatShellSegment.heard => SliverFillRemaining(hasScrollBody: true, child: p.heardSegment(context, onConnect: () => openConnect(context))),
          ChatShellSegment.contacts => SliverFillRemaining(
              hasScrollBody: true, child: p.contactsSegment(context, seeHeard: () => _select(ChatShellSegment.heard), onConnect: () => openConnect(context))),
        },
      ],
    );
  }
}

/// The pinned segment control: 32 pt visual, 44 pt tall hit area, its own blur and hairline once content scrolls under it.
class _SegmentHeader extends SliverPersistentHeaderDelegate {
  final ChatTabKind kind;
  final ChatTabProvider provider;
  final ChatShellSegment selected;
  final ValueChanged<ChatShellSegment> onChanged;
  final bool translucent;

  /// The theme's colours: a light / dark switch redraws the header (the selected segment is teal in both).
  final AppColors colors;
  const _SegmentHeader({required this.kind, required this.provider, required this.selected, required this.onChanged, required this.translucent, required this.colors});

  static const double extent = 60;
  @override
  double get minExtent => extent;
  @override
  double get maxExtent => extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final c = AppColors.of(context);
    final bar = Container(
      height: extent,
      padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: 4),
      decoration: BoxDecoration(
        color: translucent && overlapsContent ? c.bg.withValues(alpha: Blur.backgroundOpacity) : c.bg,
        border: overlapsContent ? Border(bottom: BorderSide(color: c.outline.withValues(alpha: 0.35), width: 0.5)) : null,
      ),
      child: MediaQuery(
        // A segmented control keeps its 13 pt labels at every text size, as UIKit's does; the rest of the tab scales.
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
        child: Semantics(
          container: true,
          label: kind == ChatTabKind.contacts ? 'Contact sections' : 'Chat sections',
          // The counts in the labels follow the radio.
          child: ListenableBuilder(listenable: provider.contactChanges, builder: (context, _) => CupertinoSlidingSegmentedControl<ChatShellSegment>(
            key: const Key('chat-segments'),
            groupValue: selected,
            // C-V1: the selected segment is the app's teal selected style (it was a grey nearly the colour of its track).
            thumbColor: c.selected,
            backgroundColor: c.textMuted.withValues(alpha: 0.16),
            padding: const EdgeInsets.all(2),
            children: {
              for (final seg in kind.segments) seg: _SegmentLabel(_segmentLabel(seg, provider), selected: selected == seg, key: Key('segment-${seg.name}')),
            },
            onValueChanged: (v) {
              if (v != null) onChanged(v);
            },
          )),
        ),
      ),
    );
    if (translucent && overlapsContent) {
      return ClipRect(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: Blur.sigma, sigmaY: Blur.sigma), child: bar));
    }
    return bar;
  }

  @override
  bool shouldRebuild(_SegmentHeader old) => old.kind != kind || !identical(old.provider, provider) || old.selected != selected || old.translucent != translucent || !identical(old.colors, colors);
}

/// One banner for every offline wording (audit 2.2): shown only when the radio is not connected.
class _StatusBanner extends StatelessWidget {
  final VoidCallback onConnect;
  const _StatusBanner({required this.onConnect});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    if (s.connected) return const SizedBox.shrink();
    final trying = s.connecting || s.reconnecting;
    return ChatStatusBanner(
      key: const Key('chat-status-banner'),
      kind: StatusBannerKind.warning,
      message: trying
          ? 'Reconnecting to your radio…'
          : 'Radio not connected',
      actionLabel: trying ? null : 'Connect',
      onAction: onConnect,
    );
  }
}

/// One segment label: at least 44 pt tall so the segment is a full-size target (the label stays 13 pt).
class _SegmentLabel extends StatelessWidget {
  final String label;
  final bool selected;
  const _SegmentLabel(this.label, {this.selected = false, super.key});
  @override
  // Three segments on a 320-375 pt phone leave about 100 pt each: one line, shrunk to fit rather than wrapped.
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Hit.min),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label,
                  maxLines: 1,
                  softWrap: false,
                  style: selected ? TextStyle(color: AppColors.of(context).onSelected, fontWeight: FontWeight.w600) : null),
            ),
          ),
        ),
      );
}
