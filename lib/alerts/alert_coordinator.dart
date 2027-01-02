// AlertCoordinator: turns chat events into what the person sees: an OS notification, an in-app banner, or nothing.
//
// Rules (all unit-tested with a fake LocalNotifications):
//  * Only `ChatEvent.messageAdded` with `notify == true` and an incoming message alerts. ChatService already applied
//    blocked contacts, per-conversation notify mode (all / mentions only / muted) and mute-until; this class never
//    second-guesses those, it only adds the global ones (switch, permission, quiet hours, previews, foreground).
//  * The wardrive (system) channel NEVER alerts: ChatService does not emit messageAdded for it, and a conversation marked
//    system is refused again here as a belt-and-braces check.
//  * App in front: no OS notification. A banner inside the app, unless that conversation is the one on screen.
//  * App in background: an OS notification if the OS allows it. The notification is built from the row that was already
//    committed to SQLite (ChatService emits after the insert), so a wake that dies right after still has the message.
//  * Notification id = hash of the conversation key: a new message replaces the old banner of that conversation; iOS
//    groups by thread (threadIdentifier = conversation key), Android by group key.
//  * Reading a conversation removes its notification and refreshes the badge.
//  * Never time-sensitive: Focus and Do Not Disturb hold alerts back as the person configured them.
//  * What it says is a preview, never the raw text ([alertPreviewText], round 3 C-U1 / round 5 A1): a photo message
//    reads "Photo" or "Photo: caption" (a private photo's address and key never reach the lock screen), a MeshTrack
//    message reads as words.
//  * A friend's position update never alerts (round 3 C-U2 / round 5 A2), in any channel: [isPositionUpdate].
import '../chat/reactions.dart' show reactionReadable;
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../chat/chat_service.dart';
import '../chat/delivery_state.dart' show StatusWords;
import '../chat/contact_manager.dart' show ContactSyncState;
import '../chat/events.dart';
import '../chat/mesh_links.dart' show withMeshLinkNames;
import '../chat/models.dart';
import '../core/meshtrack/mt_wire.dart' show MtPosition, mtReadable, parseMeshTrack;
import '../core/photo_api.dart' show photoIdOf;
import '../core/private_photo.dart' show hidePrivatePhotoLinks, parsePrivatePhotoLink;
import '../platform/local_notifications.dart';
import 'alert_prefs.dart';

final RegExp _linkRe = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
final RegExp _linkTail = RegExp(r'[.,;:!?)\]]+$');

/// What a notification or an in-app banner says for message text [raw] instead of the raw text (round 3 C-U1, round 5
/// A1). A MeshSonar photo link reads "Photo" ("2 photos"), with the rest of the text after it as the caption: "Photo:
/// at the trailhead"; so a private photo's address and key are never shown. A MeshTrack machine message ("MT1 @86GV…
/// s40 c46") reads as words: "Shared their position"; a contact or channel link by its name, never with the channel's
/// key. Anything else is the text itself.
String alertPreviewText(String raw) {
  final mt = mtReadable(raw);
  if (mt != null) {
    const tail = ' (MeshTrack)';
    return mt.endsWith(tail) ? mt.substring(0, mt.length - tail.length) : mt;
  }
  var photos = 0;
  final named = withMeshLinkNames(raw);
  final rest = named.replaceAllMapped(_linkRe, (m) {
    final all = m.group(0)!;
    final tail = _linkTail.firstMatch(all)?.group(0) ?? '';
    final link = all.substring(0, all.length - tail.length);
    if (photoIdOf(link) == null && parsePrivatePhotoLink(link) == null) return all;
    photos++;
    return tail;
  });
  if (photos == 0) return hidePrivatePhotoLinks(named);
  final caption = hidePrivatePhotoLinks(rest).replaceAll(RegExp(r'[ \t]{2,}'), ' ').trim();
  final label = photos == 1 ? 'Photo' : '$photos photos';
  return caption.isEmpty || RegExp(r'^[.,;:!?)\]]+$').hasMatch(caption) ? label : '$label: $caption';
}

