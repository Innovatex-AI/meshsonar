// Chats for Siri and CarPlay. The iPhone side (ios/Runner/MessagingChannel.swift, MessageIntents.swift and
// CarPlaySceneDelegate.swift) asks over `app.meshsonar/messaging`; this answers from the same chat store the app shows.
//
// Apple's rules for a CarPlay communication app (CarPlay Developer Guide, October 2026) shape what goes over:
//  * the car screen never shows message text, so [conversations] carries names, unread counts and times only;
//  * Siri reads messages aloud from [unread] (the same preview text a notification uses, so private photo links and
//    MeshTrack positions read as words), sends with [send] and marks them read with [markRead];
//  * the conversation list refreshes no faster than once every [minPush].
//
// Methods (all arguments are a map):
//   conversations {limit?}       -> [{key, title, kind, unread, pinned, lastTsMs}]
//   find {name}                  -> the same rows (contacts with no messages yet too), best name match first
//   unread {key?, limit?}        -> [{id, key, conversation, kind, sender, text, tsMs}], oldest first
//   send {key, text}             -> {ok: bool, error?: String}
//   markRead {keys: [String]}    -> null
//   messages {key, limit?}       -> [{id, sender, text, tsMs, out, state}], oldest first (the Apple Watch thread view;
//                                   the watch shows text, unlike the car screen)
//   status {}                    -> {connected, radio?, driving, pings, heard, ready} (the watch's header line, the car's Drive
//                                   tab); ready = the shell is up, so action, map, gaps, conditions and speak answer
//   contacts {limit?}            -> people and rooms to message (no channels), with or without messages, newest first then
//                                   by name: the car's Contacts tab
//   (action and speak answer {starting: true} while the app is still starting: the caller asks again.)
//   action {name}                -> {ok, message}: the car's Radio tab buttons: announce_near, announce_wide, drive_start,
//                                   drive_stop, ping, connect (set by the shell, [action])
//   repeaters {}                 -> [{key, name, word, status, lastTsMs, role}] worst first: the car's Repeaters tab (My
//                                   repeaters from the hub, set by the shell, [repeaters]); null when it could not load
//   map {lat?, lon?, layer?}     -> up to 12 pins near the car for the CarPlay Map tab (lib/platform/car_map.dart
//                                   nearestCarRepeaters; set by the shell, [map]); without a position, near the drive's
//                                   last ping. layer: repeaters (default), mine, spots (coverage gaps as pins). {dark?} = the
//                                   car's appearance: each repeater row carries `icon` (PNG at `iconScale`), the person's
//                                   Map look (lib/platform/car_pin_image.dart)
//   gaps {lat?, lon?, dark?}     -> {state: ok|loading|failed|nofix, rows: [carGapRows]}: the car's Drive here tab; each row
//                                   carries `ring` (ARGB, carGapRingArgb: the definition's colours for the car's appearance)
//   conditions {lat?, lon?}      -> carConditions map, or {state: loading|failed|nofix}: the car's Conditions tab
//   speak {what, lat?, lon?}     -> {ok, text, lat?, lon?, label?}: what Siri says (lib/platform/car_speech.dart).
//                                   what: repeaters, conditions, gap (+ the spot), ping (sends one and waits for echoes),
//                                   stop (stops the drive), lastping (the drive's latest ping, for spoken results)
// and it calls `changed` on the iPhone side when a conversation changes, and `requestSiri` once notifications are allowed
// (iOS asks "Allow MeshSonar to use Siri?" only if the person was never asked, so it rides on the moment they chose to
// get message alerts instead of popping up on its own).
import 'dart:async';

import 'package:flutter/services.dart';

import '../alerts/alert_coordinator.dart';
import '../chat/delivery_state.dart' show statusWord;
import '../chat/delivery_text.dart' show describeFailure;
import '../chat/models.dart';
import '../chat/quick_replies.dart' show defaultQuickReplies, loadQuickReplies;
import '../chat/db/message_repository.dart' show MessageCursor;
import 'car_pin_image.dart';
import 'local_notifications.dart' show NotificationPermission;

class CarMessaging {
  static const channelName = 'app.meshsonar/messaging';

  /// What the watch shows about the radio and the drive; set by the app once it is bound (AlertsRuntime.bindApp).
  static Map<String, Object?> Function()? status;

  /// The car's Radio tab buttons (announce_near, announce_wide, drive_start, drive_stop, ping); set by the shell.
  static Future<({bool ok, String message})> Function(String name)? action;

  /// My repeaters for the car's Repeaters tab; set by the shell. Null answer = could not load.
  static Future<List<Map<String, Object?>>?> Function()? repeaters;

