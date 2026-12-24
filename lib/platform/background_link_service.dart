// Keeps the radio connection (and so incoming-message alerts) alive while the app is not in front.
//
//  * Android: a foreground service of type connectedDevice with a quiet, ongoing notification ("Connected to <radio>").
//    Android allows BLE in a foreground service without the 10-second limit iOS has. Implemented with
//    flutter_local_notifications' service support (no custom Kotlin service); declared in AndroidManifest.xml.
//    NOT compiled or run on this Mac: the Android toolchain is not installed and Android work is on hold. It is written
//    to compile in principle and kept behind this interface.
//  * iOS: nothing to start. Background behaviour comes from the `bluetooth-central` mode and, experimentally, the wake
//    keeper (lib/platform/ios_wake_keeper.dart). See docs/BACKGROUND_BLE_SPIKE.md.
import 'dart:io' show Platform;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'local_notifications.dart';

abstract class BackgroundLinkService {
  /// True when the platform has such a service.
  bool get supported;

  /// Starts it, or puts [radioName] in the notification when it is already running.
  Future<void> start({required String radioName});

  /// The radio is gone for now: the notification says so. No-op when not running.
  Future<void> lost();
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
  Future<void> lost() async {}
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

  @override
  Future<void> start({required String radioName}) async {
    if (!supported) return;
    final body = 'Connected to $radioName. Messages from your radio can alert you.';
    if (_running) return _say(body);
    final android = _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;
    await android.startForegroundService(
      id: foregroundServiceNotificationId,
      title: 'MeshSonar',
      body: body,
      notificationDetails: _details,
      // Not sticky: a service Android restarts by itself has no app behind it and no radio.
      startType: AndroidServiceStartType.startNotSticky,
      foregroundServiceTypes: {AndroidServiceForegroundType.foregroundServiceTypeConnectedDevice},
    );
    _running = true;
  }

  static const _details = AndroidNotificationDetails(
    'connection',
    'Radio connection',
    channelDescription: 'Shown while MeshSonar keeps your radio connected in the background',
    importance: Importance.low,
    priority: Priority.low,
    ongoing: true,
    playSound: false,
    enableVibration: false,
  );

  /// Same id as the service's notification, so Android replaces its text.
  Future<void> _say(String body) => _p.show(
      id: foregroundServiceNotificationId, title: 'MeshSonar', body: body, notificationDetails: const NotificationDetails(android: _details));

  @override
  Future<void> lost() async {
    if (_running) await _say('Radio not connected. Trying to reconnect.');
  }

  @override
  Future<void> stop() async {
    if (!_running) return;
    final android = _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.stopForegroundService();
    _running = false;
  }
}
