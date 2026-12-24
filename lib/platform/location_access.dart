// Location permission for the launch/Region notes (lib/core/startup_location.dart), via geolocator. [check] never
// prompts; [request] shows the system question and is only called after the person taps "Allow location" (the same
// question Start drive asks through LocationSource.ensurePermission).
//
// geolocator reports iOS "not determined" and "restricted" both as `denied`, and iOS "denied" as `deniedForever`. iOS can
// drop an answer it had (after "Allow Once", and on a tester's phone around an app update, build 138): the state is then
// "not determined" again, Settings has no Location row, and only asking again helps. So `denied` on iOS always means "ask";
// it means "restricted" only after a question asked in this run came back `denied` without iOS showing anything. A flag file
// records that MeshSonar asked through this probe: on Android `denied` after that means refused once, and on iOS that the
// answer was dropped ([askIfDropped]).
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';

import '../core/startup_location.dart';

class GeolocatorLocationAccess implements LocationAccessProbe {
  /// iOS answered a question of this run with "no decision": it is blocked (Screen Time or a device policy).
  bool _blocked = false;
  bool _reasked = false;

  bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<File?> _askedFile() async {
    try {
      final d = await getApplicationSupportDirectory();
      return File('${d.path}${Platform.pathSeparator}location_asked');
    } catch (_) {
      return null;
    }
  }

  Future<bool> _asked() async {
    final f = await _askedFile();
    return f != null && await f.exists();
  }

  @override
  Future<LocationAccess> check() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.servicesOff;
      switch (await Geolocator.checkPermission()) {
        case LocationPermission.deniedForever:
          return LocationAccess.deniedForever;
        case LocationPermission.denied:
          if (_ios) return _blocked ? LocationAccess.restricted : LocationAccess.notAsked;
          return await _asked() ? LocationAccess.denied : LocationAccess.notAsked;
        case LocationPermission.whileInUse:
        case LocationPermission.always:
          try {
            if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced) return LocationAccess.approximate;
          } catch (_) {}
          return LocationAccess.granted;
        case LocationPermission.unableToDetermine:
          return LocationAccess.unknown;
      }
    } catch (_) {
      return LocationAccess.unknown;
    }
  }

  @override
  Future<LocationAccess> request() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.servicesOff;
      final f = await _askedFile();
      try {
        await f?.writeAsString('1');
      } catch (_) {}
      if (await Geolocator.checkPermission() == LocationPermission.denied) {
        _blocked = await Geolocator.requestPermission() == LocationPermission.denied && _ios;
      }
    } catch (_) {}
    return check();
  }

  @override
  Future<LocationAccess?> askIfDropped() async {
    if (!_ios || _blocked || _reasked) return null;
    try {
      // iOS shows no question to an app in the background, and the plugin would then wait for its answer forever.
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return null;
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      if (await Geolocator.checkPermission() != LocationPermission.denied || !await _asked()) return null;
    } catch (_) {
      return null;
    }
    if (_reasked) return null; // a second call while this one was reading
    _reasked = true;
    return request();
  }

  @override
  Future<bool> openAppSettings() async {
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openLocationSettings() async {
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }
}
