// My repeaters alerts on Android: the calls to RepeaterAlerts.kt, and the manifest entries the check needs to run with the app closed.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/platform/push_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.meshsonar/push');
  final calls = <MethodCall>[];
  final fetching = PushChannel.isFetching;
  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return null;
    });
  });
  tearDown(() {
    PushChannel.isFetching = fetching;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('watch starts with the address, null stops; an iPhone is left alone', () async {
    PushChannel.isFetching = () => false;
    await PushChannel.instance.watch(Uri.parse('https://meshsonar.com/x'));
    expect(calls, isEmpty);
    PushChannel.isFetching = () => true;
    await PushChannel.instance.watch(Uri.parse('https://meshsonar.com/x'));
    await PushChannel.instance.watch(null);
    expect(calls.map((c) => c.method), ['watch', 'unwatch']);
    expect(calls.first.arguments, {'url': 'https://meshsonar.com/x'});
  });

  test('the manifest has the check and lets it go on after a restart', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:name=".RepeaterAlertsJob"'));
    expect(manifest, contains('android.permission.BIND_JOB_SERVICE'));
    expect(manifest, contains('android.permission.RECEIVE_BOOT_COMPLETED'));
    final kotlin = File('android/app/src/main/kotlin/com/meshsonar/app/RepeaterAlerts.kt').readAsStringSync();
    for (final m in ['register', 'status', 'takeLaunchTap', 'watch', 'unwatch']) {
      expect(kotlin, contains('"$m" ->'));
    }
  });
}
