// ChatController: the one object chat screens talk to. It owns the ChatService for the open chat store, follows the radio
// session (bind on connect, unbind on drop; the outbox keeps queued messages until the radio is back), and tells
// widgets when something changed. No widgets in here (lib/ui/chat has those).
//
// Chat only uses the local database and the radio: nothing in this file touches the network or the MeshSonar server.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../chat/channel_admin.dart';
import '../chat/conversation_row.dart';
import '../chat/chat_service.dart';
import '../chat/delivery_settings.dart';
import '../chat/events.dart';
import '../chat/models.dart';
import '../chat/radio_bridge.dart';
import '../chat/reactions.dart' show parseReaction;
import '../chat/session_adapter.dart';
import '../chat/store.dart';
import '../radio/radio_history.dart' show RadioHistorySync;
import '../radio/session.dart' as r;
import '../radio/tx_arbiter.dart';
import 'room_sessions.dart';

/// The sink ChatService sends through. It exists before any radio does: messages sent offline wait in the outbox and go
/// when a session binds. Swapping the adapter is the only thing a reconnect changes.
class SwitchableSink implements OutboundMessageSink, DeliveryRadioControl, RadioBoundSink {
  RadioSessionChatAdapter? adapter;

  @override
  String? get connectedRadioId => adapter?.connectedRadioId;

  @override
  Future<bool> resetPath({required String radioId, required String contactPublicKey}) {
    final a = adapter;
    if (a == null) throw const RadioNotConnected();
    return a.resetPath(radioId: radioId, contactPublicKey: contactPublicKey);
  }

  @override
  Future<void> addContactToRadio({required String radioId, required String contactPublicKey}) {
    final a = adapter;
    if (a == null) throw const RadioNotConnected();
    return a.addContactToRadio(radioId: radioId, contactPublicKey: contactPublicKey);
  }

  @override
  bool get canSend => adapter?.canSend ?? false;

  @override
  Future<SendReceipt> sendDirect(
      {required String radioId, required String contactPublicKey, required String text, required int timestamp, required int attempt}) {
    final a = adapter;
    if (a == null) throw const RadioNotConnected();
    return a.sendDirect(radioId: radioId, contactPublicKey: contactPublicKey, text: text, timestamp: timestamp, attempt: attempt);
  }

  @override
  Future<int> sendChannel({required String radioId, required int slot, required String text, required int timestamp, int priority = CommandPriority.user}) {
    final a = adapter;
    if (a == null) throw const RadioNotConnected();
    return a.sendChannel(radioId: radioId, slot: slot, text: text, timestamp: timestamp, priority: priority);
  }
}

/// What a refused send says (as MeshCore One's "Unable to Send", in MeshSonar's words).
const String radioNotConnectedText = 'Radio not connected.';

/// Result of [ChatController.send] for the composer.
class SendAttempt {
  final ChatMessage? message;

  /// Plain-language reason when nothing was queued.
  final String? error;
  const SendAttempt.ok(ChatMessage this.message) : error = null;
  const SendAttempt.failed(String this.error) : message = null;
  bool get ok => message != null;
}

class ChatController extends ChangeNotifier {
  static const String _lastRadioKey = ChatService.lastRadioSetting;

  final ChatStore store;
  final ChatService service;
  final SwitchableSink sink;
  final DateTime Function() now;
  late final ChannelAdmin admin;

  /// Non-null while a radio session is bound.
  r.RadioSession? _session;
  RadioSessionChatAdapter? _adapter;
  TxArbiter? _arbiter;
  String? _radioId;
  StreamSubscription<ChatEvent>? _sub;
  StreamSubscription<r.LinkState>? _linkSub;
  int _unread = 0;
  String? _activeConv;
  bool _disposed = false;

  /// Messages that arrived while the person was not looking at their conversation, newest last, for in-app banners.
  final StreamController<ChatMessage> _incoming = StreamController<ChatMessage>.broadcast();

  ChatController({required this.store, required this.service, required this.sink, required String Function() wardriveChannelName, DateTime Function()? now})
      : now = now ?? DateTime.now {
    admin = ChannelAdmin(
      store: store,
      radio: () => _session == null || !_session!.isConnected ? null : SessionChannelRadio(_session!),
      wardriveChannelName: wardriveChannelName,
      onChanged: _changed,
    );
    _radioId = store.db.setting(_lastRadioKey);
    _unread = service.unreadMessages();
    _sub = service.events.listen(_onEvent);
  }

