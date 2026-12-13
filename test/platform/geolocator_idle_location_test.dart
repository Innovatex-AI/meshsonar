// GPS between drives (Dec 13 2026, "GPS hangs, then works"): the idle stream must never be one iOS can pause for good, and must
// be accurate enough for the map's dot; the location button gets a precise stream of its own through the hub.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:meshsonar/platform/geolocator_idle_location.dart';
import 'package:meshsonar/platform/geolocator_stream_hub.dart';

Position pos(double lat, {double accuracy = 5}) => Position(
    longitude: -83.0,
    latitude: lat,
    timestamp: DateTime.utc(2026, 12, 13, 15),
    accuracy: accuracy,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0);

void main() {
  test('iOS idle stream: auto-pause OFF (a paused stream never resumed in front), ~100 m accuracy, 100 m filter, no background', () {
    final s = GeolocatorIdleLocationSource(platform: TargetPlatform.iOS).settings(false) as AppleSettings;
    expect(s.pauseLocationUpdatesAutomatically, isFalse);
    expect(s.accuracy, LocationAccuracy.medium);
    expect(s.distanceFilter, 100);
    expect(s.allowBackgroundLocationUpdates, isFalse);
  });

  test('Android idle stream: Android location manager (no Google dialog), ~100 m, 100 m filter, no foreground service', () {
    final s = GeolocatorIdleLocationSource(platform: TargetPlatform.android).settings(false) as AndroidSettings;
    expect(s.forceLocationManager, isTrue);
    expect(s.accuracy, LocationAccuracy.medium);
    expect(s.distanceFilter, 100);
    expect(s.foregroundNotificationConfig, isNull);
  });

  test('location button stream: best accuracy, every fix, foreground only, on both platforms', () {
    final ios = GeolocatorIdleLocationSource(platform: TargetPlatform.iOS).locateSettings() as AppleSettings;
    expect(ios.accuracy, LocationAccuracy.best);
    expect(ios.distanceFilter, 0);
    expect(ios.pauseLocationUpdatesAutomatically, isFalse);
    expect(ios.allowBackgroundLocationUpdates, isFalse);
    final android = GeolocatorIdleLocationSource(platform: TargetPlatform.android).locateSettings() as AndroidSettings;
    expect(android.accuracy, LocationAccuracy.best);
    expect(android.forceLocationManager, isTrue);
    expect(android.foregroundNotificationConfig, isNull);
  });

  test('the location button lifts the idle stream to precise settings and drops back to idle when done', () async {
    final opened = <LocationSettings>[];
    StreamController<Position>? native;
    final hub = GeolocatorStreamHub(open: (s) {
      opened.add(s);
      native = StreamController<Position>();
      return native!.stream;
    });
    final src = GeolocatorIdleLocationSource(hub: hub, platform: TargetPlatform.iOS);
    final idleGot = <double>[];
    final idle = src.fixes(background: false).listen((f) => idleGot.add(f.lat));
    await pumpEventQueue();
    expect(hub.activeKey, 'idle-fg');
    final got = <double?>[];
    final loc = src.locate().listen((f) => got.add(f.accuracyM));
    await pumpEventQueue();
    expect(hub.activeKey, 'locate');
    expect(opened.last.accuracy, LocationAccuracy.best);
    native!.add(pos(40.0, accuracy: 12));
    await pumpEventQueue();
    expect(got, [12]);
    expect(idleGot, [40.0], reason: 'the idle watcher hears the precise fixes too');
    await loc.cancel();
    await pumpEventQueue();
    expect(hub.activeKey, 'idle-fg');
    expect(opened.last.accuracy, LocationAccuracy.medium);
    await idle.cancel();
    await pumpEventQueue();
    expect(hub.activeKey, isNull);
  });
}
