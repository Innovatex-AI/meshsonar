// Android's battery optimization notice: a line above the tab bar and a card on the Connect screen, closed for good, gone
// once the limit is lifted, never on iPhone. Also what the connection service says when the link drops or comes back.
import 'dart:io';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alert_prefs.dart';
import 'package:meshsonar/alerts/alerts_runtime.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/platform/background_limits.dart';
import 'package:meshsonar/platform/background_link_service.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/ui/alerts/background_limit_notice.dart';
import 'package:meshsonar/ui/connect_screen.dart';
import 'package:meshsonar/ui/app.dart';

import 'fakes.dart';

void main() {
  const channel = MethodChannel('app.meshsonar/alerts');
  const truck = RadioDevice(id: 'aa:bb', name: 'MeshCore-Truck');

  (AlertsRuntime, List<String>, void Function(String)) rig(WidgetTester tester, String limit) {
    var now = limit;
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c.method);
      return switch (c.method) { 'backgroundLimit' => now, 'openBatterySettings' => true, _ => null };
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    final rt = AlertsRuntime.inert();
    final old = AlertsHost.runtime.value;
    AlertsHost.runtime.value = rt;
    addTearDown(() => AlertsHost.runtime.value = old);
    return (rt, calls, (v) => now = v);
  }

  testWidgets('Android: the strip explains, opens the settings page and goes away once lifted', (tester) async {
    final (rt, calls, setLimit) = rig(tester, 'app');
    final h = Harness();
    await h.pumpApp(tester, lastTab: 'chat');
    await settleLive(tester);
    await rt.limits.refresh();
    await settleLive(tester);
    expect(find.byKey(const Key('background-limit-strip')), findsNothing, reason: 'no radio connected');
    await h.state.connect(truck, RadioKind.bluetooth);
    await settleLive(tester);
    expect(find.byKey(const Key('background-limit-strip')), findsOneWidget);
    await tester.tap(find.byKey(const Key('background-limit-fix')));
    await settleLive(tester);
    expect(find.textContaining('Tap Battery, then Unrestricted.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('background-limit-open')));
    await settleLive(tester);
    expect(calls, contains('openBatterySettings'));
    setLimit('exempt');
    await rt.limits.refresh();
    await settleLive(tester);
    expect(find.byKey(const Key('background-limit-strip')), findsNothing);
  });

  testWidgets('Android: the Connect screen card, closed for good', (tester) async {
    final (rt, _, _) = rig(tester, 'list');
    useTallScreen(tester);
    final h = Harness();
    await h.state.init();
    await h.state.connect(truck, RadioKind.bluetooth);
    await rt.limits.refresh();
    await tester.pumpWidget(AppScope(state: h.state, child: const MaterialApp(home: ConnectScreen())));
    await tester.pumpAndSettle();
    expect(find.text(backgroundLimitText(BackgroundLimitPage.list)), findsOneWidget);
    await tester.tap(find.byKey(const Key('background-limit-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('background-limit-card')), findsNothing);
    expect(rt.prefs.limitNoticeClosed, isTrue);
  });

  for (final tab in ['chat', 'map']) {
    testWidgets('a tablet with a taskbar: the notice and its buttons stand above it, $tab tab (real Android tablet, 12-26)', (tester) async {
      tester.view.devicePixelRatio = 1.5;
      tester.view.physicalSize = const Size(2112, 1320);
      tester.view.padding = const FakeViewPadding(top: 36, bottom: 72);
      tester.view.viewPadding = const FakeViewPadding(top: 36, bottom: 72);
      addTearDown(tester.view.reset);
      final (rt, _, _) = rig(tester, 'app');
      final h = Harness();
      await h.pumpApp(tester, lastTab: tab);
      await settleLive(tester);
      await h.state.connect(truck, RadioKind.bluetooth);
      await rt.limits.refresh();
      await settleLive(tester);
      expect(find.byKey(const Key('shell-rail')), findsOneWidget);
      const screen = 1320 / 1.5, taskbar = 72 / 1.5;
      expect(tester.getRect(find.byKey(const Key('background-limit-strip'))).bottom, closeTo(screen - taskbar, .5));
      await rt.prefs.closeLimitNotice();
      await settleLive(tester);
      expect(find.byKey(const Key('background-limit-strip')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  test('the dismissal is saved', () async {
    final dir = await Directory.systemTemp.createTemp('limit');
    final f = File('${dir.path}/a.json');
    await AlertPrefs(f, false).closeLimitNotice();
    final p = AlertPrefs(f, false);
    await p.load();
    expect(p.limitNoticeClosed, isTrue);
    await dir.delete(recursive: true);
  });

  testWidgets('never on iPhone', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final (rt, calls, _) = rig(tester, 'app');
    await rt.limits.refresh();
    expect(rt.limits.limited, isFalse);
    expect(calls, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  test('the connection notification says what is true', () {
    expect(backgroundLinkText('Truck', connected: true), 'Connected to Truck');
    expect(backgroundLinkText('Truck', connected: false), 'Looking for Truck');
  });
}
