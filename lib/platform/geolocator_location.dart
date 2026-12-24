// GPS for the real app, via the geolocator package. The drive stream's precision follows the battery mode (DriveGpsTuning:
// best / high / standard, coarse while parked); the ping-time one-shot fix is always precise. The app wraps
// this in FilteredLocationSource (lib/core/position_filter.dart) so parked jitter and poor fixes never reach a ping.
// Unknown values stay null (the plugin reports 0 or negative for "not available").
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:geolocator/geolocator.dart';

import '../core/drive_gps_tuning.dart';
import '../core/power_profile.dart';
import '../radio/radio_api.dart';
import 'drive_location_hold.dart';
import 'geolocator_stream_hub.dart';
import 'local_notifications.dart' show androidNotificationIcon;
import 'local_notifications_plugin.dart' show askAndroidNotificationsForDrive;

/// A remembered position is only good for a ping when it is this fresh: a fix from an hour ago is where the car WAS.
const Duration lastKnownMaxAge = Duration(seconds: 30);

/// A fix handed back by `current()` must have been taken this recently.
const Duration currentFixMaxAge = Duration(seconds: 15);

/// Whether a remembered fix taken at [at] may still stand in for a live one at [now].
bool lastKnownIsFresh(DateTime at, DateTime now, {Duration maxAge = lastKnownMaxAge}) {
  final age = now.difference(at);
  return age <= maxAge && age >= -maxAge;
}

class GeolocatorLocationSource implements LocationSource {
  /// Shown in the Android foreground-service notification so GPS keeps running with the screen off.
  final bool androidForegroundNotification;

  /// The drive GPS mode in force (battery plan §3); a change re-subscribes the platform stream with the new settings.
  final DriveGpsTuning tuning;
  final GeolocatorStreamHub hub;
  final TargetPlatform? _platform;

  GeolocatorLocationSource({
    this.androidForegroundNotification = true,
    DriveGpsTuning? tuning,
    GeolocatorStreamHub? hub,
    @visibleForTesting TargetPlatform? platform,
  })  : tuning = tuning ?? DriveGpsTuning.shared,
        hub = hub ?? GeolocatorStreamHub.shared,
        // ignore: prefer_initializing_formals
        _platform = platform;

  TargetPlatform get _target => _platform ?? defaultTargetPlatform;

  /// The stream settings for [mode]:
  ///  * best: navigation accuracy, every fix (today's behaviour, Max data);
  ///  * high: best accuracy, every fix (Balanced; no filter since 1.0.9, see drive_gps_tuning.dart);
  ///  * standard: kCLLocationAccuracyNearestTenMeters (~10 m), 15 m filter (Saver);
  ///  * parked: kCLLocationAccuracyHundredMeters, 50 m filter, until the phone moves 50 m.
  /// iOS auto-pause stays OFF in every mode, parked included: once iOS pauses a session it does not resume it from the
  /// background on its own, and a locked phone would then never see the car drive off.
  LocationSettings settingsFor(DriveGpsMode mode) {
    final (LocationAccuracy apple, LocationAccuracy android) = switch (mode) {
      DriveGpsMode.best => (LocationAccuracy.bestForNavigation, LocationAccuracy.best),
      DriveGpsMode.high => (LocationAccuracy.best, LocationAccuracy.best),
      DriveGpsMode.standard => (LocationAccuracy.high, LocationAccuracy.high),
      DriveGpsMode.parked => (LocationAccuracy.medium, LocationAccuracy.medium),
    };
    final filter = driveGpsFilterM(mode);
    if (kIsWeb) return LocationSettings(accuracy: android, distanceFilter: filter);
    switch (_target) {
      case TargetPlatform.android:
        return AndroidSettings(
          accuracy: android,
          forceLocationManager: true, // see androidUsesLocationManager
          distanceFilter: filter,
          intervalDuration: Duration(seconds: mode == DriveGpsMode.parked ? 10 : 1),
          foregroundNotificationConfig: androidForegroundNotification
              ? const ForegroundNotificationConfig(
                  notificationTitle: 'MeshSonar is recording a drive',
                  notificationText: 'Location is used to place each ping on the map.',
                  notificationChannelName: 'Drive recording',
                  notificationIcon: AndroidResource(name: androidNotificationIcon, defType: 'drawable'),
                  enableWakeLock: true,
                  setOngoing: true,
                )
              : null,
        );
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return AppleSettings(
          accuracy: apple,
          activityType: ActivityType.automotiveNavigation,
          distanceFilter: filter,
          pauseLocationUpdatesAutomatically: false,
          showBackgroundLocationIndicator: true,
          allowBackgroundLocationUpdates: _target == TargetPlatform.iOS,
        );
      default:
        return LocationSettings(accuracy: android, distanceFilter: filter);
    }
  }

