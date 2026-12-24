// The drive's Live Activity on iOS (Lock Screen and Dynamic Island): ios/Runner/DriveActivityChannel.swift draws nothing
// itself, it hands the numbers to ActivityKit; ios/MeshSonarWidgets draws them. Elsewhere, and whenever iOS refuses
// (Live Activities off in Settings), every call quietly does nothing.
// Android: the same numbers go into the drive's own notification (the one geolocator's location service shows).
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'local_notifications.dart' show androidNotificationIcon;

/// What the activity shows.
class DriveActivityState {
  final int pings;
  final int heard;
  final int repeaters;
  final String distance;
  final String status;
  final bool? lastHeard;
  const DriveActivityState({required this.pings, required this.heard, required this.repeaters, required this.distance, required this.status, this.lastHeard});

  Map<String, Object?> toMap() => {
        'pings': pings,
        'heard': heard,
        'repeaters': repeaters,
        'distance': distance,
        'status': status,
        'lastHeard': lastHeard,
      };

  @override
  bool operator ==(Object other) =>
      other is DriveActivityState && other.pings == pings && other.heard == heard && other.repeaters == repeaters && other.distance == distance && other.status == status && other.lastHeard == lastHeard;
  @override
  int get hashCode => Object.hash(pings, heard, repeaters, distance, status, lastHeard);
}

abstract class DriveActivitySink {
  Future<void> start(DateTime startedAt, DriveActivityState s);
  Future<void> update(DriveActivityState s);
  Future<void> end();
}

class NoDriveActivity implements DriveActivitySink {
  const NoDriveActivity();
  @override
  Future<void> start(DateTime startedAt, DriveActivityState s) async {}
  @override
  Future<void> update(DriveActivityState s) async {}
  @override
  Future<void> end() async {}
}

class ChannelDriveActivity implements DriveActivitySink {
  static const _ch = MethodChannel('app.meshsonar/live_activity');

  Future<void> _call(String m, [Object? args]) async {
    if (!Platform.isIOS) return;
    try {
      await _ch.invokeMethod<void>(m, args);
    } catch (_) {}
  }

  @override
  Future<void> start(DateTime startedAt, DriveActivityState s) => _call('start', {...s.toMap(), 'startedAtMs': startedAt.millisecondsSinceEpoch});
  @override
  Future<void> update(DriveActivityState s) => _call('update', s.toMap());
  @override
  Future<void> end() => _call('end');
}

/// Android: pings, heard, repeaters and distance in the "MeshSonar is recording a drive" notification.
class NotificationDriveActivity implements DriveActivitySink {
  /// geolocator_android's GeolocatorLocationService: ONGOING_NOTIFICATION_ID and CHANNEL_ID.
  static const int notificationId = 75415;
  static const String channelId = 'geolocator_channel_01';

  static String text(DriveActivityState s) => '${s.heard} of ${s.pings} pings heard · ${s.repeaters} repeater${s.repeaters == 1 ? '' : 's'} · ${s.distance}';

  bool _on = false;

  @override
  Future<void> start(DateTime startedAt, DriveActivityState s) {
    _on = true;
    return update(s);
  }

  @override
  Future<void> update(DriveActivityState s) async {
    if (!_on || s.pings == 0) return;
    try {
      final p = FlutterLocalNotificationsPlugin();
      final android = p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      // Only while the service shows it: a notification of our own would stay behind when the app is closed.
      final up = (await android?.getActiveNotifications() ?? const []).any((n) => n.id == notificationId);
      if (!up || !_on) return;
      await p.show(
        id: notificationId,
        title: 'MeshSonar is recording a drive',
        body: text(s),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(channelId, 'Drive recording',
              icon: androidNotificationIcon, importance: Importance.low, priority: Priority.low, ongoing: true, onlyAlertOnce: true, playSound: false, enableVibration: false),
        ),
      );
    } catch (_) {}
  }

  /// The service takes its notification away when the drive stops.
  @override
  Future<void> end() async => _on = false;
}
