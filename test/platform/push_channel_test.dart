// A repeater alert that opens the closed app can reach Dart twice ("tap" and takeLaunchTap): its page opens once.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/platform/push_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
