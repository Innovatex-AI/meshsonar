// My repeaters alerts: a tapped alert opens its page once; on Android the calls to RepeaterAlerts.kt, and the manifest entries
// the check needs to run with the app closed.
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

  test('the same tap by both ways opens one page', () async {
    PushChannel.isSupported = () => true;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const ch = MethodChannel('app.meshsonar/push');
    final tap = {'key': 'ab' * 32, 'event': 'quiet'};
    m.setMockMethodCallHandler(ch, (c) async => c.method == 'takeLaunchTap' ? tap : null);
    addTearDown(() => m.setMockMethodCallHandler(ch, null));
    final got = <PushTap>[];
    final sub = PushChannel.instance.taps.listen(got.add);
    addTearDown(sub.cancel);
    await m.handlePlatformMessage(ch.name, const StandardMethodCodec().encodeMethodCall(MethodCall('tap', tap)), (_) {});
    await pumpEventQueue();
    expect(got.single.key, 'ab' * 32);
    expect(await PushChannel.instance.takeLaunchTap(), isNull);
    // Another repeater's alert is a new tap.
    await m.handlePlatformMessage(ch.name, const StandardMethodCodec().encodeMethodCall(MethodCall('tap', {'key': 'cd' * 32, 'event': 'back'})), (_) {});
    await pumpEventQueue();
    expect(got.last.key, 'cd' * 32);
  });
}