  /// The CarPlay Map tab's pins near [lat]/[lon]; set by the shell.
  static Future<List<Map<String, Object?>>> Function(double? lat, double? lon, String layer)? map;

  /// The CarPlay Drive here tab: coverage gaps near [lat]/[lon]; set by the shell.
  static Future<Map<String, Object?>> Function(double? lat, double? lon)? gaps;

  /// The CarPlay Conditions tab: the radio outlook near [lat]/[lon]; set by the shell.
  static Future<Map<String, Object?>> Function(double? lat, double? lon)? conditions;

  /// Siri's spoken answers; set by the shell.
  static Future<Map<String, Object?>> Function(String what, double? lat, double? lon)? speak;

  /// The car list never refreshes faster than this.
  static const minPush = Duration(seconds: 2);

  /// Rows the car gets at most (a CarPlay list shows about a dozen without scrolling).
  static const maxConversations = 24;

  static CarMessaging? _live;

  /// The shell has set its handlers ([action], [map], ...): tells the car screen to load now instead of at its next refresh.
  static void shellReady() => _live?._schedulePush();

  final AlertCoordinator alerts;
  final MethodChannel _channel;
  StreamSubscription<void>? _sub;
  Timer? _pushTimer;
  DateTime? _lastPush;
  final DateTime Function() _clock;

  CarMessaging(this.alerts, {MethodChannel? channel, DateTime Function()? clock})
      : _channel = channel ?? const MethodChannel(channelName),
        _clock = clock ?? DateTime.now;

  void start() {
    _live = this;
    _channel.setMethodCallHandler((call) => handle(call.method, call.arguments));
    _sub ??= alerts.conversationsChanged.listen((_) => _schedulePush());
    alerts.addListener(_onAlerts);
    _onAlerts();
    _schedulePush();
  }

  bool _siriAsked = false;

  void _onAlerts() {
    if (_siriAsked || alerts.permission != NotificationPermission.granted) return;
    _siriAsked = true;
    _channel.invokeMethod<void>('requestSiri').catchError((_) {});
  }

  void stop() {
    if (identical(_live, this)) _live = null;
    alerts.removeListener(_onAlerts);
    _channel.setMethodCallHandler(null);
    unawaited(_sub?.cancel());
    _sub = null;
    _pushTimer?.cancel();
  }

  /// Number of `changed` calls sent to the iPhone side (tests).
  int pushes = 0;

  void _schedulePush() {
    if (_pushTimer?.isActive ?? false) return;
    final last = _lastPush;
    final wait = last == null ? Duration.zero : minPush - _clock().difference(last);
    _pushTimer = Timer(wait.isNegative ? Duration.zero : wait, () {
      _lastPush = _clock();
      pushes++;
      _channel.invokeMethod<void>('changed').catchError((_) {});
    });
  }

