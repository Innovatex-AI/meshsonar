// ConversationScreen: one thread (a channel, a direct message or a room), shared by every chat entry point.
//
//   ConversationScreen.open(context, controller: chat, convKey: ConvKey.channel(3));
//   ConversationScreen.open(context, controller: chat, convKey: ConvKey.dm(prefix12), title: contact.displayName,
//       anchorMessageId: hit.id);                          // a search hit: lands on that message and flashes it
//
// It reads and writes only through [ChatController] (so: the local chat database and the radio, never the network,
// except link previews the person turned on).
//
// MeshCore One's thread (messaging plan r2, 4.2), in MeshSonar's colours:
//   * header: avatar, name and one grey line (a person: "Flood" / "Direct · 2 hops"; a channel: its region; a room: Guest,
//     Member, Admin or Not logged in); tapping the title opens Info; one button: Search;
//   * bubbles (message_bubble.dart): no tail, the time inside every bubble, the status as icons;
//   * a "New messages" line above the first unread message; the thread opens with that line on screen (by the real row,
//     not an estimate), or at the bottom when nothing is unread;
//   * while reading older messages, arriving ones do not move the view: a round button counts them and goes to the bottom;
//     sending goes to the bottom;
//   * a message is read only while the app is in the foreground, this thread is the page on top, and (iPad) the Chats tab
//     is in front; coming back to it marks it read;
//   * a long-press on a bubble opens the message sheet; on a channel or room message from somebody else a tap does too, on
//     the bubble, the name or the picture: the sheet about its sender (sender_sheet.dart);
//   * the composer at the bottom; a room shows its login bar instead when it cannot post (room_bar.dart).
//
// Layout: one CustomScrollView with two lists around a centre: older messages grow up from it, newer ones down. Loading
// older pages or receiving new messages never moves what is on screen, and the centre can sit exactly on the first unread.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsService;

import '../../app/chat_controller.dart';
import '../../app/room_sessions.dart';
import '../../core/network_request.dart' show NetworkRequest;
import '../../chat/bubble_grouping.dart';
import '../../chat/chat_copy.dart';
import '../../chat/conversation_row.dart' show unreadCountLabel;
import '../../chat/db/message_repository.dart';
import '../../chat/delivery_state.dart';
import '../../chat/events.dart';
import '../../chat/message_info.dart';
import '../../chat/models.dart';
import '../../chat/quick_replies.dart' show ChatPref, loadChatPref, loadKeepScreenOn;
import '../../chat/reactions.dart';
import '../../alerts/alert_coordinator.dart' show alertPreviewText, isPositionUpdate;
import '../app.dart' show AppScope;
import '../contacts/message_details.dart' as details;
import '../contacts/cleanup_screen.dart' show CleanupScreen;
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/avatar_style.dart';
import '../design/tokens.dart';
import '../device_feedback.dart';
import '../network/analytics/site_links.dart' show isMeshSonarHost;
import '../network/open_target.dart' show openLinkTarget;
import '../radios/rooms/room_bar.dart';
import '../state_widgets.dart';
import 'channel_detail_screen.dart';
import 'channel_flows.dart';
import 'chat_navigation.dart';
import 'composer.dart';
import 'link_preview.dart';
import 'message_bubble.dart';
import 'message_format.dart';
import 'message_menu.dart';
import 'sender_sheet.dart';

/// Wide Chat tab (two columns): lists inside it open conversations in the right-hand pane through this.
class ConversationPaneScope extends InheritedWidget {
  final void Function(Widget conversation) show;
  const ConversationPaneScope({super.key, required this.show, required super.child});
  static ConversationPaneScope? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<ConversationPaneScope>();
  @override
  bool updateShouldNotify(ConversationPaneScope old) => false;
}

/// How far from the bottom (pt) the view may be before the scroll button shows (MeshCore One ChatScrollConstants).
const double scrollButtonThreshold = 40;

class ConversationScreen extends StatefulWidget {
  final ChatController controller;
  final String convKey;

  /// Shown in the bar. Null: looked up from the conversation (channel name, contact name).
  final String? title;

  /// Under the title. Null: filled in (a person's route, a channel's region, a room's login level).
  final String? subtitle;

  /// Extra bar buttons (kept for callers that add their own).
  final List<Widget> actions;

  /// Open scrolled to this message and flash it (search hits).
  final String? anchorMessageId;

  /// Room logins (tests give their own). Null = the controller's.
  final RoomSessions? rooms;

  const ConversationScreen({
    super.key,
    required this.controller,
    required this.convKey,
    this.title,
    this.subtitle,
    this.actions = const [],
    this.anchorMessageId,
    this.rooms,
  });

