// Keeps the radio connection (and so incoming-message alerts) alive while the app is not in front.
//
//  * Android: a foreground service of type connectedDevice with a quiet, ongoing notification ("Connected to <radio>").
//    Android allows BLE in a foreground service without the 10-second limit iOS has. Implemented with
//    flutter_local_notifications' service support (no custom Kotlin service); declared in AndroidManifest.xml.
//    - NOT sticky: a sticky service is restarted by Android with a null intent after the process dies, and the plugin's
//      service reads that intent without a check, so the app would crash. A restarted service would hold no radio anyway.
//    - The app can start it only while it is on screen (Android 12+), so it stays up while the app tries to get a dropped
//      radio back; [update] changes what the notification says.
//  * iOS: nothing to start. Background behaviour comes from the `bluetooth-central` mode and, experimentally, the wake
//    keeper (lib/platform/ios_wake_keeper.dart). See docs/BACKGROUND_BLE_SPIKE.md.
import 'dart:io' show Platform;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'local_notifications.dart';

/// What the ongoing notification says.
String backgroundLinkText(String radioName, {required bool connected}) => connected ? 'Connected to $radioName' : 'Looking for $radioName';

abstract class BackgroundLinkService {
  /// True when the platform has such a service.
  bool get supported;

  /// Starts it, or shows the new radio's name when it already runs. Never throws: Android refuses a start from the
  /// background, and the caller tries again when the app is on screen.
  Future<void> start({required String radioName});

  /// The link dropped or came back while the service runs: change the words. Nothing when it does not run.
  Future<void> update({required String radioName, required bool connected});
  Future<void> stop();
  bool get running;
}

class NoBackgroundLinkService implements BackgroundLinkService {
  const NoBackgroundLinkService();
  @override
  bool get supported => false;
  @override
  bool get running => false;
  @override
  Future<void> start({required String radioName}) async {}
  @override
  Future<void> update({required String radioName, required bool connected}) async {}
  @override
  Future<void> stop() async {}
}

class AndroidBackgroundLinkService implements BackgroundLinkService {
  final FlutterLocalNotificationsPlugin _p;
  bool _running = false;
  AndroidBackgroundLinkService([FlutterLocalNotificationsPlugin? p]) : _p = p ?? FlutterLocalNotificationsPlugin();

  @override
  bool get supported => Platform.isAndroid;
  @override
  bool get running => _running;

  static const _details = AndroidNotificationDetails(
    'connection',
    'Radio connection',
    channelDescription: 'Shown while MeshSonar keeps your radio connected in the background',
    importance: Importance.low,
    priority: Priority.low,
    ongoing: true,
    onlyAlertOnce: true,
    playSound: false,
    enableVibration: false,
  );

  @override
  Future<void> start({required String radioName}) async {
    if (!supported) return;
    if (_running) return update(radioName: radioName, connected: true);
    final android = _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;
    _running = true; // a second call meanwhile must not start it twice
    try {
      await android.startForegroundService(
        id: foregroundServiceNotificationId,
        title: 'MeshSonar',
        body: backgroundLinkText(radioName, connected: true),
        notificationDetails: _details,
        startType: AndroidServiceStartType.startNotSticky,
        foregroundServiceTypes: {AndroidServiceForegroundType.foregroundServiceTypeConnectedDevice},
      );
    } catch (_) {
      _running = false;
    }
  }

  @override
  Future<void> update({required String radioName, required bool connected}) async {
    if (!_running) return;
    try {
      // The same notification id: Android changes the service's own notification in place.
      await _p.show(
        id: foregroundServiceNotificationId,
        title: 'MeshSonar',
        body: backgroundLinkText(radioName, connected: connected),
        notificationDetails: const NotificationDetails(android: _details),
      );
    } catch (_) {}
  }

  @override
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    try {
      await _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.stopForegroundService();
    } catch (_) {}
  }
}
