// flutter_local_notifications behind [LocalNotifications].
//
// Why this plugin: BSD-3-Clause, maintained (22.x, MaikuB), it is what the official MeshCore app and MeshCore Open ship
// (design doc 4.1), iOS permissions can be requested later and separately from init, `threadIdentifier` gives per-
// conversation threads and the system's own grouped summary on iOS, and the same plugin starts the Android foreground
// service, so one dependency covers both OSes. Alternatives rejected: awesome_notifications (heavier, push-oriented, more
// permissions), plain `UNUserNotificationCenter` channels (no Android, we would write both sides).
//
// Not covered by any test on this machine (no device): the unit tests use a fake LocalNotifications. See
// docs/BACKGROUND_BLE_SPIKE.md for what was and was not verified on a device.
import 'dart:async';
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:url_launcher/url_launcher.dart';

import 'local_notifications.dart';

/// Where a notification button pressed without opening the app (Android Reply typed in the shade, Mark as read on both)
/// is forwarded: the plugin runs those in a background isolate, which cannot reach the radio, so it hands them to the
/// app's main isolate in the same process. The app made the notification itself, so its process is normally still there.
const String _actionPort = 'app.meshsonar/notification-actions';

@pragma('vm:entry-point')
void notificationActionInBackground(NotificationResponse r) {
  final port = IsolateNameServer.lookupPortByName(_actionPort);
  if (port != null) {
    port.send(<String, String?>{'payload': r.payload, 'action': r.actionId, 'input': r.input});
    return;
  }
  // The app is not running: say so rather than drop a typed reply without a word.
  if (r.actionId == PluginLocalNotifications._replyAction && (r.input?.trim().isNotEmpty ?? false)) {
    unawaited(PluginLocalNotifications.sayNotSent(r.payload ?? ''));
  }
}

class PluginLocalNotifications implements LocalNotifications {
  final FlutterLocalNotificationsPlugin _p = FlutterLocalNotificationsPlugin();
  static const _badgeChannel = MethodChannel('app.meshsonar/alerts');
  static const _oldAndroidChannelId = 'messages';
  bool _ready = false;

  /// The iOS category that carries the Reply text field on message notifications.
  static const _messageCategory = 'message';
  static const _replyAction = 'reply';

  /// The iOS category of a failed-message notice, with its Send again button.
  static const _failedCategory = 'failed';
  static const _retryAction = 'retry';
  static const _readAction = 'read';