  static Future<void> open(
    BuildContext context, {
    required ChatController controller,
    required String convKey,
    String? title,
    String? subtitle,
    List<Widget> actions = const [],
    String? anchorMessageId,
  }) {
    // Two-column Chat on a wide screen: show it in the right-hand pane instead of pushing a page.
    final pane = ConversationPaneScope.maybeOf(context);
    if (pane != null) {
      pane.show(ConversationScreen(
          key: ValueKey('pane-$convKey'), controller: controller, convKey: convKey, title: title, subtitle: subtitle, actions: actions, anchorMessageId: anchorMessageId));
      return Future<void>.value();
    }
    return Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ConversationScreen(controller: controller, convKey: convKey, title: title, subtitle: subtitle, actions: actions, anchorMessageId: anchorMessageId),
    ));
  }

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> with WidgetsBindingObserver {
  static const int _pageSize = 40;

  /// Every loaded message, newest first.
  List<ChatMessage> _msgs = [];

  /// How many of [_msgs] (the newest) sit in the list that grows DOWN from the centre; the rest grow up.
  int _newerCount = 0;

  List<BubbleSlot> _slots = const [];
  Map<String, List<ReactionCount>> _reactions = const {};
  Set<String> _positionRunHidden = const {};
  Map<String, int> _positionRunHead = const {};

  final ComposerInbox _composerInbox = ComposerInbox();
  MessageCursor? _next;
  bool _hasNewer = false;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;

  /// The "New messages" line sits above this message.
  String? _unreadFromId;

  /// Scroll anchor of the centre (0 = top of the screen, 1 = bottom).
  double _anchor = 1.0;
  final Key _centerKey = const ValueKey('conv-center');
  final GlobalKey _bottomKey = GlobalKey();

  /// Messages that arrived while the view was away from the bottom.
  int _newAway = 0;
  StreamSubscription<ChatEvent>? _sub;
  final ScrollController _scroll = ScrollController();
  bool _showJump = false;
  bool _searching = false;
  final TextEditingController _query = TextEditingController();
  List<ChatMessage> _results = const [];
  String? _highlightId;
  Timer? _flash;
  ChatNavigator? _navigator;
  final Map<String, MessageBubble> _bubbles = {};

  /// Visibility (the read rule): the route is on top, the tab is in front, the app is in the foreground.
  bool _routeCurrent = true;
  bool _tabInFront = true;
  bool _appResumed = true;
  bool _visible = false;

  ChatController get c => widget.controller;
  RoomSessions get _rooms => widget.rooms ?? c.rooms;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final life = WidgetsBinding.instance.lifecycleState;
    _appResumed = life == null || life == AppLifecycleState.resumed;
    _scroll.addListener(_onScroll);
    c.service.blockedSenders.addListener(_onBlocked);
    c.addListener(_onController);
    _rooms.addListener(_onController);
    LinkPreviews.instance.addListener(_onPreviews);
    _sub = c.events.listen(_onEvent);
    _initialLoad();
  }

  // ------------------------------------------------------------------ the read rule (plan r2, 4.2 rule 11)

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _applyVisibility();
  }

  void _applyVisibility() {
    final v = _routeCurrent && _tabInFront && _appResumed && mounted;
    final was = _visible;
    _visible = v;
    if (v) {
      c.setActiveConversation(widget.convKey);
      if (!was) _cameBack();
    } else if (c.activeConversation == widget.convKey) {
      c.setActiveConversation(null);
    }
  }

  /// The thread is looked at again (opened, or back to the front): what arrived meanwhile gets the "New messages" line,
  /// then everything counts as read (MeshCore One marks read on load and on return to the foreground).
  void _cameBack() {
    final unread = c.service.conversation(widget.convKey)?.unread ?? 0;
    if (unread > 0 && _msgs.isNotEmpty) {
      final first = _firstUnreadLoaded();
      if (first != null && mounted) setState(() => _unreadFromId = first);
    }
    c.service.markRead(widget.convKey);
  }

  String? _firstUnreadLoaded() {
    String? oldest;
    for (final m in _msgs) {
      if (!m.isOutgoing && !m.read) oldest = m.id;
    }
    return oldest;
  }

  // ------------------------------------------------------------------ loading

  void _initialLoad() {
    try {
      final unread = c.service.conversation(widget.convKey)?.unread ?? 0;
      final anchor = widget.anchorMessageId;
      final around = anchor == null ? null : c.service.pageAround(widget.convKey, anchor);
      if (around != null) {
        _setWindow(around.page, hasNewer: around.hasNewer, centreOn: anchor, anchor: 0.4);
        _highlight(anchor!);
      } else {
        final first = unread > 0 && loadChatPref(c.store, ChatPref.jumpToOldestUnread) ? _findFirstUnread(unread) : null;
        final win = first == null ? null : c.service.pageAround(widget.convKey, first, before: 10, after: _pageSize * 3);
        if (first != null && win != null) {
          _setWindow(win.page, hasNewer: win.hasNewer, centreOn: first, anchor: 0.12);
          _unreadFromId = first;
        } else {
          _setWindow(c.service.page(widget.convKey, limit: _pageSize));
          if (unread > 0) _unreadFromId = _firstUnreadLoaded();
        }
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _settleOpening());
    } catch (e) {
      _error = e;
      _loading = false;
    }
  }

  /// The oldest unread incoming message (walking back from the newest; [unread] is the conversation's own count, so the
  /// walk stops when all are seen). Null when none is found (marked unread by hand).
  String? _findFirstUnread(int unread) {
    String? oldest;
    var seen = 0;
    MessageCursor? cursor;
    for (var pages = 0; pages < 60; pages++) {
      final page = c.service.page(widget.convKey, before: cursor, limit: 200);
      for (final m in page.messages) {
        if (!m.isOutgoing && !m.read) {
          oldest = m.id;
          seen++;
        }
      }
      cursor = page.next;
      if (seen >= unread || cursor == null) break;
    }
    return oldest;
  }

  /// [page] is newest first. [centreOn]: the message the centre sits on (it and everything newer grow down); null = the
  /// centre is below the newest message (the thread opens at the bottom).
  void _setWindow(MessagePage page, {bool hasNewer = false, String? centreOn, double anchor = 1.0}) {
    _msgs = List.of(page.messages);
    _next = page.next;
    _hasNewer = hasNewer;
    _error = null;
    _loading = false;
    final i = centreOn == null ? -1 : _msgs.indexWhere((m) => m.id == centreOn);
    _newerCount = i < 0 ? 0 : i + 1;
    _anchor = i < 0 ? 1.0 : anchor;
    _bubbles.clear();
    _regroup();
  }

  /// After the first layout: with the centre on the first unread and everything below it fitting on the screen, the view
  /// moves down so the newest message sits at the bottom with the line still in view (MeshCore One clamps the same way).
  void _settleOpening() {
    if (!mounted || !_scroll.hasClients) return;
    if (_anchor >= 1.0) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
      return;
    }
    final box = _bottomKey.currentContext?.findRenderObject() as RenderBox?;
    final view = _scroll.position.context.storageContext.findRenderObject() as RenderBox?;
    if (box == null || view == null || !box.attached || !view.attached) return;
    final bottomOfContent = box.localToGlobal(Offset.zero, ancestor: view).dy;
    final gap = view.size.height - bottomOfContent;
    if (gap > 0) {
      final target = (_scroll.position.pixels - gap).clamp(_scroll.position.minScrollExtent, _scroll.position.maxScrollExtent);
      _scroll.jumpTo(target);
    }
  }

  void _reloadNewest() {
    try {
      _setWindow(c.service.page(widget.convKey, limit: _pageSize));
    } catch (e) {
      _error = e;
      _loading = false;
    }
  }

  /// The stored chat changed: a delete, an Undo, or messages read from the radio's own history (what was written on the
  /// radio itself comes this way). A person at the newest message stays at the newest one when a newer one came in.
  void _onReloaded() {
    final newest = _msgs.isEmpty ? null : _msgs.first.id, follow = !_hasNewer && _atBottom;
    setState(_reloadInPlace);
    if (follow && newest != null && _msgs.isNotEmpty && _msgs.first.id != newest && _msgs.any((m) => m.id == newest)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom(animate: true));
    }
  }

  /// After a delete or an Undo: the same stretch of the chat again, without what is gone.
  void _reloadInPlace() {
    final here = _msgs.where((m) => c.store.messages.get(m.id) != null).toList();
    if (here.isEmpty) return _reloadNewest();
    try {
      final centre = _newerCount > 0 && _newerCount <= _msgs.length ? _msgs[_newerCount - 1] : null;
      final gone = _msgs.length - here.length;
      final r = c.service.pageAround(widget.convKey, here.first.id, before: here.length + (gone == 0 ? 1 : 0), after: _hasNewer ? 0 : _pageSize);
      if (r == null) return _reloadNewest();
      _msgs = List.of(r.page.messages);
      _next = r.page.next;
      // The list grows both ways from this row: keep it, or the nearest one left, so nothing on screen moves.
      if (centre != null) _newerCount = _msgs.where((m) => m.tsLocalMs > centre.tsLocalMs || (m.tsLocalMs == centre.tsLocalMs && m.seq >= centre.seq)).length;
      _bubbles.clear();
      _regroup();
    } catch (e) {
      _error = e;
    }
  }

  void _onBlocked() {
    if (mounted) setState(_regroup);
  }

  void _onController() {
    if (mounted) setState(() {});
  }

  void _onPreviews() {
    if (!mounted) return;
    _bubbles.clear();
    setState(() {});
  }

  void _regroup() {
    final hidden = c.service.blockedSenders;
    final shown = _kind != ConvKind.dm ? [for (final m in _msgs) if (m.isOutgoing || !hidden.isBlocked(m.senderName)) m] : _msgs;
    final folded = foldReactions(shown, selfName: c.selfName);
    _reactions = folded.byMessage;
    _slots = groupMessages(folded.messages, showSenders: _kind != ConvKind.dm);
    _groupPositionRuns();
  }

  /// Consecutive position updates one friend's older build stored as chat become one line.
  void _groupPositionRuns() {
    if (_kind != ConvKind.channel) {
      _positionRunHead = const {};
      _positionRunHidden = const {};
      return;
    }
    final head = <String, int>{};
    final hidden = <String>{};
    var i = 0;
    while (i < _msgs.length) {
      final m = _msgs[i];
      if (m.isOutgoing || !isPositionUpdate(m.text)) {
        i++;
        continue;
      }
      var n = 1;
      while (i + n < _msgs.length && !_msgs[i + n].isOutgoing && _msgs[i + n].senderName == m.senderName && isPositionUpdate(_msgs[i + n].text)) {
        hidden.add(_msgs[i + n].id);
        n++;
      }
      head[m.id] = n;
      i += n;
    }
    _positionRunHead = head;
    _positionRunHidden = hidden;
  }

  DeviceFeedback? _awake;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_awake == null && loadKeepScreenOn(c.store)) {
      _awake = DeviceFeedbackScope.of(context);
      unawaited(_awake!.keepAwake(true));
    }
    _routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    _tabInFront = TickerMode.valuesOf(context).enabled;
    _applyVisibility();
  }

  // ------------------------------------------------------------------ events

  void _onEvent(ChatEvent e) {
    if (!mounted) return;
    switch (e.kind) {
      case ChatEventKind.contactsChanged:
        setState(_regroup); // somebody may be blocked, or have a nickname, since
      case ChatEventKind.channelsChanged:
        setState(() {});
      case ChatEventKind.messageUpdated:
        if (e.convKey == widget.convKey && e.messageId != null) _onUpdated(e.messageId!);
      case ChatEventKind.messageAdded:
        if (e.convKey == widget.convKey && e.message != null) _onAdded(e.message!);
      case ChatEventKind.historyDeleted:
        if (e.convKey == widget.convKey || e.convKey == null) _onReloaded();
      case ChatEventKind.conversationChanged:
      case ChatEventKind.systemChanged:
      case ChatEventKind.nodeDiscovered:
        break;
    }
  }

  void _onUpdated(String id) {
    final i = _msgs.indexWhere((m) => m.id == id);
    if (i < 0) return;
    final fresh = c.store.messages.get(id);
    if (fresh == null) return;
    final old = _msgs[i];
    setState(() {
      _msgs[i] = fresh;
      _regroup();
    });
    if (old.state != fresh.state && fresh.isOutgoing) {
      final say = switch (fresh.state) {
        MessageState.acked => StatusWords.delivered,
        MessageState.failed => StatusWords.failed,
        _ => null,
      };
      if (say != null) {
        if (fresh.state == MessageState.failed) AppHaptics.error();
        SemanticsService.sendAnnouncement(View.of(context), say, Directionality.of(context));
      }
    }
  }

  bool get _atBottom =>
      !_scroll.hasClients || _scroll.position.pixels >= _scroll.position.maxScrollExtent - scrollButtonThreshold || _newestInView;

  /// The end of the chat is on the screen. A short chat that opened at its "New messages" line can stand above the end of
  /// the scroll range with nothing left below it.
  bool get _newestInView {
    final box = _bottomKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !_scroll.hasClients) return false;
    final view = _scroll.position.context.storageContext.findRenderObject() as RenderBox?;
    if (view == null || !view.attached) return false;
    return box.localToGlobal(Offset.zero, ancestor: view).dy <= view.size.height + 1;
  }

  void _onAdded(ChatMessage m) {
    if (_msgs.any((x) => x.id == m.id)) return;
    if (_hasNewer) {
      // The window sits in the past: the button counts what arrived and takes the person to the latest.
      if (!m.isOutgoing) setState(() => _newAway++);
      return;
    }
    final stick = _atBottom || m.isOutgoing;
    // Newest first. A message that waited on the radio goes where its time puts it, not at the end.
    var at = _msgs.indexWhere((x) => x.tsLocalMs <= m.tsLocalMs);
    if (at < 0) at = _msgs.length;
    if (at == _msgs.length && _next != null) return; // older than what is loaded: it comes with the next older page
    setState(() {
      _msgs.insert(at, m);
      if (at <= _newerCount) _newerCount++;
      _regroup();
      if (!m.isOutgoing && !stick) _newAway++;
    });
    if (stick) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom(animate: !m.isOutgoing));
    }
    if (!m.isOutgoing && _visible) {
      AppHaptics.soft();
      SemanticsService.sendAnnouncement(View.of(context), '${c.service.senderShown(m) ?? 'New message'}: ${alertPreviewText(m.text)}', Directionality.of(context));
    }
  }

  double? _lastView, _lastEnd;
  String? _lastNewest;
  bool _wasAtNewest = true;

  /// The list got shorter (the keyboard opened, the text box grew), or the newest message itself got taller (it failed and
  /// shows its retry button): a person who was at the newest message stays there.
  bool _onMetrics(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    final view = n.metrics.viewportDimension, end = n.metrics.maxScrollExtent, newest = _msgs.isEmpty ? null : _msgs.first.id;
    final shrank = _lastView != null && view < _lastView!;
    final grew = _lastEnd != null && end > _lastEnd! && view == _lastView && newest != null && newest == _lastNewest;
    _lastView = view;
    _lastEnd = end;
    _lastNewest = newest;
    if ((shrank || grew) && _wasAtNewest && !_hasNewer) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom(animate: false));
    } else {
      _wasAtNewest = _atBottom;
    }
    return false;
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final away = p.pixels < p.maxScrollExtent - scrollButtonThreshold;
    if (_lastView == p.viewportDimension) _wasAtNewest = !away || _newestInView;
    if (away && !_showJump) {
      // Where the end of the chat stands is known once this scroll is laid out.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_showJump && !_atBottom) setState(() => _showJump = true);
      });
    } else if (!away && _showJump) {
      setState(() => _showJump = false);
    }
    if (!away && _newAway > 0 && !_hasNewer) setState(() => _newAway = 0);
    if (p.pixels < p.minScrollExtent + 400) _loadOlder();
    if (_hasNewer && p.pixels > p.maxScrollExtent - 400) _loadNewer();
  }

  void _loadOlder() {
    final cursor = _next;
    if (cursor == null || _loadingMore) return;
    _loadingMore = true;
    try {
      final page = c.service.page(widget.convKey, before: cursor, limit: _pageSize);
      setState(() {
        _msgs.addAll(page.messages);
        _next = page.next;
        _regroup();
      });
    } catch (_) {
      // leave the cursor: the next scroll tries again
    } finally {
      _loadingMore = false;
    }
  }

  void _loadNewer() {
    if (_loadingMore || _msgs.isEmpty) return;
    _loadingMore = true;
    try {
      final r = c.service.pageAround(widget.convKey, _msgs.first.id, before: 0, after: _pageSize);
      if (r == null) return;
      final fresh = [for (final m in r.page.messages) if (m.id != _msgs.first.id) m];
      setState(() {
        _msgs.insertAll(0, fresh);
        _newerCount += fresh.length;
        _hasNewer = r.hasNewer;
        if (!_hasNewer) _newAway = 0;
        _regroup();
      });
    } finally {
      _loadingMore = false;
    }
  }

  void _toBottom({bool animate = false}) {
    if (!mounted || !_scroll.hasClients) return;
    final end = _scroll.position.maxScrollExtent;
    if (animate && !Motion.reduced(context)) {
      unawaited(_scroll.animateTo(end, duration: const Duration(milliseconds: 220), curve: Curves.easeOut));
    } else {
      _scroll.jumpTo(end);
    }
    // A new row may still be measuring: look once more next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients && _scroll.position.pixels < _scroll.position.maxScrollExtent - 1) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  /// The scroll button, and Send: to the newest message (reloading the newest page when the window sits in the past).
  void _jumpToLatest() {
    AppHaptics.selection();
    setState(() {
      _newAway = 0;
      if (_hasNewer) _reloadNewest();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom(animate: true));
  }

  @override
  void didUpdateWidget(ConversationScreen old) {
    super.didUpdateWidget(old);
    // The wide pane re-uses this state when a different search hit of the same conversation is opened.
    final a = widget.anchorMessageId;
    if (a != null && a != old.anchorMessageId) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focusMessage(a) : null);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_awake != null) unawaited(_awake!.keepAwake(false));
    _sub?.cancel();
    _flash?.cancel();
    c.removeListener(_onController);
    _rooms.removeListener(_onController);
    LinkPreviews.instance.removeListener(_onPreviews);
    if (c.activeConversation == widget.convKey) c.setActiveConversation(null);
    c.service.blockedSenders.removeListener(_onBlocked);
    _scroll.dispose();
    _query.dispose();
    _composerInbox.dispose();
    _navigator?.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ titles

  String get _title {
    if (widget.title != null) return widget.title!;
    final s = c.service.conversation(widget.convKey);
    if (s != null && s.title.isNotEmpty) return s.title;
    final ch = _channel;
    if (ch != null) return ch.name;
    return _contact?.displayName ?? 'Conversation';
  }

  ConvKind get _kind => ConvKey.kindOf(widget.convKey) ?? ConvKind.dm;

  Channel? get _channel => _kind == ConvKind.channel ? c.store.channels.getById(int.tryParse(ConvKey.body(widget.convKey)) ?? -1) : null;

  Contact? get _contact {
    final radio = c.radioId;
    if (_kind == ConvKind.channel || radio == null) return null;
    return c.store.contacts.byPrefix(radio, ConvKey.body(widget.convKey));
  }

  String? _subtitleText() {
    if (widget.subtitle != null) return widget.subtitle;
    switch (_kind) {
      case ConvKind.dm:
        return dmThreadLine(_contact);
      case ConvKind.channel:
        return channelThreadLine(_channel);
      case ConvKind.room:
        final key = _contact?.publicKey;
        return (key == null ? null : _rooms.level(key)) ?? 'Not logged in';
    }
  }

  List<String> get _mentionNames {
    if (_kind == ConvKind.dm) return const [];
    final seen = <String>{};
    for (final m in _msgs) {
      if (!m.isOutgoing && m.senderName != null) seen.add(m.senderName!);
      if (seen.length >= 20) break;
    }
    return seen.toList();
  }

  // ------------------------------------------------------------------ actions

  ChatNavigator get _nav => _navigator ??= ChatNavigator(c);

  /// The title: Channel info, or the person's / room's page.
  void _openInfo() {
    final ch = _channel;
    if (ch != null) {
      ChannelDetailScreen.open(context, controller: c, channelId: ch.id!);
      return;
    }
    final contact = _contact;
    if (contact != null) _nav.openProfile(context, contact);
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    // A link to our own site opens here, not in the browser (docs/LINKS.md): one node, packet or observer over the chat, anything else
    // the way a link from outside does.
    if (isMeshSonarHost(uri)) {
      final r = NetworkRequest.parse(uri);
      if (r != null && await openLinkTarget(context, r)) return;
      if (!mounted) return;
      if (AppScope.maybeOf(context)?.offerLink(uri) ?? false) return;
    }
    final open = AppScope.maybeOf(context)?.services.openUrl;
    if (open == null) return;
    final ok = await open(uri);
    if (!ok && mounted) showAppToast(context, 'Could not open that link. Long-press the message to copy it.', kind: AppToastKind.error);
  }

  ChatMessage? _byId(String id) => _msgs.where((m) => m.id == id).firstOrNull ?? c.store.messages.get(id);

  /// A direct message or room post still being tried can be stopped (the delivery engine says).
  bool _canCancel(ChatMessage m) {
    if (!m.isOutgoing || m.convKind == ConvKind.channel) return false;
    if (m.isPending) return true;
    return m.state == MessageState.sent && c.service.deliveryProgress(m.id).active;
  }

  /// Somebody else wrote it where many write: the sheet is about them too.
  bool _hasSenderSheet(ChatMessage m) => !m.isOutgoing && m.convKind != ConvKind.dm && (m.senderName ?? '').trim().isNotEmpty;

  Future<void> _longPress(String id) async {
    final m = _byId(id);
    if (m == null) return;
    if (_hasSenderSheet(m)) {
      return showSenderSheet(context, chat: c, nav: _nav, m: m, insert: _composerInbox.insert, onInfo: () => unawaited(_details(m.id)));
    }
    final e = await MessageMenu.showSheet(context, m, canCancel: _canCancel(m));
    if (e == null || !mounted) return;
    switch (e.id) {
      case MessageMenuId.reply:
        _composerInbox.insert(replyPrefix(m));
      case MessageMenuId.sendAgain:
        _sendAgain(m.id, failedOnly: false);
      case MessageMenuId.cancel:
        AppHaptics.light();
        if (c.service.cancel(m.id)) showAppToast(context, 'Stopped. It is not sent again.');
      case MessageMenuId.copy:
        await copyText(context, m.text);
      case MessageMenuId.details:
        await _details(m.id);
      case MessageMenuId.delete:
        deleteMessageWithUndo(context, c.service, m.id);
    }
  }

  /// The retry arrow (a failed message) and the sheet's Send again (any settled own message). Refused while the radio is
  /// not connected: the bubble stays as it is.
  void _sendAgain(String id, {bool failedOnly = true}) {
    AppHaptics.light();
    final ok = failedOnly ? c.service.retryFailed(id) : c.service.sendAgain(id);
    if (!ok && !c.radioConnected && mounted) showAppToast(context, radioNotConnectedText, kind: AppToastKind.error);
  }

  void _manageRadioContacts() => unawaited(CleanupScreen.open(context, _nav.contacts));

  Future<void> _details(String id) =>
      details.showMessageDetails(context, chat: c.service, messageId: id, onOpenContact: (contact) => _nav.openProfile(context, contact), onManageRadioContacts: _manageRadioContacts);

  void _runSearch(String q) {
    final t = q.trim();
    setState(() => _results = t.isEmpty ? const [] : c.service.search(t, convKey: widget.convKey, limit: 100));
  }

  void _highlight(String id) {
    _highlightId = id;
    _flash?.cancel();
    _flash = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _highlightId = null);
    });
  }

  /// Lands on [id] in context (a search hit): the window around it, the centre on it, flashed.
  void _focusMessage(String id) {
    final r = c.service.pageAround(widget.convKey, id);
    if (r == null) {
      showAppToast(context, 'That message is no longer on this phone.', kind: AppToastKind.error);
      return;
    }
    setState(() {
      _searching = false;
      _setWindow(r.page, hasNewer: r.hasNewer, centreOn: id, anchor: 0.4);
      _highlight(id);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // CupertinoPageScaffold gives no Material text style: without this, every Text in the thread fell back to Flutter's
    // debug style (yellow double underline), in release builds too.
    final body = Material(type: MaterialType.transparency, child: _searching ? _searchBody(context, colors) : _chatBody(context));
    return CupertinoPageScaffold(backgroundColor: colors.surface, navigationBar: _bar(context, colors), child: body);
  }

  CupertinoNavigationBar _bar(BuildContext context, AppColors colors) {
    if (_searching) {
      return CupertinoNavigationBar(
        backgroundColor: colors.surface,
        automaticallyImplyLeading: false,
        middle: CupertinoSearchTextField(key: const Key('conv-search-field'), controller: _query, autofocus: true, placeholder: 'Search this conversation', onChanged: _runSearch),
        trailing: CupertinoButton(
          key: const Key('conv-search-cancel'),
          padding: EdgeInsets.zero,
          minimumSize: Size.square(Hit.of(context)),
          onPressed: () => setState(() {
            _searching = false;
            _query.clear();
            _results = const [];
          }),
          child: const Text('Cancel'),
        ),
      );
    }
    final ch = _channel;
    final contact = _contact;
    final hasInfo = ch != null || contact != null;
    final canPop = Navigator.canPop(context);
    // Official app v1.52: the back button shows how many unread messages wait in the OTHER conversations.
    final others = (c.unreadMessages - c.store.messages.unreadCount(widget.convKey)).clamp(0, 1 << 30);
    return CupertinoNavigationBar(
      backgroundColor: colors.surface,
      automaticallyImplyLeading: false,
      leading: canPop
          ? Semantics(
              container: true,
              button: true,
              label: others == 0 ? 'Back' : 'Back, $others unread',
              excludeSemantics: true,
              onTap: () => Navigator.of(context).maybePop(),
              child: CupertinoNavigationBarBackButton(
                key: const Key('conv-back'),
                previousPageTitle: others == 0 ? null : unreadCountLabel(others),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            )
          : null,
      border: Border(bottom: BorderSide(color: colors.outline.withValues(alpha: 0.3), width: 0.5)),
      middle: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: _TitleBlock(
          title: _title,
          seed: ch != null ? '${ch.id}' : (contact?.publicKey ?? ConvKey.body(widget.convKey)),
          kind: _kind,
          publicChannel: ch?.kind == ChannelKind.public,
          subtitle: _subtitleText(),
          onTap: hasInfo ? _openInfo : null,
        ),
      ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        ...widget.actions,
        CupertinoButton(
          key: const Key('conv-search-button'),
          padding: EdgeInsets.zero,
          minimumSize: Size.square(Hit.of(context)),
          onPressed: () => setState(() {
            _searching = true;
            _query.clear();
            _results = const [];
          }),
          child: Semantics(label: 'Search this conversation', child: const AppSymbolIcon(AppSymbols.magnifyingglass, size: 22)),
        ),
      ]),
    );
  }

  Widget _searchBody(BuildContext context, AppColors colors) {
    if (_query.text.trim().isEmpty) return _Empty(symbol: AppSymbols.magnifyingglass, title: 'Search this conversation', body: 'Type a word.');
    if (_results.isEmpty) return _Empty(symbol: AppSymbols.magnifyingglass, title: noMatchesTitle(_query.text), body: noMatchesTextBody);
    return ListView.builder(
      key: const Key('conv-search-results'),
      itemCount: _results.length,
      itemBuilder: (context, i) {
        final m = _results[i];
        return GestureDetector(
          key: Key('conv-result-${m.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _focusMessage(m.id),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: colors.outline.withValues(alpha: 0.2), width: 0.5))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.body.copyWith(color: colors.textPrimary)),
              const SizedBox(height: 2),
              Text('${m.isOutgoing ? 'You' : (c.service.senderShown(m) ?? 'Unknown')}, ${dayLabel(context, m.tsLocalMs, now: c.now())} ${timeLabel(context, m.tsLocalMs)}',
                  key: Key('conv-result-time-${m.id}'), style: AppType.footnote.copyWith(color: colors.textMuted)),
            ]),
          ),
        );
      },
    );
  }

  Widget _chatBody(BuildContext context) {
    // On an iPad the conversation is a readable column, not a wall of full-width bubbles.
    return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: _chatColumn(context)));
  }

  Widget _composer(BuildContext context) {
    final ch = _channel;
    final offRadio = ch != null && ch.slot == null;
    return Composer(
      controller: c,
      convKey: widget.convKey,
      hint: composerPlaceholder(_kind, publicChannel: ch?.kind == ChannelKind.public || ch?.kind == ChannelKind.hashtag),
      mentionNames: _mentionNames,
      onSent: _jumpToLatest,
      onChannelInfoWhenOffRadio: offRadio ? _openInfo : null,
      inbox: _composerInbox,
    );
  }

  Widget _chatColumn(BuildContext context) {
    final contact = _contact;
    final Widget bottom;
    if (_kind == ConvKind.room) {
      bottom = contact == null
          ? _composer(context)
          : RoomBottom(
              key: ValueKey('room-${contact.publicKey}'),
              keyHex: contact.publicKey,
              name: contact.displayName,
              rooms: _rooms,
              composer: _composer,
              routeKnown: () => _contact?.hasPath ?? false,
              newestPostSecs: () => _msgs.where((m) => !m.isOutgoing).map((m) => m.tsSender).fold<int>(0, (a, b) => b > a ? b : a),
            );
    } else {
      bottom = _composer(context);
    }
    return Column(children: [
      if (_kind == ConvKind.dm && c.radioContactListFull)
        _ThreadNote(
          key: const Key('radio-list-full'),
          text: '$radioContactListFullText. A message to someone who is not on it cannot be sent until there is room.',
          actionKey: const Key('radio-list-manage'),
          actionLabel: 'Clean up',
          onAction: _manageRadioContacts,
        ),
      Expanded(child: _list(context)),
      bottom,
    ]);
  }

  Widget _row(BuildContext context, BubbleSlot slot, {required bool showHops, required bool showHash, required bool avatars}) {
    final m = slot.message;
    if (_positionRunHidden.contains(m.id)) return SizedBox.shrink(key: ValueKey(m.id));
    final run = _positionRunHead[m.id];
    if (run != null) return _PositionRunLine(key: ValueKey(m.id), name: c.service.senderShown(m), updates: run);
    BubbleStatus? status;
    if (m.isOutgoing) {
      // "n/m" is read from the delivery engine (the plan the message started with), never worked out here.
      final trying = m.convKind != ConvKind.channel && (m.state == MessageState.sent || m.state == MessageState.retrying || m.state == MessageState.sending);
      final tryCount = trying ? c.service.deliveryProgress(m.id).tryCount : null;
      status = bubbleStatus(m, tryCount: tryCount);
    }
    final preview = _kind == ConvKind.room ? null : LinkPreviews.instance.forMessage(m, store: c.store);
    final bubble = MessageBubble(
      key: ValueKey(m.id),
      slot: slot,
      status: status,
      selfName: c.selfName,
      senderShown: m.isOutgoing ? null : c.service.senderShown(m),
      onSender: _hasSenderSheet(m) ? _longPress : null,
      avatars: avatars,
      showHops: showHops,
      showHashSize: showHash,
      highlighted: _highlightId == m.id,
      dayText: slot.dayAbove ? dayLineLabel(slot.timeMs) : '',
      onUrl: _openUrl,
      onMeshLink: (l) => handleMeshLink(context, c, l),
      onLongPress: _longPress,
      onRetry: (id) => _sendAgain(id),
      onDetails: _details,
      reactions: _reactions[m.id] ?? const [],
      below: preview == null
          ? null
          : LinkPreviewView(
              preview: preview, mine: m.isOutgoing, onOpen: _openUrl, onLongPress: () => _longPress(m.id), onLoad: () => LinkPreviews.instance.tapToLoad(c.store, preview.url)),
      belowSignature: preview?.signature ?? '',
    );
    final cached = _bubbles[m.id];
    final MessageBubble shown = cached != null && cached.signature == bubble.signature ? cached : (_bubbles[m.id] = bubble);
    final intro = m.isOutgoing && _kind == ConvKind.dm ? c.service.introOf(m.id) : null;
    if (m.id != _unreadFromId && intro == null) return shown;
    return Column(key: ValueKey('wrap-${m.id}'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (m.id == _unreadFromId) const NewMessagesLine(),
      if (intro != null) _IntroLine(key: Key('intro-${m.id}'), sent: intro),
      shown,
    ]);
  }

  Widget _list(BuildContext context) {
    if (_loading) return const LoadingState(message: 'Opening the conversation');
    if (_error != null) {
      return ErrorState(
        title: 'Could not open this conversation',
        message: 'Your messages are not lost. Try again.',
        onRetry: () => setState(() {
          _loading = true;
          _initialLoad();
        }),
      );
    }
    if (_msgs.isEmpty) return _empty(context);

    final showHops = loadChatPref(c.store, ChatPref.showHops);
    final showHash = loadChatPref(c.store, ChatPref.showPathHashSize);
    final avatars = _kind != ConvKind.dm;
    // Split the grouped rows at the centre: the newest [_newerCount] messages grow down, oldest of them first.
    final newerIds = {for (final m in _msgs.take(_newerCount)) m.id};
    final newer = [for (final s in _slots) if (newerIds.contains(s.message.id)) s].reversed.toList();
    final older = [for (final s in _slots) if (!newerIds.contains(s.message.id)) s];
    final more = _next != null;

    return Stack(children: [
      NotificationListener<ScrollMetricsNotification>(
          onNotification: _onMetrics,
          child: CustomScrollView(
        key: const Key('conv-list'),
        controller: _scroll,
        center: _centerKey,
        anchor: _anchor,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) {
                if (i >= older.length) return const Padding(padding: EdgeInsets.all(Gap.l), child: Center(child: CupertinoActivityIndicator()));
                return _row(context, older[i], showHops: showHops, showHash: showHash, avatars: avatars);
              },
              childCount: older.length + (more ? 1 : 0),
              findChildIndexCallback: (key) {
                if (key is ValueKey<String>) {
                  final i = older.indexWhere((s) => s.message.id == key.value || 'wrap-${s.message.id}' == key.value);
                  return i < 0 ? null : i;
                }
                return null;
              },
            ),
          ),
          SliverList(
            key: _centerKey,
            delegate: SliverChildBuilderDelegate(
              (context, i) {
                if (i == newer.length) return SizedBox(key: _bottomKey, height: Gap.s);
                return _row(context, newer[i], showHops: showHops, showHash: showHash, avatars: avatars);
              },
              childCount: newer.length + 1,
              findChildIndexCallback: (key) {
                if (key is ValueKey<String>) {
                  final i = newer.indexWhere((s) => s.message.id == key.value || 'wrap-${s.message.id}' == key.value);
                  return i < 0 ? null : i;
                }
                return null;
              },
            ),
          ),
        ],
      )),
      if (_showJump || _hasNewer)
        Positioned(right: Layout.screenMargin, bottom: Gap.m, child: ScrollToBottomButton(count: _newAway, onTap: _jumpToLatest)),
    ]);
  }

  Widget _empty(BuildContext context) {
    final colors = AppColors.of(context);
    final ch = _channel;
    final off = ch != null && ch.slot == null;
    final line = switch (_kind) {
      ConvKind.channel => off ? 'This channel is not on your radio. Use the button below to put it back.' : 'Everyone on this channel in range sees what you write.',
      ConvKind.room => 'The room keeps posts for people who log in later.',
      ConvKind.dm => 'Messages go over the mesh, radio to radio.',
    };
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Center(
            key: const Key('conv-empty'),
            child: Padding(
              padding: const EdgeInsets.all(Gap.xl),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ExcludeSemantics(child: _Avatar(title: _title, seed: ch != null ? '${ch.id}' : (_contact?.publicKey ?? widget.convKey), kind: _kind, publicChannel: ch?.kind == ChannelKind.public, size: 72)),
                const SizedBox(height: Gap.m),
                Text(_title, textAlign: TextAlign.center, style: AppType.headline.copyWith(color: colors.textPrimary)),
                const SizedBox(height: Gap.xs),
                Text(line, textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: colors.textMuted)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// A conversation's avatar: a person's initials on their colour; a channel in orange with "#" (or a globe for Public);
/// a room with a door (MeshCore One ContactAvatar / ChannelAvatar / RoomConversationRow).
class _Avatar extends StatelessWidget {
  final String title;
  final String seed;
  final ConvKind kind;
  final bool publicChannel;
  final double size;
  const _Avatar({required this.title, required this.seed, required this.kind, this.publicChannel = false, this.size = 32});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    if (kind == ConvKind.dm) {
      final style = avatarStyle(seed, c);
      final ch = title.trim().isEmpty ? '?' : title.trim().characters.first.toUpperCase();
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: style.fill, shape: BoxShape.circle),
        child: Text(ch, style: AppType.subhead.copyWith(color: style.initials, fontWeight: FontWeight.w600, fontSize: size * 0.45)),
      );
    }
    final symbol = kind == ConvKind.room ? AppSymbols.door : (publicChannel ? AppSymbols.globe : AppSymbols.numberSign);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: kind == ConvKind.room ? c.surfaceHigh : c.bubbleOut, shape: BoxShape.circle),
      child: AppSymbolIcon(symbol, size: size * 0.5, color: kind == ConvKind.room ? c.accent : c.bubbleOutText, scaleWithText: false),
    );
  }
}

