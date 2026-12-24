// The real permission probe over a fake geolocator platform: what each iOS and Android state means, and that an answer iOS
// dropped (build 138, a tester's phone) is asked for again instead of being read as "blocked".
// ignore_for_file: depend_on_referenced_packages (the platform interfaces are only faked here)
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:meshsonar/core/startup_location.dart';
import 'package:meshsonar/platform/location_access.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _Geo extends GeolocatorPlatform with MockPlatformInterfaceMixin {
  LocationPermission now, answer;
  int asked = 0;
  _Geo(this.now, this.answer);
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => now;
  @override
  Future<LocationPermission> requestPermission() async {
    asked++;
    return now = answer;
  }

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async => LocationAccuracyStatus.precise;
}

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final String dir;
  _Paths(this.dir);
  @override
  Future<String?> getApplicationSupportPath() async => dir;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('loc');
    PathProviderPlatform.instance = _Paths(dir.path);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    dir.deleteSync(recursive: true);
  });

  _Geo phone(TargetPlatform p, LocationPermission now, LocationPermission answer, {required bool askedBefore}) {
    debugDefaultTargetPlatformOverride = p;
    if (askedBefore) File('${dir.path}/location_asked').writeAsStringSync('1');
    final g = _Geo(now, answer);
    GeolocatorPlatform.instance = g;
    return g;
  }

  test('iPhone that asked once and has no answer any more: it can be asked, and is asked once by itself', () async {
    final g = phone(TargetPlatform.iOS, LocationPermission.denied, LocationPermission.whileInUse, askedBefore: true);
    final p = GeolocatorLocationAccess();
    expect(await p.check(), LocationAccess.notAsked);
    expect(await p.askIfDropped(), LocationAccess.granted);
    expect(g.asked, 1);
    expect(await p.askIfDropped(), isNull);
  });

  test('new iPhone install: never asked by itself, a tap asks', () async {
    final g = phone(TargetPlatform.iOS, LocationPermission.denied, LocationPermission.whileInUse, askedBefore: false);
    final p = GeolocatorLocationAccess();
    expect(await p.check(), LocationAccess.notAsked);
    expect(await p.askIfDropped(), isNull);
    expect(g.asked, 0);
    expect(await p.request(), LocationAccess.granted);
  });

  test('nothing is asked while the app is behind', () async {
    final g = phone(TargetPlatform.iOS, LocationPermission.denied, LocationPermission.whileInUse, askedBefore: true);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final p = GeolocatorLocationAccess();
    expect(await p.askIfDropped(), isNull);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(await p.askIfDropped(), LocationAccess.granted);
    expect(g.asked, 1);
  });

  test('iPhone that is really blocked: known only after asking; "Don\'t Allow" goes to Settings', () async {
    phone(TargetPlatform.iOS, LocationPermission.denied, LocationPermission.denied, askedBefore: true);
    final p = GeolocatorLocationAccess();
    expect(await p.request(), LocationAccess.restricted);
    expect(await p.check(), LocationAccess.restricted);
    phone(TargetPlatform.iOS, LocationPermission.denied, LocationPermission.deniedForever, askedBefore: true);
    expect(await GeolocatorLocationAccess().request(), LocationAccess.deniedForever);
  });

  test('Android: refused once can be asked again, and is never asked by itself', () async {
    final g = phone(TargetPlatform.android, LocationPermission.denied, LocationPermission.whileInUse, askedBefore: true);
    final p = GeolocatorLocationAccess();
    expect(await p.check(), LocationAccess.denied);
    expect(await p.askIfDropped(), isNull);
    expect(g.asked, 0);
    expect(await p.request(), LocationAccess.granted);
  });
}
