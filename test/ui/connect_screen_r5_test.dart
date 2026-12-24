// Build 77 (redesign round 5 R2, R3): the Connect screen's Bluetooth-off and failed-connect advice.
import 'dart:async';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/connect_screen.dart';

import 'fakes.dart';

Future<Harness> _open(WidgetTester tester, void Function(Harness h) setUp) async {
  useTallScreen(tester);
  final h = Harness();
  setUp(h);
  await h.state.init();
  await tester.pumpWidget(AppScope(state: h.state, child: const MaterialApp(home: ConnectScreen())));
  await tester.pumpAndSettle();
  return h;
}

void main() {
  testWidgets('Bluetooth off: says where to turn it on, no "Open Settings", one Scan again, and scans again on return', (tester) async {
    final h = await _open(tester, (h) => h.bt.scanError = Exception('Bluetooth adapter is off'));
    expect(find.textContaining('Turn it on in Control Center'), findsNothing, reason: 'the test platform is Android');
    expect(find.textContaining('Bluetooth is off. Turn it on in Quick Settings'), findsOneWidget);
    expect(find.byKey(const Key('open-app-settings')), findsNothing, reason: 'the app\'s own settings page cannot turn Bluetooth on');
    expect(find.text('Scan again'), findsOneWidget, reason: 'one Scan again, in the Nearby radios header');
    expect(find.byKey(const Key('scan-retry')), findsNothing);

    // Back from Control Center with Bluetooth on: the scan runs by itself.
    h.bt.scanError = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('Bluetooth is off'), findsNothing);
    expect(find.byKey(ValueKey('device-${h.bt.devices.first.id}')), findsOneWidget);
  });

  testWidgets('Bluetooth off on iPhone: Control Center', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await _open(tester, (h) => h.bt.scanError = Exception('Bluetooth is powered off'));
    expect(find.textContaining('Bluetooth is off. Turn it on in Control Center.'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('permission refused: Open Settings stays (it is the right place), still one Scan again', (tester) async {
    await _open(tester, (h) => h.bt.scanError = Exception('Bluetooth permission denied'));
    expect(find.byKey(const Key('open-app-settings')), findsOneWidget);
    expect(find.text('Scan again'), findsOneWidget);
  });

  testWidgets('a radio that does not answer: the usual cause, then the wrong-PIN / old-pairing fix', (tester) async {
    final h = await _open(tester, (h) => h.bt.connectError = Exception('GATT 133'));
    await tester.tap(find.byKey(ValueKey('device-${h.bt.devices.first.id}')));
    await tester.pumpAndSettle();
    expect(h.state.connected, isFalse);
    expect(find.byKey(const Key('connect-error-tip')), findsOneWidget);
    expect(find.text(connectFailedTip), findsOneWidget);
    expect(find.byKey(const Key('connect-error-pairing')), findsOneWidget);
    expect(find.text(connectPairingTipAndroid), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const Key('connect-error-pairing'))).dy,
        greaterThan(tester.getTopLeft(find.byKey(const Key('connect-error-tip'))).dy));
    expect(connectPairingTip, 'Wrong PIN or paired before? iPhone Settings › Bluetooth > (i) › Forget This Device, then try again.');
  });

  testWidgets('a failed pairing gives only the pairing fix; Wi-Fi and Bluetooth off give neither tip', (tester) async {
    final h = await _open(tester, (h) => h.bt.connectError = Exception('Encryption is insufficient'));
    await tester.tap(find.byKey(ValueKey('device-${h.bt.devices.first.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('connect-error-tip')), findsNothing);
    expect(find.byKey(const Key('connect-error-pairing')), findsOneWidget);
    h.bt.connectError = StateError('Bluetooth is off');
    await tester.tap(find.byKey(ValueKey('device-${h.bt.devices.first.id}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bluetooth is off.'), findsOneWidget);
    expect(find.byKey(const Key('connect-error-pairing')), findsNothing);
  });

  testWidgets('Location off on Android is not called Bluetooth off', (tester) async {
    await _open(tester, (h) => h.bt.scanError = StateError('Location services are off (Android needs them to scan for Bluetooth devices)'));
    expect(find.textContaining('Location is off.'), findsOneWidget);
    expect(find.textContaining('Bluetooth is off'), findsNothing);
  });

  testWidgets('auto-connect trying an absent radio does not lock the list: a tap on another radio wins', (tester) async {
    final h = await _open(tester, (_) {});
    final gate = h.bt.connectGate = Completer<void>();
    unawaited(h.state.connect(const RadioDevice(id: 'gone', name: 'Gone'), RadioKind.bluetooth)); // as auto-connect does
    await tester.pump();
    expect(h.state.connecting, isTrue);
    h.bt.connectGate = null;
    await tester.tap(find.byKey(ValueKey('device-${h.bt.devices.first.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.state.connected, isTrue);
    expect(h.state.device?.id, h.bt.devices.first.id);
    gate.complete(); // the absent radio answers after all: too late
    await tester.pump();
    await tester.pump();
    expect(h.state.connected, isTrue);
    expect(h.state.device?.id, h.bt.devices.first.id);
  });
}