/// Avatar + name + one grey line, as ONE target that opens Info.
class _TitleBlock extends StatelessWidget {
  final String title;
  final String seed;
  final ConvKind kind;
  final bool publicChannel;
  final String? subtitle;
  final VoidCallback? onTap;
  const _TitleBlock({required this.title, required this.seed, required this.kind, this.publicChannel = false, this.subtitle, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: Hit.of(context), maxWidth: 260),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ExcludeSemantics(child: _Avatar(title: title, seed: seed, kind: kind, publicChannel: publicChannel)),
        const SizedBox(width: Gap.s),
        Flexible(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.headline.copyWith(color: c.textPrimary)),
            if (subtitle != null)
              Text(subtitle!, key: const Key('conv-subtitle'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.footnote.copyWith(color: c.textMuted)),
          ]),
        ),
      ]),
    );
    if (onTap == null) return Semantics(container: true, header: true, child: content);
    return Semantics(
      button: true,
      container: true,
      label: subtitle == null ? title : '$title, $subtitle',
      hint: 'Opens info',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(key: const Key('conv-title'), behavior: HitTestBehavior.opaque, onTap: onTap, child: content),
    );
  }
}

/// The 44 pt round button with a down arrow, shown more than 40 pt from the bottom, with the count of messages that
/// arrived meanwhile ("99+" cap) (MeshCore One ScrollToBottomButton).
class ScrollToBottomButton extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  const ScrollToBottomButton({super.key, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Semantics(
      button: true,
      label: count > 0 ? 'Go to the newest message, $count new' : 'Go to the newest message',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        key: const Key('conv-jump'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 52,
          height: 52,
          child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: c.surfaceHigh,
                shape: BoxShape.circle,
                border: Border.all(color: c.outline.withValues(alpha: 0.4), width: 0.5),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 8, offset: const Offset(0, 2))],
              ),
              alignment: Alignment.center,
              child: AppSymbolIcon(AppSymbols.arrowDown, size: 20, color: c.accent, scaleWithText: false),
            ),
            if (count > 0)
              Positioned(
                top: 0,
                right: 0,
                child: Container(
                  key: const Key('conv-jump-count'),
                  constraints: const BoxConstraints(minWidth: 20),
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(10)),
                  child: Text(count > 99 ? '99+' : '$count', textAlign: TextAlign.center, style: AppType.caption.copyWith(color: c.onAccent, fontWeight: FontWeight.w700)),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// The line above the first unread message.
class NewMessagesLine extends StatelessWidget {
  const NewMessagesLine({super.key});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Semantics(
      container: true,
      header: true,
      label: 'New messages',
      excludeSemantics: true,
      child: Padding(
        key: const Key('unread-marker'),
        padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
        // The words take the width they need, up to most of the line; a third of it broke them in two.
        child: LayoutBuilder(builder: (context, box) => Row(children: [
          Expanded(child: Container(height: 1, color: c.accent)),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * 0.8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.s),
              child: Text('New messages', textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: c.accent, fontWeight: FontWeight.w700)),
            ),
          ),
          Expanded(child: Container(height: 1, color: c.accent)),
        ])),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final AppSymbol symbol;
  final String title;
  final String body;
  const _Empty({required this.symbol, required this.title, required this.body});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AppSymbolIcon(symbol, size: 48, color: c.textMuted),
          const SizedBox(height: Gap.m),
          Text(title, textAlign: TextAlign.center, style: AppType.headline.copyWith(color: c.textPrimary)),
          const SizedBox(height: Gap.s),
          Text(body, textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: c.textMuted)),
        ]),
      ),
    );
  }
}

