// Drive GPS settings per battery mode, and the re-subscribe when the mode changes during a drive (battery plan §3, A10).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:meshsonar/core/drive_gps_tuning.dart';
import 'package:meshsonar/platform/geolocator_location.dart';
import 'package:meshsonar/platform/geolocator_stream_hub.dart';

Position pos(double lat) => Position(
    longitude: -84.19,
    latitude: lat,
    timestamp: DateTime.utc(2026, 11, 17),
    accuracy: 5,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0);

void main() {
  test('iOS settings per mode: best / high / standard / parked; auto-pause stays off, background on', () {
    final src = GeolocatorLocationSource(tuning: DriveGpsTuning(), platform: TargetPlatform.iOS);
    final want = {
      DriveGpsMode.best: (LocationAccuracy.bestForNavigation, 0),
      DriveGpsMode.high: (LocationAccuracy.best, 0),
      DriveGpsMode.standard: (LocationAccuracy.high, 15),
      DriveGpsMode.parked: (LocationAccuracy.medium, 50),
    };
    for (final e in want.entries) {
      final s = src.settingsFor(e.key) as AppleSettings;
      expect(s.accuracy, e.value.$1, reason: e.key.name);
      expect(s.distanceFilter, e.value.$2, reason: e.key.name);
      expect(s.pauseLocationUpdatesAutomatically, isFalse);
      expect(s.allowBackgroundLocationUpdates, isTrue);
      expect(s.activityType, ActivityType.automotiveNavigation);
    }
  });

  test('Android keeps the foreground notification in every mode', () {
    final src = GeolocatorLocationSource(tuning: DriveGpsTuning(), platform: TargetPlatform.android);
    for (final m in DriveGpsMode.values) {
      final s = src.settingsFor(m) as AndroidSettings;
      expect(s.foregroundNotificationConfig, isNotNull);
    }
    expect((src.settingsFor(DriveGpsMode.standard) as AndroidSettings).distanceFilter, 15);
  });

  test('Android never uses the fused provider (Google Location Accuracy dialog loop)', () {
    final src = GeolocatorLocationSource(tuning: DriveGpsTuning(), platform: TargetPlatform.android);
    for (final m in DriveGpsMode.values) {
      expect((src.settingsFor(m) as AndroidSettings).forceLocationManager, isTrue, reason: '$m');
    }
    expect((src.oneShotSettings() as AndroidSettings).forceLocationManager, isTrue);
  });

  test('the ping-time one-shot is always precise, even while parked', () {
    final tuning = DriveGpsTuning();
    final src = GeolocatorLocationSource(tuning: tuning, platform: TargetPlatform.iOS);
    tuning.mode = DriveGpsMode.parked;
    expect(src.oneShotSettings().accuracy, LocationAccuracy.best);
    tuning.mode = DriveGpsMode.best;
    expect(src.oneShotSettings().accuracy, LocationAccuracy.bestForNavigation);
  });

  test('a mode change during a drive re-subscribes the platform stream once, with the new settings; fixes keep flowing', () async {
    final opened = <LocationSettings>[];
    StreamController<Position>? native;
    final hub = GeolocatorStreamHub(open: (s) {
      opened.add(s);
      native = StreamController<Position>();
      return native!.stream;
    });
    final tuning = DriveGpsTuning()..mode = DriveGpsMode.high;
    final src = GeolocatorLocationSource(tuning: tuning, hub: hub, platform: TargetPlatform.iOS);
    final got = <double>[];
    final sub = src.fixes.listen((f) => got.add(f.lat));
    await pumpEventQueue();
    expect(opened.map((s) => s.distanceFilter), [0]);
    native!.add(pos(1));
    await pumpEventQueue();
    tuning.mode = DriveGpsMode.parked;
    await pumpEventQueue();
    expect(opened.map((s) => s.distanceFilter), [0, 50]);
    expect(hub.starts, 2);
    expect(src.subscriptions, 2);
    native!.add(pos(2));
    await pumpEventQueue();
    tuning.mode = DriveGpsMode.parked; // no change: no restart
    await pumpEventQueue();
    expect(hub.starts, 2);
    tuning.mode = DriveGpsMode.high;
    await pumpEventQueue();
    expect(opened.map((s) => s.distanceFilter), [0, 50, 0]);
    expect(got, [1, 2]);
    await sub.cancel();
    await pumpEventQueue();
    expect(hub.activeKey, isNull);
    tuning.mode = DriveGpsMode.best; // nobody listening: nothing opens
    await pumpEventQueue();
    expect(hub.starts, 3);
  });

  test('one-shot fixes asked for at the same moment share ONE platform request (iOS dropped all but the last)', () async {
    final src = GeolocatorLocationSource(tuning: DriveGpsTuning(), platform: TargetPlatform.iOS)
      ..debugMayLocate = (() async => true);
    final answer = Completer<Position>();
    src.debugGetCurrentPosition = (_) => answer.future;
    final a = src.current(), b = src.current(), c = src.current();
    await pumpEventQueue();
    expect(src.oneShotRequests, 1);
    answer.complete(Position(
        longitude: -83.0,
        latitude: 40.0,
        timestamp: DateTime.now(),
        accuracy: 8,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0));
    final got = await Future.wait([a, b, c]);
    expect(got.map((f) => f?.lat), [40.0, 40.0, 40.0]);
    // Done: the next call is a new request.
    src.debugGetCurrentPosition = (_) async => Position(
        longitude: -83.0,
        latitude: 41.0,
        timestamp: DateTime.now(),
        accuracy: 8,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0);
    expect((await src.current())?.lat, 41.0);
    expect(src.oneShotRequests, 2);
  });

  test('no permission or services: no request at all, null at once', () async {
    final src = GeolocatorLocationSource(tuning: DriveGpsTuning(), platform: TargetPlatform.iOS)
      ..debugMayLocate = (() async => false)
      ..debugGetCurrentPosition = ((_) => Completer<Position>().future);
    expect(await src.current(), isNull);
    expect(src.oneShotRequests, 0);
  });

  test('Android one-shot carries a time limit, so a timed-out request is cancelled (the GPS does not stay on)', () {
    final src = GeolocatorLocationSource(tuning: DriveGpsTuning(), platform: TargetPlatform.android);
    expect((src.oneShotSettings() as AndroidSettings).timeLimit, GeolocatorLocationSource.oneShotTimeout);
  });

  test('iPhone: one location hold runs from the first listener to the last, through every change of settings', () async {
    // Dec 24 2026: parked with the screen off, the restarted stream was refused ("While Using") and the drive stood still.
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = <String>[];
    const channel = MethodChannel('app.meshsonar/drive_location');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final tuning = DriveGpsTuning()..mode = DriveGpsMode.high;
    final hub = GeolocatorStreamHub(open: (_) => StreamController<Position>().stream);
    final src = GeolocatorLocationSource(tuning: tuning, hub: hub, platform: TargetPlatform.iOS);
    final monitor = src.fixes.listen((_) {});
    final engine = src.fixes.listen((_) {});
    await pumpEventQueue();
    tuning.mode = DriveGpsMode.parked;
    await pumpEventQueue();
    tuning.mode = DriveGpsMode.high;
    await pumpEventQueue();
    expect(hub.starts, 3);
    await engine.cancel();
    expect(calls, ['hold']);
    await monitor.cancel();
    await pumpEventQueue();
    expect(calls, ['hold', 'release']);
  });

  test('Android: parked keeps the drive settings, and nothing restarts the stream while the app is behind', () async {
    final tuning = DriveGpsTuning()..mode = DriveGpsMode.best;
    final hub = GeolocatorStreamHub(open: (_) => StreamController<Position>().stream);
    var front = true;
    final src = GeolocatorLocationSource(tuning: tuning, hub: hub, platform: TargetPlatform.android)..debugInFront = () => front;
    final sub = src.fixes.listen((_) {});
    await pumpEventQueue();
    tuning.mode = DriveGpsMode.parked;
    await pumpEventQueue();
    expect(hub.starts, 1);
    front = false;
    tuning.mode = DriveGpsMode.high;
    await pumpEventQueue();
    expect(hub.starts, 1);
    front = true;
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(s);
    }
    await pumpEventQueue();
    expect(hub.starts, 2, reason: 'made up for once the app is in front');
    tuning.mode = DriveGpsMode.standard;
    await pumpEventQueue();
    expect(hub.starts, 3);
    await sub.cancel();
  });
}
