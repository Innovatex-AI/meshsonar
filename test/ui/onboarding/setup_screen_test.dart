// First-use setup (Dec 14 2026): filled in from the radio, one tap to finish; it sets the radio name, the region preset when
// asked, and the callsign and public name through driver-settings, so new installs stop being "Driver 105".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/radio/tools/radio_tools.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart' show AppToastHost, dismissAppToast;
import 'package:meshsonar/ui/onboarding/setup_screen.dart';
import 'package:meshsonar/ui/onboarding/ui_prefs.dart';
import 'package:meshsonar/ui/tools/tools_host.dart';

import '../../support/device_radio_fake.dart';
import '../../support/tools_rig.dart';
import '../../support/tools_ui_rig.dart';
import '../fakes.dart';

Future<void> wait(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  }
  await tester.pump(const Duration(milliseconds: 300));
}

Future<(Harness, DeviceRadioFake, FakeToolsHost)> open(WidgetTester tester, {String radioName = 'Andy - KE4BFI', bool radio = true, int freqKhz = 910525}) async {
  addTearDown(dismissAppToast);
  final h = Harness();
  h.settings.autoKeyOn = true;
  h.client.honourSignupKey = true;
  h.client.requestResult = const KeyRequestResult(driverId: 'd1', key: 'x', status: DriverKeyStatus.approved, display: 'Driver 105');
  final dev = DeviceRadioFake()
    ..name = radioName
    ..freqKhz = freqKhz;
  final host = FakeToolsHost()..toolsValue = radio ? RadioTools(dev, testArbiter()) : null;
  addTearDown(host.dispose);
  await h.state.init();
  tester.view.physicalSize = const Size(390 * 3, 1800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
    state: h.state,
    child: MaterialApp(
      theme: meshSonarTheme(Brightness.dark),
      home: AppToastHost(child: ToolsHostScope(host: host, child: const SetupScreen())),
    ),
  ));
  await wait(tester);
  return (h, dev, host);
}

String fieldText(WidgetTester tester, String key) => tester.widget<TextField>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField))).controller!.text;

void main() {
  testWidgets('filled in from the radio: radio name, callsign found in it, the name on the map, account ready', (tester) async {
    await open(tester);
    expect(fieldText(tester, 'setup-radio-name'), 'Andy - KE4BFI');
    expect(fieldText(tester, 'setup-callsign'), 'KE4BFI');
    expect(fieldText(tester, 'setup-display'), 'Andy - KE4BFI');
    expect(find.textContaining('matches the Columbus preset'), findsOneWidget);
    expect(find.byKey(const Key('setup-preset')), findsNothing, reason: 'already on the preset: nothing to switch');
    expect(find.text('Ready'), findsOneWidget, reason: 'the account was made automatically');
  });

  testWidgets('Done saves the callsign and public name to the account and changes the radio name only if edited', (tester) async {
    final (h, dev, _) = await open(tester);
    await tester.enterText(find.byKey(const Key('setup-radio-name')), 'Andy truck');
    await tester.tap(find.byKey(const Key('setup-done')));
    await wait(tester);
    await tester.pump(const Duration(seconds: 3)); // the "You're set up" toast closes
    expect(dev.name, 'Andy truck');
    expect(h.state.driverSettings.callsign, 'KE4BFI');
    expect(h.state.driverSettings.display, 'Andy - KE4BFI');
    expect(uiPrefsFor(h.state).setupSeen, isTrue);
  });

  testWidgets('a radio off the region preset: one switch moves it, and only when switched on', (tester) async {
    final (_, dev, _) = await open(tester, freqKhz: 915000);
    expect(find.byKey(const Key('setup-preset')), findsOneWidget);
    expect(find.textContaining('Most radios in Columbus use'), findsOneWidget);
    await tester.tap(find.byKey(const Key('setup-preset')));
    await tester.pump();
    expect(find.textContaining('Radios on other settings will no longer hear it'), findsOneWidget);
    await tester.tap(find.byKey(const Key('setup-done')));
    await wait(tester);
    await tester.pump(const Duration(seconds: 3)); // the "You're set up" toast closes
    expect(dev.freqKhz, 910525);
  });

  testWidgets('a placeholder radio name gives no callsign and no public name; a bad callsign is refused', (tester) async {
    final (h, _, _) = await open(tester, radioName: 'MeshCore-1A2B3C');
    expect(fieldText(tester, 'setup-callsign'), '');
    expect(fieldText(tester, 'setup-display'), '');
    await tester.enterText(find.byKey(const Key('setup-callsign')), 'no!');
    await tester.tap(find.byKey(const Key('setup-done')));
    await wait(tester);
    await tester.pump(const Duration(seconds: 3)); // the "You're set up" toast closes
    expect(find.text('Letters, digits, / or - (3 to 20 characters).'), findsOneWidget);
    expect(h.state.driverSettings.callsign, isNull);
  });

  testWidgets('no radio yet: a Connect row, and the callsign can still be set', (tester) async {
    final (h, _, host) = await open(tester, radio: false);
    expect(find.byKey(const Key('setup-connect')), findsOneWidget);
    await tester.tap(find.byKey(const Key('setup-connect')));
    expect(host.connectOpened, 1);
    await tester.enterText(find.byKey(const Key('setup-callsign')), 'ke4bfi');
    await tester.tap(find.byKey(const Key('setup-done')));
    await wait(tester);
    await tester.pump(const Duration(seconds: 3)); // the "You're set up" toast closes
    expect(h.state.driverSettings.callsign, 'KE4BFI');
  });

  testWidgets('an email links the phone for the website: driver-email with this key; a bad one is refused', (tester) async {
    final (h, _, _) = await open(tester);
    await tester.enterText(find.byKey(const Key('setup-email')), 'nope');
    await tester.tap(find.byKey(const Key('setup-done')));
    await wait(tester);
    expect(find.text('That email doesn\'t look right.'), findsOneWidget);
    expect(h.client.linkedEmails, isEmpty);
    await tester.enterText(find.byKey(const Key('setup-email')), 'pat@example.com');
    await tester.tap(find.byKey(const Key('setup-done')));
    await wait(tester);
    await tester.pump(const Duration(seconds: 7));
    expect(h.client.linkedEmails, ['pat@example.com']);
  });

  testWidgets('the text fields start where the row titles start (Radio name, Callsign, Name on the map, Email vs Antenna)', (tester) async {
    await open(tester);
    final rowLeft = tester.getTopLeft(find.descendant(of: find.byKey(const Key('setup-antenna')), matching: find.text('Antenna'))).dx;
    for (final k in ['setup-radio-name', 'setup-callsign', 'setup-display', 'setup-email']) {
      final textLeft = tester.getTopLeft(find.descendant(of: find.byKey(Key(k)), matching: find.byType(EditableText))).dx;
      expect(textLeft, moreOrLessEquals(rowLeft, epsilon: 0.5), reason: k);
    }
  });
}