  /// The one-shot fix at ping time always asks for a precise, fresh position (iOS answers it from a separate one-time
  /// location manager, so the stream's coarser settings never apply to it): navigation accuracy in Best, best otherwise.
  LocationSettings oneShotSettings() {
    final acc = tuning.mode == DriveGpsMode.best ? LocationAccuracy.bestForNavigation : LocationAccuracy.best;
    if (!kIsWeb && (_target == TargetPlatform.iOS || _target == TargetPlatform.macOS)) {
      return AppleSettings(
        accuracy: acc,
        activityType: ActivityType.automotiveNavigation,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: _target == TargetPlatform.iOS,
      );
    }
    // timeLimit: on a timeout the Android plugin cancels the request (a plain Future.timeout left the GPS request running).
    if (!kIsWeb && _target == TargetPlatform.android) {
      return AndroidSettings(accuracy: acc, forceLocationManager: true, timeLimit: oneShotTimeout);
    }
    return const LocationSettings(accuracy: LocationAccuracy.best);
  }

  /// Android: every AndroidSettings in the app sets forceLocationManager (Android's own GPS provider, not Google Play's
  /// fused provider). The fused provider checks Google's "Location Accuracy" setting on every request and, when it is
  /// off, opens Google's consent dialog; declining it just reopens it, so a drive could never start (seen on the API 36
  /// emulator, 2026-11-28). Raw GPS is what a drive wants anyway, and it also works on phones without Google services.
  static const androidUsesLocationManager = true;

  /// The mode the stream should run with now. Android never drops to the parked settings and changes nothing while the app is behind:
  /// a change stops the location service and starts it again, and Android refuses that start to an app that is not in front, so the
  /// drive would get no more positions. iPhone may change at any time (DriveLocationHold).
  DriveGpsMode _streamMode(DriveGpsMode? running) {
    final m = tuning.mode;
    if (_target != TargetPlatform.android) return m;
    if (running != null && !_inFront()) return running;
    return m == DriveGpsMode.parked ? running ?? driveGpsModeOf(PowerProfile.current.gps) : m;
  }

  bool _inFront() {
    final hook = debugInFront;
    if (hook != null) return hook();
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null || s == AppLifecycleState.resumed;
  }

  @visibleForTesting
  bool Function()? debugInFront;

  /// How many times this source (re)subscribed the platform stream; for tests and diagnostics.
  int subscriptions = 0;

  @override
  Stream<GeoFix> get fixes {
    late StreamController<GeoFix> out;
    StreamSubscription<Position>? sub;
    DriveGpsMode? on;
    AppLifecycleListener? front;
    void open() {
      final m = _streamMode(on);
      on = m;
      final old = sub;
      subscriptions++;
      // Listen to the new settings first, then drop the old ones: the hub restarts the platform stream exactly once.
      sub = hub
          .stream(HubProfile.drive, settingsFor(m), key: 'drive-${m.name}')
          .listen((p) => out.add(_toFix(p)), onError: out.addError);
      unawaited(old?.cancel());
    }

    void changed() {
      if (sub != null && _streamMode(on) != on) open();
    }

    out = StreamController<GeoFix>(
      onListen: () {
        unawaited(DriveLocationHold.take());
        tuning.addListener(changed);
        // Android: what changed while the app was behind is made up for the moment it is in front again.
        if (!kIsWeb && _target == TargetPlatform.android) front = AppLifecycleListener(onResume: changed);
        open();
      },
      onCancel: () async {
        tuning.removeListener(changed);
        front?.dispose();
        front = null;
        final s = sub;
        sub = null;
        unawaited(DriveLocationHold.release());
        await s?.cancel();
      },
    );
    return out.stream;
  }