  Future<Object?> handle(String method, Object? arguments) async {
    final args = arguments is Map ? arguments : const {};
    switch (method) {
      case 'conversations':
        final limit = args['limit'] is int ? args['limit'] as int : maxConversations;
        return [for (final c in _list().take(limit)) _row(c)];
      case 'find':
        final name = args['name'];
        return name is String ? [for (final c in findConversations(_targets(), name)) _row(c)] : const [];
      case 'unread':
        final key = args['key'];
        final limit = args['limit'] is int ? args['limit'] as int : 20;
        return _unread(key is String && key.isNotEmpty ? key : null, limit);
      case 'send':
        final key = args['key'];
        final text = args['text'];
        if (key is! String || text is! String || text.trim().isEmpty) return {'ok': false, 'error': 'nothing to send'};
        if (alerts.chat?.listRadioId == null) return {'ok': false, 'error': 'no radio', 'message': const OutsideSend.noRadio().message};
        if (!_targets().any((c) => c.key == key)) return {'ok': false, 'error': 'no such conversation'};
        final r = alerts.sendOutside(key, text.trim());
        // 'message': words the watch and Siri show or say as they are ("Too long ... by 12 bytes. Say it shorter.").
        return r.ok ? {'ok': true, 'id': r.messageId} : {'ok': false, 'error': r.error, 'message': r.message};
      case 'messages':
        final key = args['key'];
        final limit = args['limit'] is int ? args['limit'] as int : 30;
        return key is String && key.isNotEmpty ? _messages(key, limit.clamp(1, 100)) : const [];
      case 'status':
        // 'ready': the shell answers the car's other tabs too ([shellReady]).
        return {...status?.call() ?? const {'connected': false, 'driving': false, 'pings': 0, 'heard': 0}, 'ready': action != null};
      case 'contacts':
        final limit = args['limit'] is int ? args['limit'] as int : maxConversations;
        final rows = _targets().where((c) => c.kind != ConvKind.channel).toList()
          ..sort((a, b) {
            final t = (b.lastTsMs ?? 0).compareTo(a.lastTsMs ?? 0);
            return t != 0 ? t : a.title.toLowerCase().compareTo(b.title.toLowerCase());
          });
        return [for (final c in rows.take(limit)) _row(c)];
      case 'action':
        final name = args['name'];
        final a = action;
        if (name is! String || a == null) return {'ok': false, 'starting': true, 'message': 'MeshSonar is still starting. Try again in a moment.'};
        final r = await a(name);
        return {'ok': r.ok, 'message': r.message};
      case 'repeaters':
        final f = repeaters;
        return f == null ? null : await f();
      case 'map':
        final f = map;
        double? n(Object? v) => v is num ? v.toDouble() : null;
        final layer = args['layer'];
        if (f == null) return const [];
        final rows = await f(n(args['lat']), n(args['lon']), layer is String ? layer : 'repeaters');
        return withCarPinIcons(rows, dark: args['dark'] is bool ? args['dark'] as bool : true);
      case 'gaps':
        final f = gaps;
        double? n(Object? v) => v is num ? v.toDouble() : null;
        if (f == null) return const {'state': 'loading', 'rows': []};
        final g = await f(n(args['lat']), n(args['lon']));
        final dark = args['dark'] is bool ? args['dark'] as bool : true;
        final rows = g['rows'];
        return {...g, if (rows is List) 'rows': [for (final r in rows) r is Map ? withCarGapRing(r.cast<String, Object?>(), dark: dark) : r]};
      case 'speak':
        final f = speak;
        final what = args['what'];
        double? n(Object? v) => v is num ? v.toDouble() : null;
        if (f == null || what is! String) return const {'ok': false, 'starting': true, 'text': 'MeshSonar is still starting. Try again in a moment.'};
        return await f(what, n(args['lat']), n(args['lon']));
      case 'conditions':
        final f = conditions;
        double? n(Object? v) => v is num ? v.toDouble() : null;
        return f == null ? const {'state': 'loading'} : await f(n(args['lat']), n(args['lon']));
      case 'retry':
        // Send again on a failed message (the watch): the same new send as the bubble's retry icon.
        final id = args['id'];
        final chat = alerts.chat;
        if (id is! String || chat == null) return {'ok': false, 'message': 'MeshSonar is still starting. Try again in a moment.'};
        final ok = chat.retryFailed(id);
        return ok ? {'ok': true} : {'ok': false, 'message': chat.store.messages.get(id)?.failReason?.describe() ?? 'It could not be sent again.'};
      case 'quickReplies':
        // The person's own quick replies (Settings > Messages > Quick replies), so the watch offers the same ones.
        final chat = alerts.chat;
        return chat == null ? defaultQuickReplies : loadQuickReplies(chat.store);
      case 'markRead':
        final keys = args['keys'];
        if (keys is List) {
          for (final k in keys.whereType<String>().toSet()) {
            alerts.markReadOutside(k);
          }
        }
        return null;
      default:
        throw MissingPluginException(method);
    }
  }

