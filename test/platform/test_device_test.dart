// lib/platform/test_device.dart: a development build is always a test device; off a phone (the test VM) nothing is reported.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/platform/test_device.dart';

void main() {
  test('a development build reports dev-build without asking the platform', () async {
    expect(await platformTestDeviceReason(devBuild: true), TestDeviceReason.devBuild);
  });
  test('a release build off iOS and Android reports nothing (a real install)', () async {
    expect(await platformTestDeviceReason(devBuild: false), isNull);
  });
}
