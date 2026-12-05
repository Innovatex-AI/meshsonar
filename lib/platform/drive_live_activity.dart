// The drive's Live Activity on iOS (Lock Screen and Dynamic Island): ios/Runner/DriveActivityChannel.swift draws nothing
// itself, it hands the numbers to ActivityKit; ios/MeshSonarWidgets draws them. Elsewhere, and whenever iOS refuses
// (Live Activities off in Settings), every call quietly does nothing.
import 'dart:io' show Platform;

import 'package:flutter/services.dart';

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
