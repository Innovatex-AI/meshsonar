import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data' show Uint8List;

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/core/map_prefs.dart';
import 'package:meshsonar/core/time_format.dart';
import 'package:meshsonar/ui/drive/drive_clock.dart';

/// Tests run as a metric (en_GB) phone unless they say otherwise, so Auto units never depend on the host's region.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  AppState.localeNameProvider = () => 'en_GB';
  // Every test starts with the app in front (the drive UI clocks and the wakelock follow the lifecycle, build 70).
  setUp(UiForeground.debugReset);
  // The shared map prefs are a process-wide singleton: no layer choice leaks from one test into the next.
  setUp(() => MapPrefs.shared.setLayerPrefs(kDriveLayerPage, LayerPrefs.empty));
  // Build 77: the app-wide Time zone setting and 12/24-hour choice never leak between tests.
  setUp(() {
    activeTimeZone = TimeZonePreference.phone;
    use24HourClock = false;
  });
  // Goldens differ by text anti-aliasing between macOS (where goldens/*.png were made) and Linux (0.1-3 % of pixels):
  // each host compares against its own set, goldens/linux/*.png on Linux. Both sets are exact.
  final cmp = goldenFileComparator;
  if (Platform.isLinux && cmp is LocalFileComparator) goldenFileComparator = _LinuxGoldens(cmp.basedir);
  await testMain();
}

class _LinuxGoldens extends LocalFileComparator {
  _LinuxGoldens(Uri basedir) : super(basedir.resolve('_.dart'));

  static Uri _linux(Uri golden) {
    final parts = golden.pathSegments.toList();
    return Uri(pathSegments: [...parts.take(parts.length - 1), 'linux', parts.last]);
  }

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) => super.compare(imageBytes, _linux(golden));

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) => super.update(_linux(golden), imageBytes);
}