/// One centred line for a run of position updates that an older build stored as chat (C-U2).
/// Above the first message to somebody just added: whether our advert went ahead of it (their radio needs our key).
class _IntroLine extends StatelessWidget {
  final bool sent;
  const _IntroLine({super.key, required this.sent});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.m, Layout.screenMargin, Gap.xs),
        child: Text(
          sent ? 'Your advert went out first, so they can read this and answer.' : 'Your advert could not be sent first. If they do not answer, send it from Contacts, Heard.',
          textAlign: TextAlign.center,
          style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted),
        ),
      );
}

class _PositionRunLine extends StatelessWidget {
  final String? name;
  final int updates;
  const _PositionRunLine({super.key, required this.name, required this.updates});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final who = name ?? 'Someone';
    final text = updates == 1 ? '$who shared their position' : '$who shared their position · $updates updates';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.xs),
      child: Center(child: Text(text, key: const Key('position-run'), textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: c.textMuted))),
    );
  }
}

/// A one-line note above the thread (the radio's contact list is full), with one button.
class _ThreadNote extends StatelessWidget {
  final String text;
  final Key? actionKey;
  final String actionLabel;
  final VoidCallback onAction;
  const _ThreadNote({super.key, required this.text, this.actionKey, required this.actionLabel, required this.onAction});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      width: double.infinity,
      color: c.surfaceHigh,
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Gap.xs, Gap.s),
      child: Row(children: [
        ExcludeSemantics(child: AppSymbolIcon(AppSymbols.exclamationTriangle, size: 18, color: c.warning)),
        const SizedBox(width: Gap.s),
        Expanded(child: Text(text, style: AppType.footnote.copyWith(color: c.textPrimary))),
        CupertinoButton(
          key: actionKey,
          padding: const EdgeInsets.symmetric(horizontal: Gap.s),
          minimumSize: Size.square(Hit.of(context)),
          onPressed: onAction,
          child: Text(actionLabel, style: AppType.footnote.copyWith(color: c.accent, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}