/// True when [text] is a friend's MeshTrack position update. Such a message never raises a notification or a banner
/// (round 3 C-U2, round 5 A2): in a MeshTrack group it is not chat at all, and anywhere else it would alert every few
/// minutes for as long as the friend drives.
bool isPositionUpdate(String text) => parseMeshTrack(text) is MtPosition;

/// A banner shown inside the app while it is in front.
class InAppBanner {
  final String convKey;
  final String title;
  final String body;
  const InAppBanner(this.convKey, this.title, this.body);
}

/// What `requestIfNeeded` did.
enum PermissionOutcome { alreadyGranted, granted, deniedNow, notAskedYet, blocked }

class AlertCoordinator extends ChangeNotifier {
  final LocalNotifications notifications;
  final AlertPrefs prefs;
  final DateTime Function() _clock;

  /// Maximum characters of message text in a notification.
  static const int previewChars = 140;

  /// The most earlier messages one conversation's notification carries (Android shows them as a conversation).
  static const int maxLines = 6;

  /// Per conversation: the unread messages its notification shows (cleared when it is read).
  final Map<String, List<AlertLine>> _lines = <String, List<AlertLine>>{};

  AlertCoordinator({required this.notifications, required this.prefs, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  ChatService? _chat;
  StreamSubscription<ChatEvent>? _sub;
  StreamSubscription<ContactSyncState>? _fullSub;
  bool _wasFull = false;
  NotificationPermission _permission = NotificationPermission.notDetermined;
  bool _foreground = true;
  bool _inited = false;
  String? _visibleConversation;
  final _banners = StreamController<InAppBanner>.broadcast();
  final _conversations = StreamController<void>.broadcast();

  /// The conversation a person asked to open by tapping a notification. The Chat UI consumes it ([takePendingOpen]).
  final ValueNotifier<String?> pendingOpen = ValueNotifier<String?>(null);

  /// For tests and the debug screen.
  int shown = 0;
  int bannersShown = 0;
  int suppressed = 0;

  /// The chat service alerts are built from; null until the chat wiring calls [attachChat].
  ChatService? get chat => _chat;

  NotificationPermission get permission => _permission;
  bool get foreground => _foreground;
  Stream<InAppBanner> get banners => _banners.stream;

  /// Fires when a message arrives or a conversation's read state or history changes (Siri and CarPlay refresh on it).
  Stream<void> get conversationsChanged => _conversations.stream;

  Future<void> init() async {
    if (_inited) return;
    _inited = true;
    await notifications.init(onTap: _onTap, onReply: _onReply, onRetry: _onRetry, onMarkRead: markReadOutside);
    await refreshPermission();
    final launch = await notifications.launchDetails();
    if (launch == null) return;
    if (launch.reply != null) {
      _launchReply = (launch.payload, launch.reply!);
      _keepLaunchReply();
    }
    pendingOpen.value = launch.payload;
  }

  /// A reply typed into a notification while the app was closed: there is no radio link yet to send it over, so it becomes the
  /// chat's draft, and a notification says so.
  (String, String)? _launchReply;

  void _keepLaunchReply() {
    final r = _launchReply, c = _chat;
    if (r == null || c == null) return;
    _launchReply = null;
    replyFailures++;
    try {
      c.saveDraft(r.$1, r.$2);
    } catch (_) {}
    unawaited(_sayNotSent(r.$1, 'Radio not connected.'));
  }

  void _onTap(String payload) => pendingOpen.value = payload;

  /// Replies typed into a notification that could not be sent (no radio known yet); for tests and the debug screen.
  int replyFailures = 0;

  /// Reply from the notification: sent like any message typed in the app, the conversation is marked read and its
  /// notification removed. Nothing opens. When it cannot be sent (radio not connected, too long), as MeshCore One
  /// (NotificationActionHandler): the text is kept as that chat's draft and a notification says it was not sent.
  void _onReply(String convKey, String text) {
    final r = sendOutside(convKey, text);
    if (r.ok) return;
    replyFailures++;
    final c = _chat;
    if (c != null && text.trim().isNotEmpty) {
      try {
        c.saveDraft(convKey, text);
      } catch (_) {}
    }
    unawaited(_replyNotSent(convKey, r));
  }

  Future<void> _replyNotSent(String convKey, OutsideSend r) async {
    if (_foreground) {
      pendingOpen.value = convKey; // in the app: open the chat, where the draft is
      return;
    }
    await _sayNotSent(convKey, r.message);
  }

  Future<void> _sayNotSent(String convKey, String why) async {
    final chat = _chat;
    if (_permission != NotificationPermission.granted) return;
    try {
      await notifications.show(AlertNotification(
        id: failedNotificationIdFor(convKey),
        threadId: convKey,
        title: 'Message not sent',
        body: '$why Your reply is saved in ${chat?.conversation(convKey)?.title ?? 'the chat'}.',
        payload: convKey,
        silent: !_soundNow,
        vibrate: _vibrateNow,
        badge: chat?.unreadBadge() ?? 0,
      ));
      shown++;
    } catch (_) {
      suppressed++;
    }
  }

  /// "Send again" on a failed-message notification: the same Send again as on the bubble (a new send, official v1.51).
  /// When the message is gone or the radio is not there, the conversation opens instead so the person sees why.
  void _onRetry(String convKey) {
    final c = _chat;
    final id = _failedIn.remove(convKey);
    unawaited(notifications.cancelConversation(failedNotificationIdFor(convKey)));
    if (c == null || id == null || !c.retryFailed(id)) pendingOpen.value = convKey;
  }

  /// A message sent from outside the chat screen (a notification reply, Siri): queued like any message typed
  /// in the app, then the conversation is marked read. The result says why when it could not be queued, so Siri
  /// can say "too long" instead of "no radio".
  OutsideSend sendOutside(String convKey, String text) {
    final c = _chat;
    final radioId = c?.listRadioId;
    if (c == null || radioId == null) return const OutsideSend.noRadio();
    try {
      final m = c.send(radioId: radioId, convKey: convKey, text: text);
      markReadOutside(convKey);
      return OutsideSend.sent(m.id);
    } on RadioNotConnectedForSend {
      // Plan r2 4.4 rule 4: refused with the radio off, never "Sent" (Siri, CarPlay, a notification reply).
      return const OutsideSend.notConnected();
    } on MessageTooLong catch (e) {
      return OutsideSend.tooLong(e.maxBytes, e.actualBytes);
    } on StateError {
      return const OutsideSend.noRadio();
    } catch (_) {
      return const OutsideSend.refused();
    }
  }

  /// Marks a conversation read from outside the app's screens (Siri read it aloud) and removes its notification.
  void markReadOutside(String convKey) {
    final c = _chat;
    if (c == null) return;
    c.markRead(convKey);
    _lines.remove(convKey);
    _readOnRadio.remove(convKey);
    unawaited(notifications.cancelConversation(notificationIdFor(convKey)));
  }

  String? takePendingOpen() {
    final v = pendingOpen.value;
    pendingOpen.value = null;
    return v;
  }

  /// Chat service to listen to. Call again to replace (a new store after a restore).
  void attachChat(ChatService chat) {
    unawaited(_sub?.cancel());
    unawaited(_fullSub?.cancel());
    _chat = chat;
    _sub = chat.events.listen(_onEvent);
    _keepLaunchReply();
    _wasFull = chat.contacts.radioListFull;
    _fullSub = chat.contacts.states.listen((s) {
      final full = s.tableFull;
      if (full && !_wasFull && prefs.contactsFull) {
        unawaited(notice(NoticeKind.contactsFull, 'Contact list full', 'Your radio has no room for new contacts. Remove some in Contacts › Radio list.'));
      }
      _wasFull = full;
    });
    unawaited(_refreshBadge());
  }

  void setForeground(bool fg) {
    if (_foreground == fg) return;
    _foreground = fg;
    if (!fg) return;
    unawaited(refreshPermission()); // the person may have changed it in system settings
    for (final convKey in _readOnRadio) {
      unawaited(notifications.cancelConversation(notificationIdFor(convKey)));
    }
    _readOnRadio.clear();
  }

  /// The conversation currently on screen (the chat screen sets it on open and clears it on close).
  void setVisibleConversation(String? convKey) {
    _visibleConversation = convKey;
    // The bubble shows it failed, with its own retry icon: the notification about it has done its job.
    if (convKey != null && _failedIn.remove(convKey) != null) unawaited(notifications.cancelConversation(failedNotificationIdFor(convKey)));
  }

  // ------------------------------------------------------------------ permission

  Future<void> refreshPermission() async {
    final raw = await notifications.permission();
    final next = switch (raw) {
      NotificationPermission.granted => NotificationPermission.granted,
      NotificationPermission.restricted => NotificationPermission.restricted,
      _ => prefs.asked ? NotificationPermission.denied : NotificationPermission.notDetermined,
    };
    if (next != _permission) {
      _permission = next;
      notifyListeners();
    }
  }

  /// True when it is worth showing our explanation now (never asked, and the person did not already wave it away).
  bool get shouldOfferPrePrompt => prefs.enabled && _permission == NotificationPermission.notDetermined && !prefs.prePromptSeen;

  /// The one place the system prompt can start from. [prePrompt] shows OUR explanation and returns true when the person
  /// agrees; the system prompt only follows a yes. Returns what happened so the caller can word the next step.
  Future<PermissionOutcome> requestIfNeeded({required Future<bool> Function() prePrompt, bool force = false}) async {
    await refreshPermission();
    switch (_permission) {
      case NotificationPermission.granted:
        return PermissionOutcome.alreadyGranted;
      case NotificationPermission.denied:
      case NotificationPermission.restricted:
        return PermissionOutcome.blocked;
      case NotificationPermission.notDetermined:
        break;
    }
    if (!force && prefs.prePromptSeen) return PermissionOutcome.notAskedYet;
    final yes = await prePrompt();
    if (!yes) {
      await prefs.markPrePromptSeen();
      return PermissionOutcome.notAskedYet;
    }
    await prefs.markPrePromptSeen();
    final result = await notifications.requestPermission();
    await prefs.markAsked();
    _permission = result == NotificationPermission.granted ? NotificationPermission.granted : NotificationPermission.denied;
    notifyListeners();
    return _permission == NotificationPermission.granted ? PermissionOutcome.granted : PermissionOutcome.deniedNow;
  }

  // ------------------------------------------------------------------ events

  Future<void> _onEvent(ChatEvent e) async {
    if (e.kind == ChatEventKind.messageAdded ||
        e.kind == ChatEventKind.conversationChanged ||
        e.kind == ChatEventKind.historyDeleted) {
      _conversations.add(null);
    }
    switch (e.kind) {
      case ChatEventKind.messageAdded:
        if (e.notify) await handleIncoming(e.message, backlog: e.backlog);
        await _refreshBadge();
      case ChatEventKind.conversationChanged:
        await _onConversationChanged(e.convKey);
      case ChatEventKind.historyDeleted:
        await _refreshBadge();
      case ChatEventKind.messageUpdated:
        await handleUpdated(e.messageId);
      case ChatEventKind.nodeDiscovered:
        if (prefs.newNodes && e.convKey != null) await notice(NoticeKind.newNode, 'New node nearby', '${e.name ?? 'A node'} sent its first advert. Add it in Contacts.', key: e.convKey);
      default:
        break;
    }
  }

  /// Sound and Vibrate are two switches; quiet hours hold both back.
  bool get _soundNow => prefs.sound && !prefs.quiet.contains(_clock());
  bool get _vibrateNow => prefs.vibrate && !prefs.quiet.contains(_clock());

  /// Messages that waited on the radio come many at once when the phone reconnects. Every one updates its conversation's
  /// notification, but only the first of the batch makes a sound, and each conversation raises one banner in the app.
  static const Duration backlogBatch = Duration(seconds: 10);
  DateTime? _backlogAt;
  final Set<String> _backlogBanners = {};

  /// True for the first waiting message of a batch.
  bool _firstOfBatch() {
    final now = _clock();
    final last = _backlogAt;
    _backlogAt = now;
    if (last != null && now.difference(last) < backlogBatch) return false;
    _backlogBanners.clear();
    return true;
  }

  Future<void> handleIncoming(ChatMessage? m, {bool backlog = false}) async {
    final chat = _chat;
    if (m == null || chat == null) return;
    if (m.direction != Direction.incoming) return;
    if (!prefs.enabled) {
      suppressed++;
      return;
    }
    final cv = chat.conversation(m.convKey);
    if (cv != null && cv.isSystem) {
      suppressed++;
      return;
    }
    // Per type (Settings > Notifications, as the official app): contact, channel and room messages each have a switch.
    final kind = switch (m.convKind) {
      ConvKind.dm => MessageAlertKind.contact,
      ConvKind.channel => MessageAlertKind.channel,
      ConvKind.room => MessageAlertKind.room,
    };
    if (!prefs.messagesOf(kind)) {
      suppressed++;
      return;
    }
    if (isPositionUpdate(m.text)) {
      suppressed++;
      return;
    }
    final sender = _chat?.senderShown(m) ?? m.senderName;
    final title = cv?.title ?? sender ?? 'MeshSonar';
    final quietly = backlog && !_firstOfBatch();
    if (_foreground) {
      if (_visibleConversation == m.convKey) return; // already looking at it
      if (backlog && !_backlogBanners.add(m.convKey)) return;
      final text = reactionReadable(m.text) ?? m.text;
      final body = m.convKind == ConvKind.channel && sender != null ? '$sender: ${_clip(text)}' : _clip(text);
      bannersShown++;
      if (!_banners.isClosed) _banners.add(InAppBanner(m.convKey, title, body));
      return;
    }
    if (_permission != NotificationPermission.granted) {
      suppressed++;
      return;
    }
    final unread = cv?.unread ?? 1;
    final String body;
    if (prefs.showText) {
      final text = reactionReadable(m.text) ?? m.text;
      body = m.convKind == ConvKind.channel && sender != null ? '$sender: ${_clip(text)}' : _clip(text);
    } else {
      body = unread > 1 ? '$unread new messages' : 'New message';
    }
    // Previews on: the unread messages so far, so Android can show the conversation (who said what), not only the newest.
    final lines = _lines.putIfAbsent(m.convKey, () => <AlertLine>[]);
    if (prefs.showText) {
      final text = reactionReadable(m.text) ?? m.text;
      lines.add(AlertLine(m.convKind == ConvKind.dm ? null : sender, _clip(text), m.tsLocalMs));
      if (lines.length > maxLines) lines.removeRange(0, lines.length - maxLines);
    } else {
      lines.clear();
    }
    try {
      await notifications.show(AlertNotification(
        lines: List.unmodifiable(lines),
        group: m.convKind != ConvKind.dm,
        id: notificationIdFor(m.convKey),
        threadId: m.convKey,
        title: title,
        body: body,
        payload: m.convKey,
        silent: !_soundNow || quietly,
        vibrate: _vibrateNow && !quietly,
        badge: chat.unreadBadge(),
        canReply: true,
      ));
      _alertedAt[m.convKey] = _clock();
      _readOnRadio.remove(m.convKey);
      shown++;
    } catch (_) {
      // The message is already stored; a notification the OS refused must never become an unhandled error during a wake.
      suppressed++;
    }
  }

  /// Failed messages already told about (one notice per send; Send again starts a new send and can fail again).
  final Set<String> _failedTold = <String>{};

  /// Conversation key -> the newest failed message the failed-message notification is about (its Send again button).
  final Map<String, String> _failedIn = <String, String>{};

  /// How long after it was written a failure still deserves a notice (an old message marked failed at start-up does not).
  static const Duration failedNoticeWindow = Duration(minutes: 30);

  /// One of your own messages was given up on while you were not looking at its conversation: say so, like iMessage's
  /// "Message failed to send", with Send again. On screen the bubble already says it; elsewhere in the app a banner does;
  /// with the app in the background (a reply from a notification or Siri, or a send right before locking the
  /// phone) a notification does. Shown whatever the conversation's notify mode: muting is about other people's messages.
  Future<void> handleUpdated(String? messageId) async {
    final chat = _chat;
    if (chat == null || messageId == null) return;
    final ChatMessage? m;
    try {
      m = chat.store.messages.get(messageId);
    } on StateError {
      return; // the store closed meanwhile (a restore swapped it, or the app is shutting down)
    }
    if (m == null || m.direction != Direction.outgoing) return;
    if (m.filed != FiledTime.phone) return; // from the radio's history: typed on the radio, or sent by another app
    if (m.state != MessageState.failed) {
      _failedTold.remove(m.id); // tried again: a new failure is news again
      if (_failedIn[m.convKey] == m.id && m.state != MessageState.queued && m.state != MessageState.sending) {
        _failedIn.remove(m.convKey);
        unawaited(notifications.cancelConversation(failedNotificationIdFor(m.convKey)));
      }
      return;
    }
    if (m.failReason == FailReason.cancelled) return; // the person stopped it themselves
    if (_clock().millisecondsSinceEpoch - m.tsLocalMs > failedNoticeWindow.inMilliseconds) return;
    if (!_failedTold.add(m.id)) return;
    if (_failedTold.length > 200) _failedTold.remove(_failedTold.first);
    if (!prefs.enabled) {
      suppressed++;
      return;
    }
    final cv = chat.conversation(m.convKey);
    final title = cv?.title ?? 'MeshSonar';
    if (_foreground) {
      if (_visibleConversation == m.convKey) return; // the bubble says it
      bannersShown++;
      if (!_banners.isClosed) _banners.add(InAppBanner(m.convKey, '$title · ${StatusWords.failed}', _clip(m.text)));
      return;
    }
    if (_permission != NotificationPermission.granted) {
      suppressed++;
      return;
    }
    _failedIn[m.convKey] = m.id;
    final why = m.failReason == FailReason.notConnected ? 'Radio not connected.' : null;
    final body = prefs.showText ? (why == null ? _clip(m.text) : '$why ${_clip(m.text)}') : (why ?? 'Your message failed.');
    try {
      await notifications.show(AlertNotification(
        id: failedNotificationIdFor(m.convKey),
        threadId: m.convKey,
        title: '$title · ${StatusWords.failed}',
        body: body,
        payload: m.convKey,
        silent: !_soundNow,
        vibrate: _vibrateNow,
        badge: chat.unreadBadge(),
        canRetry: true,
      ));
      shown++;
    } catch (_) {
      suppressed++;
    }
  }

  /// A chat left open on the radio's own screen marks a message read the moment it arrives, with nobody looking. An alert this
  /// young therefore stays until the app is opened.
  static const Duration keepAlertFor = Duration(minutes: 1);
  final Map<String, DateTime> _alertedAt = {};
  final Set<String> _readOnRadio = {};

  Future<void> _onConversationChanged(String? convKey) async {
    final chat = _chat;
    if (chat == null || convKey == null) {
      await _refreshBadge();
      return;
    }
    final cv = chat.conversation(convKey);
    if (cv != null && cv.unread == 0) {
      _lines.remove(convKey);
      final alerted = _alertedAt[convKey];
      if (!_foreground && alerted != null && _clock().difference(alerted) < keepAlertFor) {
        _readOnRadio.add(convKey);
      } else {
        await notifications.cancelConversation(notificationIdFor(convKey));
      }
    }
    await _refreshBadge();
  }

  Future<void> _refreshBadge() async {
    final chat = _chat;
    if (chat == null) return;
    try {
      await notifications.setBadge(prefs.enabled ? chat.unreadBadge() : 0);
    } catch (_) {}
  }

  /// Settings > "Send a test notification". Goes through the real show path, so it proves permission, sound and
  /// previews. Needs permission; otherwise returns why it could not.
  Future<String?> sendTest() async {
    await refreshPermission();
    if (_permission != NotificationPermission.granted) return 'Notifications are not allowed yet.';
    try {
      await notifications.show(AlertNotification(
        id: notificationIdFor('test'),
        threadId: 'test',
        title: 'MeshSonar',
        body: prefs.showText ? 'This is a test notification.' : 'New message',
        payload: '',
        silent: !_soundNow,
        vibrate: _vibrateNow,
      ));
    } catch (e) {
      return 'The system would not show it ($e).';
    }
    return null;
  }

  /// The radio link dropped while the app is in the background (Settings > Notifications > Radio disconnected). On
  /// screen the app already says so, so nothing is shown then.
  Future<void> linkLost(String? radioName) async {
    if (_foreground || !prefs.disconnected) return;
    await notice(NoticeKind.disconnected, 'Radio disconnected', '${radioName ?? 'Your radio'} is no longer connected. Messages wait on the radio until you reconnect.');
  }

  /// A notice that is not a message: new node, contact list full, radio disconnected. Same master switch, permission,
  /// sound and quiet hours as messages; one notification per kind, replaced by the next. In the app it is a banner.
  Future<void> notice(NoticeKind kind, String title, String body, {String? key}) async {
    if (!prefs.enabled) {
      suppressed++;
      return;
    }
    final payload = kind.payload;
    if (_foreground) {
      bannersShown++;
      if (!_banners.isClosed) _banners.add(InAppBanner(payload, title, body));
      return;
    }
    if (_permission != NotificationPermission.granted) {
      suppressed++;
      return;
    }
    try {
      await notifications.show(AlertNotification(
        id: notificationIdFor('notice:${kind.name}'),
        threadId: 'notice:${kind.name}',
        title: title,
        body: body,
        payload: payload,
        silent: !_soundNow,
        vibrate: _vibrateNow,
        badge: _chat?.unreadBadge() ?? 0,
      ));
      shown++;
    } catch (_) {
      suppressed++;
    }
  }

  static String _clip(String raw) {
    final t = alertPreviewText(raw); // never the raw text: no photo address or key, no MeshTrack wire text
    return clipPreview(t, previewChars);
  }

  @override
  void dispose() {
    unawaited(_fullSub?.cancel());
    unawaited(_sub?.cancel());
    unawaited(_banners.close());
    unawaited(_conversations.close());
    pendingOpen.dispose();
    super.dispose();
  }
}

/// [t] cut to at most [max] characters (whole characters: an emoji or accented letter is never split in half), with "…"
/// when it was cut.
String clipPreview(String t, int max) {
  final chars = t.runes.toList();
  if (chars.length <= max) return t;
  return '${String.fromCharCodes(chars.take(max))}…';
}

/// The slot of a conversation's failed-message notification: apart from its new-message slot, so one never replaces the
/// other.
int failedNotificationIdFor(String convKey) => notificationIdFor('failed:$convKey');

/// What happened to a message sent from outside the chat screen.
class OutsideSend {
  /// The stored message (it is queued and will go out over the radio); null when it was not queued.
  final String? messageId;

  /// 'no radio', 'not connected', 'too long' or 'refused'; null when sent.
  final String? error;
  final int? maxBytes;
  final int? actualBytes;
  const OutsideSend.sent(String this.messageId) : error = null, maxBytes = null, actualBytes = null;
  const OutsideSend.noRadio() : messageId = null, error = 'no radio', maxBytes = null, actualBytes = null;
  const OutsideSend.notConnected() : messageId = null, error = 'not connected', maxBytes = null, actualBytes = null;
  const OutsideSend.tooLong(int this.maxBytes, int this.actualBytes) : messageId = null, error = 'too long';
  const OutsideSend.refused() : messageId = null, error = 'refused', maxBytes = null, actualBytes = null;
  bool get ok => messageId != null;

  /// Words for Siri.
  String get message => switch (error) {
        null => 'Sent.',
        'no radio' => 'No radio is connected to your phone.',
        'not connected' => 'Radio not connected.',
        'too long' => 'Too long for one radio message by ${actualBytes! - maxBytes!} ${actualBytes! - maxBytes! == 1 ? 'byte' : 'bytes'}. Say it shorter.',
        _ => 'MeshSonar could not send that.',
      };
}

/// Notices that are not messages. [payload] is what a tap hands back: the app opens that tab, not a conversation.
enum NoticeKind {
  newNode('tab:contacts'),
  contactsFull('tab:contacts'),
  disconnected('tab:radio'),
  radioBattery('tab:radio');

  final String payload;
  const NoticeKind(this.payload);
}
