// Is this phone a test device? Sent once with the sign-up (driver-request `test`) so the server keeps simulators, emulators,
// Google's test lab devices (Play's pre-launch checks) and development builds out of the install counts (site migration 0236,
// Andy 12-23). Only the reason leaves the phone, and only on a test device; a real phone sends nothing new. Never the model,
// the OS or any identifier.
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';

import '../app/build_flags.dart' show isDevelopmentBuild;

/// The reasons the server accepts. Same strings as the site's TEST_REASONS (minus "admin", which only a super admin sets).
abstract final class TestDeviceReason {
  static const simulator = 'simulator';
  static const testLab = 'test-lab';
  static const devBuild = 'dev-build';
}

const MethodChannel _channel = MethodChannel('app.meshsonar/test-device');

/// null on a real phone with a store build. Any failure, or no answer within [_limit], reads as a real phone: a
/// sign-up is never held up by this check.
Future<String?> platformTestDeviceReason({bool devBuild = isDevelopmentBuild, DeviceInfoPlugin? plugin}) async {
  if (devBuild) return TestDeviceReason.devBuild;
  try {
    return await _askPlatform(plugin).timeout(_limit);
  } catch (_) {
    return null;
  }
}

/// A real phone answers in milliseconds. A busy emulator needed more than 3 seconds on its first start.
const Duration _limit = Duration(seconds: 10);

Future<String?> _askPlatform(DeviceInfoPlugin? plugin) async {
  final info = plugin ?? DeviceInfoPlugin();
  if (Platform.isIOS) {
    if (!(await info.iosInfo).isPhysicalDevice) return TestDeviceReason.simulator;
  } else if (Platform.isAndroid) {
    // Firebase Test Lab (which Play's pre-launch report uses) sets this system setting on its devices; Google documents it.
    if (await _channel.invokeMethod<bool>('isTestLab') == true) return TestDeviceReason.testLab;
    if (!(await info.androidInfo).isPhysicalDevice) return TestDeviceReason.simulator;
  }
  return null;
}