  // ------------------------------------------------------------------ state

  /// The radio chat is about: the connected one, else the last one used (history stays readable without a radio).
  String? get radioId => _radioId;
  bool get hasRadioIdentity => _radioId != null;
  bool get radioConnected => sink.canSend;
  /// THE unread count (D19, docs/FEATURES.md "Unread count"): unread MESSAGES in non-muted, non-system conversations. The Chat tab
  /// badge, the Chats "Mark all as read" control, the app-icon badge and the sum of the row pills all come from this one rule;
  /// show it with [unreadCountLabel] so every badge caps the same way.
  int get unreadMessages => _unread;
  Stream<ChatEvent> get events => service.events;

  /// New incoming messages that deserve attention (the notify rules of ChatService applied).
  Stream<ChatMessage> get incoming => _incoming.stream;

  /// The conversation the person is looking at now: no banner for it, and its messages count as read. As MeshCore One
  /// (SyncCoordinator+HandlerHelpers): only while the app is in the foreground AND that thread is the open one; the thread
  /// screen also clears it while another page covers it or another tab is in front (messaging plan r2, 4.2 rule 11).
  String? get activeConversation => _activeConv;
  void setActiveConversation(String? convKey) {
    if (_activeConv == convKey) return;
    _activeConv = convKey;
    onActiveConversationChanged?.call(convKey);
  }

  /// Told whenever the conversation on screen changes (the alerts layer uses it to not banner what is already visible).
  void Function(String? convKey)? onActiveConversationChanged;

  /// Name of the connected radio as other people see it (the prefix of channel messages).
  String? get selfName => _session?.selfInfo?.name;

  /// The airtime budget is what holds the wardrive pings back right now (System channel row).
  bool get pingsPausedByBudget => _arbiter?.pausedByBudget() ?? false;

  bool get isEmpty => service.conversations(includeEmpty: true).isEmpty && (_radioId == null || store.channels.list(_radioId!, includeSystem: true).isEmpty);

  /// The merged Chats list (DMs, channels, rooms; System last), computed from the store. Cheap enough to call per rebuild:
  /// four queries, one pass.
  List<ConversationRow> conversationRows() {
    final id = _radioId;
    // A chat with somebody blocked is out of sight until they are unblocked (Contacts > Blocked); nothing is deleted.
    final summaries = [
      for (final s in service.conversations(radioId: id, includeEmpty: true))
        if (!((s.key.startsWith('d:') || s.key.startsWith('r:')) && service.people.isBlocked(ConvKey.body(s.key)))) s,
    ];
    final last = store.messages.lastMessages();
    // MeshCore One skips your own sent reactions in the preview (older builds sent them).
    final fallback = <String, String>{};
    for (final s in summaries) {
      final l = last[s.key];
      final text = s.lastPreview;
      // The last word of somebody blocked does not stand on the row either.
      if (l != null && l.direction == Direction.incoming && !s.key.startsWith('d:') && service.blockedSenders.isBlocked(l.senderName)) {
        fallback[s.key] = [for (final m in service.page(s.key, limit: 50).messages) if (!service.isHidden(m)) m].firstOrNull?.text ?? '';
        continue;
      }
      if (l == null || l.direction != Direction.outgoing || text == null || parseReaction(text) == null) continue;
      final m = store.messages.newestNotOwnReaction(s.key, (t) => parseReaction(t) != null);
      fallback[s.key] = m?.text ?? '';
    }
    return buildConversationRows(
      summaries: summaries,
      channels: id == null ? const [] : store.channels.list(id, includeSystem: true),
      contacts: id == null ? const [] : store.contacts.list(id, includeBlocked: false),
      lastMessages: {
        for (final e in last.entries) e.key: LastMessageInfo(direction: e.value.direction, state: e.value.state, senderName: e.value.senderName),
      },
      drafts: store.drafts.all(),
      nowMs: now().millisecondsSinceEpoch,
      failedUnseen: store.messages.unseenFailures(),
      mentionUnread: store.messages.unreadMentionKeys(selfName ?? service.selfName()),
      previewFallback: fallback,
    );
  }