  static double? _positive(double v) => (v.isNaN || v <= 0) ? null : v;
  static double? _nonNegative(double v) => (v.isNaN || v < 0) ? null : v;

  static GeoFix _toFix(Position p) => GeoFix(
        lat: p.latitude,
        lon: p.longitude,
        accuracyM: _positive(p.accuracy),
        // Speed 0 is a real reading when parked, but only trust it if the platform says it measured speed.
        speedMps: p.speedAccuracy > 0 ? _nonNegative(p.speed) : (p.speed > 0 ? p.speed : null),
        at: p.timestamp.toUtc(),
        // Altitude is only trusted with a positive vertical accuracy (0 = the platform did not measure it).
        altitudeM: p.altitudeAccuracy > 0 && p.altitude.isFinite ? p.altitude : null,
        altitudeAccuracyM: _positive(p.altitudeAccuracy),
        // Course is valid only while moving; iOS reports -1 when unknown.
        courseDeg: p.headingAccuracy > 0 && p.heading >= 0 && p.heading < 360 ? p.heading : null,
        courseAccuracyDeg: _positive(p.headingAccuracy),
        speedAccuracyMps: _positive(p.speedAccuracy),
      );

  /// How long a one-shot fix may take.
  static const Duration oneShotTimeout = Duration(seconds: 15);

  Future<GeoFix?>? _inflight;

  /// A fresh fix. Callers at the same moment share ONE platform request: geolocator_apple 2.3.15 keeps a single pending answer for
  /// getCurrentPosition, so a second call while one waits replaced it and the first caller's Future never completed (it sat out
  /// the full timeout, then fell back). Launch, MeshTrack, the planner and a ping could all ask at once.
  @override
  Future<GeoFix?> current() => _inflight ??= _current().whenComplete(() => _inflight = null);

  /// How many one-shot requests reached the platform; for tests and diagnostics.
  int oneShotRequests = 0;

  /// Test seams for the plugin calls of [current] (services + permission, the one-shot request).
  @visibleForTesting
  Future<bool> Function()? debugMayLocate;
  @visibleForTesting
  Future<Position> Function(LocationSettings settings)? debugGetCurrentPosition;

  Future<bool> _mayLocate() async {
    final hook = debugMayLocate;
    if (hook != null) return hook();
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    final perm = await Geolocator.checkPermission();
    return perm != LocationPermission.denied && perm != LocationPermission.deniedForever;
  }

  Future<GeoFix?> _current() async {
    try {
      if (!await _mayLocate()) return null;
      oneShotRequests++;
      final get = debugGetCurrentPosition ?? ((LocationSettings ls) => Geolocator.getCurrentPosition(locationSettings: ls));
      final p = await get(oneShotSettings()).timeout(oneShotTimeout);
      // iOS can answer with its cached position, minutes old, while the app is in the background: that is where the car
      // WAS. Treat it as no fix.
      if (!lastKnownIsFresh(p.timestamp, DateTime.now(), maxAge: currentFixMaxAge)) return null;
      return _toFix(p);
    } catch (_) {
      try {
        final last = await Geolocator.getLastKnownPosition();
        // Never a stale one: the ping would be placed where the car was long ago.
        return last == null || !lastKnownIsFresh(last.timestamp, DateTime.now()) ? null : _toFix(last);
      } catch (_) {
        return null;
      }
    }
  }

  @override
  Future<bool> ensurePermission() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return false;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      final ok = perm == LocationPermission.whileInUse || perm == LocationPermission.always;
      if (ok && androidForegroundNotification && _target == TargetPlatform.android) await askAndroidNotificationsForDrive();
      return ok;
    } catch (_) {
      return false;
    }
  }
}
