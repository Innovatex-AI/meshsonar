// GPS between drives, foreground only (lib/core/idle_region_watcher.dart): no foreground-service notification on Android (so
// nothing runs once the app is backgrounded), and on iOS a background stream only when "Always" is granted. Drives use
// GeolocatorLocationSource instead.
//
// Two streams:
//  * [fixes]: the idle watcher. It is also what keeps the map's "you are here" dot current between drives, so it asks for
//    ~100 m accuracy (Wi-Fi grade, very little GPS) with a 100 m filter. Until 1.0.14 it asked for 1 km accuracy, a 500 m filter
//    and iOS auto-pause. iOS pauses a stream it thinks is idle and never resumes it while the app stays in front, so the dot froze
//    (or sat up to a kilometre off) until the app went to the background and back. That was the "GPS hangs, then works" report
//    (Andy, Dec 13 2026). Auto-pause is now off; the stream is foreground-only anyway.
//  * [locate]: the map's location button. Precise, no filter, for the few seconds the app needs it (HubProfile.locate). It goes
//    through the hub stream, not Geolocator.getCurrentPosition: on iOS geolocator_apple 2.3.15 keeps one pending answer for every
//    getCurrentPosition call, so a second call while one waits silently drops the first (its Future never completes), and any
//    stream position that arrives meanwhile, cached ones included, is handed to the waiting call as "the current position".
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../core/idle_region_watcher.dart';
import '../radio/radio_api.dart';
import 'geolocator_stream_hub.dart';

class GeolocatorIdleLocationSource implements IdleLocationSource {
  final int distanceFilterM;
  final GeolocatorStreamHub hub;
  final TargetPlatform? _platform;

  GeolocatorIdleLocationSource({this.distanceFilterM = 100, GeolocatorStreamHub? hub, @visibleForTesting TargetPlatform? platform})
    : hub = hub ?? GeolocatorStreamHub.shared,
      // ignore: prefer_initializing_formals
      _platform = platform;

  TargetPlatform get _target => _platform ?? defaultTargetPlatform;

  @visibleForTesting
  LocationSettings settings(bool background) {
    if (kIsWeb) return LocationSettings(accuracy: LocationAccuracy.medium, distanceFilter: distanceFilterM);
    switch (_target) {
      case TargetPlatform.android:
        return AndroidSettings(
          forceLocationManager: true,
          accuracy: LocationAccuracy.medium,
          distanceFilter: distanceFilterM,
          intervalDuration: const Duration(seconds: 30),
        );
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return AppleSettings(
          accuracy: LocationAccuracy.medium,
          activityType: ActivityType.other,
          distanceFilter: distanceFilterM,
          // Off: once iOS pauses updates it does not resume them while the app stays in front (see the top of this file).
          pauseLocationUpdatesAutomatically: false,
          showBackgroundLocationIndicator: false,
          allowBackgroundLocationUpdates: background && _target == TargetPlatform.iOS,
        );
      default:
        return LocationSettings(accuracy: LocationAccuracy.medium, distanceFilter: distanceFilterM);
    }
  }

  /// The location button's settings: best accuracy, every fix, foreground only.
  @visibleForTesting
  LocationSettings locateSettings() {
    if (kIsWeb) return const LocationSettings(accuracy: LocationAccuracy.best);
    switch (_target) {
      case TargetPlatform.android:
        return AndroidSettings(forceLocationManager: true, accuracy: LocationAccuracy.best, intervalDuration: const Duration(seconds: 1));
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return AppleSettings(
          accuracy: LocationAccuracy.best,
          activityType: ActivityType.other,
          pauseLocationUpdatesAutomatically: false,
          showBackgroundLocationIndicator: false,
          allowBackgroundLocationUpdates: false,
        );
      default:
        return const LocationSettings(accuracy: LocationAccuracy.best);
    }
  }

  static GeoFix _fix(Position p) => GeoFix(
    lat: p.latitude,
    lon: p.longitude,
    accuracyM: (p.accuracy.isNaN || p.accuracy <= 0) ? null : p.accuracy,
    at: p.timestamp.toUtc(),
  );

  @override
  Stream<GeoFix> fixes({required bool background}) =>
      hub.stream(HubProfile.idle, settings(background), key: background ? 'idle-bg' : 'idle-fg').map(_fix);

  @override
  Stream<GeoFix> locate() => hub.stream(HubProfile.locate, locateSettings(), key: 'locate').map(_fix);

  @override
  Future<bool> hasAlways() async {
    try {
      return await Geolocator.checkPermission() == LocationPermission.always;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> permitted() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return false;
      final p = await Geolocator.checkPermission();
      return p == LocationPermission.whileInUse || p == LocationPermission.always;
    } catch (_) {
      return false;
    }
  }
}