  // ------------------------------------------------------------------ session

  /// Room logins (one radio, one link). The app's instance unless a test gives its own.
  RoomSessions rooms = RoomSessions.instance;

  /// Logs out of room [key]: here and on the radio's side (its keep-alive connection ends).
  Future<void> logoutRoom(String key) async {
    rooms.loggedOut(key);
    final s = _session;
    if (s != null && s.isConnected) await s.logout(key);
  }

  /// How often a failed read of the radio's channels is tried on connect.
  static const int _channelTries = 3;

  /// Call when the radio session changes (connect, reconnect: a new session object; null: dropped). Safe to call often.
  Future<void> onSession(r.RadioSession? session, {TxArbiter? arbiter}) async {
    if (identical(session, _session)) return;
    await _unbind();
    if (session == null) {
      rooms.onSession(null, null);
      _changed();
      return;
    }
    _session = session;
    _arbiter = arbiter;
    final id = session.selfPublicKey;
    if (id != null) {
      _radioId = id;
      store.db.putSetting(_lastRadioKey, id);
    }
    final adapter = RadioSessionChatAdapter(
      session,
      lookupContact: (k) => id == null ? null : store.contacts.get(id, k),
      regionScopeForSlot: (slot) => id == null ? null : store.channels.bySlot(id, slot)?.regionScope,
    );
    _adapter = adapter;
    sink.adapter = adapter;
    // The waiting messages stay on the radio until its channels have been read: they name a channel by its slot, and another
    // app may have moved the slots since the last time (on a new phone nothing is known about them at all).
    adapter.bind(service, holdMessages: id != null);
    _linkSub = session.linkStates.listen((s) {
      if (s != r.LinkState.connected) {
        rooms.onSession(null, null);
        _changed();
      }
    });
    var channelsRead = id == null;
    for (var i = 0; !channelsRead && i < _channelTries && identical(_session, session) && session.isConnected; i++) {
      channelsRead = await admin.syncFromRadio(id!);
    }
    adapter.takeMessages();
    // Direct messages do not need the channels. The messages of a channel not known yet are read once it is.
    adapter.startHistory(retryAfter: historyRetryAfter);
    if (!channelsRead && identical(_session, session) && session.isConnected) _retryChannels(session, id!);
    service.notifyRadioReady();
    // A new link: every room is logged out, and the rooms logged in on this radio before are logged in again.
    if (identical(_session, session)) rooms.onSession(session, id);
    _changed();
  }

  Timer? _channelRetry;

  /// The channels could not be read on connect: tried again until they are.
  void _retryChannels(r.RadioSession session, String id) {
    _channelRetry?.cancel();
    _channelRetry = Timer(channelRetryEvery, () async {
      if (!identical(_session, session) || !session.isConnected) return;
      final ok = await admin.syncFromRadio(id);
      if (!identical(_session, session)) return;
      if (!ok) return _retryChannels(session, id);
      _adapter?.startHistory();
      _changed();
    });
  }

  @visibleForTesting
  Duration historyRetryAfter = const Duration(seconds: 30);
  @visibleForTesting
  Duration channelRetryEvery = const Duration(seconds: 15);

  /// The history sync of the radio connected now, for tests and the log; null on a radio without one.
  RadioHistorySync? get history => _adapter?.history;