  /// The background half could not reach the app: one plain notice so the person knows the reply did not go.
  static Future<void> sayNotSent(String payload) async {
    try {
      final p = FlutterLocalNotificationsPlugin();
      final quiet = androidMessageChannel(sound: false, vibrate: false);
      await p.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings(androidNotificationIcon)));
      await p.show(
        id: 9,
        title: 'Reply not sent',
        body: 'MeshSonar was not running. Open it and send again.',
        notificationDetails: NotificationDetails(
          // The app is not running, so its switches are not known here: quiet is the safe answer.
          android: AndroidNotificationDetails(quiet.id, quiet.name,
              importance: Importance.high, priority: Priority.high, playSound: false, enableVibration: false),
        ),
        payload: payload,
      );
    } catch (_) {}
  }

  @override
  Future<void> init({required void Function(String payload) onTap, void Function(String payload, String text)? onReply, void Function(String payload)? onRetry, void Function(String payload)? onMarkRead}) async {
    if (_ready) return;
    final darwin = DarwinInitializationSettings(
      // Never prompt from init: the person is asked later, at a moment they chose, after our own explanation.
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
      // Reply from the notification. `foreground`: the reply is sent by the running app over its radio link, so iOS
      // hands the text to the app itself (a background isolate could not reach the radio).
      notificationCategories: [
        // allowInCarPlay: CarPlay announces these (sender and conversation only; iOS never shows the text there).
        DarwinNotificationCategory(_messageCategory, actions: [
          DarwinNotificationAction.text(_replyAction, 'Reply', buttonTitle: 'Send', placeholder: 'Message',
              options: {DarwinNotificationActionOption.foreground}),
          // Mark as read needs no screen: iOS wakes the app in the background for it.
          DarwinNotificationAction.plain(_readAction, 'Mark as read'),
        ], options: {DarwinNotificationCategoryOption.allowInCarPlay}),
        // Send again is sent by the running app over its radio link, like Reply.
        DarwinNotificationCategory(_failedCategory, actions: [
          DarwinNotificationAction.plain(_retryAction, 'Send again', options: {DarwinNotificationActionOption.foreground}),
        ], options: {DarwinNotificationCategoryOption.allowInCarPlay}),
      ],
    );
    const android = AndroidInitializationSettings(androidNotificationIcon);
    void handle(String? p, String? actionId, String? input) {
      if (p == null || p.isEmpty) return;
      final text = input?.trim();
      if (actionId == _replyAction) {
        if (text != null && text.isNotEmpty) onReply?.call(p, text);
        return;
      }
      if (actionId == _retryAction) {
        onRetry?.call(p);
        return;
      }
      if (actionId == _readAction) {
        onMarkRead?.call(p);
        return;
      }
      onTap(p);
    }

    // Buttons pressed without opening the app arrive from the background isolate through this port.
    IsolateNameServer.removePortNameMapping(_actionPort);
    final port = ReceivePort();
    IsolateNameServer.registerPortWithName(port.sendPort, _actionPort);
    port.listen((m) {
      if (m is Map) handle(m['payload'] as String?, m['action'] as String?, m['input'] as String?);
    });
    await _p.initialize(
      settings: InitializationSettings(android: android, iOS: darwin),
      onDidReceiveNotificationResponse: (r) => handle(r.payload, r.actionId, r.input),
      onDidReceiveBackgroundNotificationResponse: notificationActionInBackground,
    );
    _ready = true;
    if (Platform.isAndroid) {
      try {
        await _p
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.deleteNotificationChannel(channelId: _oldAndroidChannelId);
      } catch (_) {}
    }
  }

  @override
  Future<({String payload, String? reply})?> launchDetails() async {
    final d = await _p.getNotificationAppLaunchDetails();
    if (d == null || !d.didNotificationLaunchApp) return null;
    final r = d.notificationResponse;
    final p = r?.payload;
    if (r == null || p == null || p.isEmpty) return null;
    final text = r.actionId == _replyAction ? r.input?.trim() : null;
    return (payload: p, reply: text == null || text.isEmpty ? null : text);
  }

  @override
  Future<NotificationPermission> permission() async {
    if (Platform.isIOS) {
      final o = await _p.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.checkPermissions();
      if (o == null) return NotificationPermission.notDetermined;
      if (o.isEnabled) return NotificationPermission.granted;
      // checkPermissions cannot tell "never asked" from "denied". Our own record of having asked decides (AlertPrefs.asked),
      // see AlertsController.permission.
      return NotificationPermission.notDetermined;
    }
    if (Platform.isAndroid) {
      final on = await _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.areNotificationsEnabled();
      return on == true ? NotificationPermission.granted : NotificationPermission.notDetermined;
    }
    return NotificationPermission.restricted;
  }

  @override
  Future<NotificationPermission> requestPermission() async {
    if (Platform.isIOS) {
      final ok = await _p
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true, carPlay: true);
      return ok == true ? NotificationPermission.granted : NotificationPermission.denied;
    }
    if (Platform.isAndroid) {
      final ok = await _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
      return ok == true ? NotificationPermission.granted : NotificationPermission.denied;
    }
    return NotificationPermission.restricted;
  }

  @override
  Future<void> show(AlertNotification n) async {
    // Previews on: the conversation's unread messages as a conversation (who said what, newest last), like Signal or
    // Messages, instead of only the newest line.
    // Previews off: "New message" as the one line, because Android Auto only shows and reads out messages in this style.
    final lines = n.lines.isEmpty && n.canReply ? [AlertLine(null, n.body, DateTime.now().millisecondsSinceEpoch)] : n.lines;
    final style = lines.isEmpty
        ? null
        : MessagingStyleInformation(
            const Person(name: 'You', key: 'me'),
            conversationTitle: n.group ? n.title : null,
            groupConversation: n.group,
            messages: [
              for (final l in lines)
                Message(l.text, DateTime.fromMillisecondsSinceEpoch(l.tsMs), Person(name: l.sender ?? n.title, key: l.sender ?? n.threadId)),
            ],
          );
    final channel = androidMessageChannel(sound: !n.silent, vibrate: n.vibrate);
    final android = AndroidNotificationDetails(
      channel.id,
      channel.name,
      channelDescription: 'New chat messages from your radio',
      importance: Importance.high,
      priority: Priority.high,
      groupKey: 'app.meshsonar.chat',
      playSound: !n.silent,
      enableVibration: n.vibrate,
      category: AndroidNotificationCategory.message,
      visibility: NotificationVisibility.private,
      styleInformation: style,
      actions: [
        // Typed in the shade and sent without opening the app (the running app sends it over its radio link).
        if (n.canReply)
          const AndroidNotificationAction(_replyAction, 'Reply',
              showsUserInterface: false,
              allowGeneratedReplies: true,
              // Semantic actions: a paired Wear OS watch offers Reply and Mark as read on its own.
              semanticAction: SemanticAction.reply,
              inputs: [AndroidNotificationActionInput(label: 'Message')]),
        if (n.canReply) const AndroidNotificationAction(_readAction, 'Mark as read', showsUserInterface: false, semanticAction: SemanticAction.markAsRead),
        if (n.canRetry) const AndroidNotificationAction(_retryAction, 'Send again', showsUserInterface: true),
      ],
    );
    final darwin = DarwinNotificationDetails(
      threadIdentifier: n.threadId,
      presentSound: !n.silent,
      badgeNumber: n.badge,
      // Never time-sensitive or critical: Focus / Do Not Disturb must be able to hold these back.
      interruptionLevel: InterruptionLevel.active,
      categoryIdentifier: n.canRetry ? _failedCategory : (n.canReply ? _messageCategory : null),
    );
    await _p.show(
      id: n.id,
      title: n.title,
      body: n.body,
      notificationDetails: NotificationDetails(android: android, iOS: darwin),
      payload: n.payload,
    );
  }

  @override
  Future<void> cancelConversation(int id) => _p.cancel(id: id);

  @override
  Future<void> cancelAll() => _p.cancelAll();

  @override
  Future<void> setBadge(int count) async {
    if (!Platform.isIOS) return;
    try {
      await _badgeChannel.invokeMethod<void>('setBadge', count);
    } catch (_) {}
  }

  @override
  Future<bool> openSystemSettings() async {
    if (Platform.isIOS) return launchUrl(Uri.parse('app-settings:'));
    if (Platform.isAndroid) {
      try {
        await _badgeChannel.invokeMethod<void>('openNotificationSettings');
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }
}

/// Drive start on Android 13+: the drive's foreground-service notification ("MeshSonar is recording a drive") stays
/// hidden until notifications are allowed, and nothing else asks before a first drive (seen on the API 36 emulator,
/// 2026-11-28). Best effort: the drive starts whatever the answer, and Android itself stops showing the prompt after the
/// person declines twice.
Future<void> askAndroidNotificationsForDrive() async {
  if (!Platform.isAndroid) return;
  try {
    final a = FlutterLocalNotificationsPlugin().resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (a == null || await a.areNotificationsEnabled() == true) return;
    await a.requestNotificationsPermission();
  } catch (_) {}
}