  /// The chat list as the app shows it; [includeEmpty] adds contacts and channels with no messages yet (Siri can start one).
  List<ConversationSummary> _list({bool includeEmpty = false}) {
    final chat = alerts.chat;
    if (chat == null) return const [];
    final rows = chat.conversations(radioId: chat.listRadioId, includeEmpty: includeEmpty).where((c) => !c.isSystem).toList();
    rows.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return (b.lastTsMs ?? 0).compareTo(a.lastTsMs ?? 0);
    });
    return rows;
  }

  /// Everything Siri can send to: the chat list, plus people and rooms in the contact book with no conversation yet
  /// (blocked contacts left out).
  List<ConversationSummary> _targets() {
    final chat = alerts.chat;
    final radioId = chat?.listRadioId;
    final rows = _list(includeEmpty: true);
    if (chat == null || radioId == null) return rows;
    final have = {for (final c in rows) c.key};
    for (final c in chat.store.contacts.list(radioId, includeBlocked: false)) {
      final kind = switch (c.type) {
        ContactType.companion => ConvKind.dm,
        ContactType.room => ConvKind.room,
        _ => null,
      };
      if (kind == null) continue;
      final key = kind == ConvKind.dm ? ConvKey.dm(c.prefix) : ConvKey.room(c.prefix);
      if (have.add(key)) rows.add(ConversationSummary(key: key, kind: kind, radioId: radioId, title: c.displayName));
    }
    return rows;
  }

  static Map<String, Object?> _row(ConversationSummary c) => {
        'key': c.key,
        'title': c.title,
        'kind': c.kind.name,
        'unread': c.markedUnread && c.unread == 0 ? 1 : c.unread,
        'pinned': c.pinned,
        'lastTsMs': c.lastTsMs,
      };

  /// The last [limit] messages of one conversation, oldest first, for the watch's thread view. Text goes through the same
  /// preview as a notification (photo links and MeshTrack positions read as words).
  List<Map<String, Object?>> _messages(String key, int limit) {
    final chat = alerts.chat;
    if (chat == null || chat.conversation(key) == null) return const [];
    final c = chat.conversation(key)!;
    final msgs = chat.page(key, limit: limit).messages.toList().reversed;
    return [
      for (final m in msgs)
        {
          'id': m.id,
          'sender': m.direction == Direction.outgoing
              ? 'You'
              : ((m.senderName?.trim().isNotEmpty ?? false) ? m.senderName!.trim() : c.title),
          'text': alertPreviewText(m.text),
          'tsMs': m.tsLocalMs,
          'out': m.direction == Direction.outgoing,
          'state': m.state.name,
          // The phone's own status word (lib/chat/delivery_state.dart StatusWords: Sending, Retrying n of m, Sent, Delivered, Failed): one vocabulary on
          // every screen. Empty for incoming messages.
          if (m.direction == Direction.outgoing) 'label': statusWord(m),
          if (m.direction == Direction.outgoing && m.state == MessageState.failed) ...{
            'why': describeFailure(m, chat.deliveryTries(m.id)),
            'canRetry': true,
          },
        },
    ];
  }

  List<Map<String, Object?>> _unread(String? key, int limit) {
    final chat = alerts.chat;
    if (chat == null) return const [];
    final convs = key == null ? _list().where((c) => c.unread > 0) : [?chat.conversation(key)];
    final out = <Map<String, Object?>>[];
    for (final c in convs) {
      final n = key == null ? c.unread : (c.unread > 0 ? c.unread : 1);
      // The newest [n] INCOMING messages: a reply of yours in between must not push an unread one out of the window (the
      // page counts every message), so page back until there are enough, at most a few pages.
      final want = n.clamp(1, limit);
      final got = <ChatMessage>[];
      MessageCursor? before;
      for (var pages = 0; pages < 5 && got.length < want; pages++) {
        final page = chat.page(c.key, before: before, limit: 50);
        got.addAll(page.messages.where((m) => m.direction == Direction.incoming).take(want - got.length));
        before = page.next;
        if (before == null) break;
      }
      final msgs = got.reversed;
      for (final m in msgs) {
        out.add({
          'id': m.id,
          'key': c.key,
          'conversation': c.title,
          'kind': c.kind.name,
          'sender': (m.senderName?.trim().isNotEmpty ?? false) ? m.senderName!.trim() : c.title,
          'text': alertPreviewText(m.text),
          'tsMs': m.tsLocalMs,
        });
      }
    }
    out.sort((a, b) => (a['tsMs'] as int).compareTo(b['tsMs'] as int));
    return out.length > limit ? out.sublist(out.length - limit) : out;
  }
}

/// Conversations whose name matches what the person said to Siri: exact first, then starts-with, then contains, then
/// every spoken word found in the name. Case, punctuation and a leading "#" or "the" are ignored.
List<ConversationSummary> findConversations(List<ConversationSummary> all, String spoken) {
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  var q = norm(spoken);
  for (final lead in const ['the ', 'channel ', 'room ']) {
    if (q.startsWith(lead)) q = q.substring(lead.length);
  }
  for (final tail in const [' channel', ' room']) {
    if (q.endsWith(tail)) q = q.substring(0, q.length - tail.length);
  }
  if (q.isEmpty) return const [];
  final exact = <ConversationSummary>[], starts = <ConversationSummary>[], contains = <ConversationSummary>[], words = <ConversationSummary>[];
  final qWords = q.split(' ');
  for (final c in all) {
    final t = norm(c.title);
    if (t == q) {
      exact.add(c);
    } else if (t.startsWith(q)) {
      starts.add(c);
    } else if (t.contains(q)) {
      contains.add(c);
    } else if (qWords.every(t.contains)) {
      words.add(c);
    }
  }
  if (exact.isNotEmpty) return exact;
  return [...starts, ...contains, ...words];
}