  Future<void> _unbind() async {
    _channelRetry?.cancel();
    // Not awaited: cancelling a stream subscription never completes under fake async (same reason as RadioSessionImpl.close).
    unawaited(_linkSub?.cancel());
    _linkSub = null;
    final a = _adapter;
    _adapter = null;
    sink.adapter = null;
    if (_session != null && _radioId != null) service.linkEnded(_radioId!);
    _session = null;
    _arbiter = null;
    if (a != null) {
      try {
        await a.dispose();
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------------ delivery (build 77, round 3)

  /// Attempts on the path 1-4, flood fallback on/off, flood attempts 1-4. Setting it saves it and tells listeners.
  DeliverySettings get deliverySettings => service.deliverySettings;
  set deliverySettings(DeliverySettings v) {
    service.deliverySettings = v;
    _changed();
  }

  /// The message log as text to share (no message text, no secrets): one message's lines with [messageId], else the
  /// newest lines. For a failed message's details and Settings > Storage & diagnostics.
  String exportMessageLog({String? messageId, String Function(int ms)? formatTime, List<String> header = const []}) =>
      service.exportMessageLog(messageId: messageId, formatTime: formatTime, header: header);

  /// The thread should show "They need to add you as a contact before they can receive this" (they have never confirmed
  /// a message from us).
  bool needsToAddYou(String convKey) {
    final id = _radioId;
    return id != null && service.needsToAddYou(id, convKey);
  }

  /// "Your radio's contact list is full" (the radio refused a contact; nothing is removed to make room).
  bool get radioContactListFull => service.radioContactListFull;

  /// Pull to refresh: drain the radio's offline queue now and re-read its channel slots.
  Future<void> refreshFromRadio() async {
    final s = _session;
    final id = _radioId;
    if (s == null || !s.isConnected) return;
    try {
      await s.syncMessagesNow();
    } catch (_) {}
    if (id != null && await admin.syncFromRadio(id) && identical(_session, s)) _adapter?.startHistory();
    unawaited(_adapter?.syncContacts());
    _changed();
  }

  // ------------------------------------------------------------------ sending

  /// Queues [text] in [convKey]. Never throws; the composer shows [SendAttempt.error]. Refused while the radio is not
  /// connected (nothing stored, as MeshCore One).
  SendAttempt send(String convKey, String text) {
    final id = _radioId;
    if (id == null) {
      return const SendAttempt.failed('Connect your radio once so MeshSonar knows which radio these messages belong to.');
    }
    try {
      return SendAttempt.ok(service.send(radioId: id, convKey: convKey, text: text));
    } on RadioNotConnectedForSend {
      return const SendAttempt.failed(radioNotConnectedText);
    } on MessageTooLong catch (e) {
      return SendAttempt.failed('That message is ${e.actualBytes} bytes; one message can carry ${e.maxBytes}. Shorten it or split it in two.');
    } on ArgumentError catch (e) {
      final m = e.message.toString();
      if (m.contains('empty')) return const SendAttempt.failed('Type a message first.');
      if (m.contains('unknown contact')) return const SendAttempt.failed('This contact is no longer on the radio. Add it again from Contacts.');
      if (m.contains('unknown channel')) {
        final there = store.channels.getById(int.tryParse(ConvKey.body(convKey)) ?? -1) != null;
        return SendAttempt.failed(there ? 'This channel belongs to another radio. Connect that radio to write here.' : 'This channel was deleted.');
      }
      return SendAttempt.failed('Could not send: $m');
    } catch (e) {
      debugPrint('chat: message not saved: $e');
      return const SendAttempt.failed('The message was not saved. Try again.');
    }
  }

  // ------------------------------------------------------------------ events

  /// Demo and screenshot tooling only: pretend this radio is the current one.
  @visibleForTesting
  void debugUseRadio(String id) {
    _radioId = id;
    _changed();
  }

  /// Tells listeners to rebuild (after a change made outside the controller, such as an imported contact).
  void refresh() => _changed();

  void _changed() {
    if (_disposed) return;
    _unread = service.unreadMessages();
    notifyListeners();
  }

  void _onEvent(ChatEvent e) {
    if (_disposed) return;
    // A message that fails while its chat is on screen has been seen: no red disc on the Chats row for it.
    if (e.kind == ChatEventKind.messageUpdated && e.convKey != null && e.convKey == _activeConv) store.messages.markFailuresSeen(e.convKey!);
    if (e.kind == ChatEventKind.messageAdded && e.message != null && !e.message!.isOutgoing) {
      final m = e.message!;
      // A post from a room: that room is logged in on this link (MeshCore One PersistenceStore+RoomReceive).
      if (m.convKind == ConvKind.room && _radioId != null) {
        final room = store.contacts.byPrefix(_radioId!, ConvKey.body(m.convKey));
        if (room != null) rooms.postArrived(room.publicKey);
      }
      if (_activeConv == m.convKey) {
        // The person is looking at it: it counts as read right away.
        service.markRead(m.convKey);
      } else if (e.notify) {
        _incoming.add(m);
      }
    }
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    unawaited(_linkSub?.cancel());
    unawaited(_incoming.close());
    super.dispose();
  }
}
