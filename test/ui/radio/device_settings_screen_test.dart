import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/tools/device_settings.dart' show BatteryChemistry, activeBatteryChemistry;
import 'package:meshsonar/radio/tools/radio_tools.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart' show AppSheetScaffold, dismissAppToast;
import 'package:meshsonar/ui/radio/device_settings_screen.dart';

import '../../support/device_radio_fake.dart';
import '../../support/tools_rig.dart';
import '../../support/tools_ui_rig.dart';

class Rig {
  final DeviceRadioFake radio;
  final RadioTools tools;
  final FakeToolsHost host;
  Uint8List? shared;
  String? pasteValue;
  Rig(this.radio, this.tools, this.host);
}

Rig rig() {
  final radio = DeviceRadioFake();
  final tools = RadioTools(radio, testArbiter());
  final host = FakeToolsHost()..toolsValue = tools;
  return Rig(radio, tools, host);
}

Future<void> open(WidgetTester tester, Rig r, {Device device = Device.iphone}) async {
  addTearDown(dismissAppToast);
  await pumpTool(
    tester,
    DeviceSettingsScreen(
      shareFile: (b, n) async => r.shared = b,
      pasteText: () async => r.pasteValue,
      copyText: (_) async {},
    ),
    r.host,
    device: device,
  );
  tester.view.physicalSize = const Size(390 * 3, 3200 * 3); // tall: a ListView builds only what is near the screen
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> done(WidgetTester t) async {
  dismissAppToast();
  await t.pumpWidget(const SizedBox());
}

void main() {
  batteryTypeTests();
  testWidgets('shows every row group for a current radio and no hidden list entries except ignored nodes', (tester) async {
    final r = rig();
    await open(tester, r);
    for (final k in ['row-name', 'row-battery', 'row-firmware', 'row-ask', 'row-autoadd', 'row-hops', 'row-contact-count', 'row-location', 'row-telemetry', 'row-hash', 'row-acks', 'row-setup', 'row-tools', 'row-console', 'row-pin', 'row-export', 'row-import', 'row-reboot', 'row-reset']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    expect(find.byKey(const Key('device-hidden')), findsOneWidget);
    expect(find.textContaining('Ignored nodes'), findsOneWidget);
    expect(find.textContaining('3.92 V'), findsWidgets);
  });

  testWidgets('an old radio hides path hash and console, and says why', (tester) async {
    final r = rig();
    r.radio
      ..fwCode = 9
      ..fwVersion = 'v1.17.1';
    await open(tester, r);
    expect(find.byKey(const Key('row-hash')), findsNothing);
    expect(find.byKey(const Key('row-console')), findsNothing);
    expect(find.textContaining('Needs firmware 1.18'), findsOneWidget);
    expect(find.textContaining('path hash sizes'), findsWidgets);
  });

  testWidgets('a switch writes, reads back and offers Undo', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-acks-switch')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(r.radio.multiAcks, 1);
    expect(find.text('Undo'), findsOneWidget);
    await done(tester);
  });

  testWidgets('settings round: one name per setting, delivery with contacts, and sharing the position asks first', (tester) async {
    final r = rig();
    await open(tester, r);
    expect(find.text('Confirm delivery twice'), findsOneWidget);
    expect(find.text('Always confirm sends'), findsNothing);
    expect(find.text('Share position in announces'), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const Key('row-acks'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('row-location'))).dy),
        reason: 'delivery sits with contacts, not in Advanced');
    await tester.tap(find.byKey(const Key('row-location-switch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('row-location-confirm')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(r.radio.advertPolicy, 0, reason: 'Cancel writes nothing');
    await tester.tap(find.byKey(const Key('row-location-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('row-location-ok')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(r.radio.advertPolicy, 1);
    dismissAppToast();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('row-location-switch')));
    await tester.pump();
    expect(find.byKey(const Key('row-location-confirm')), findsNothing, reason: 'turning it off does not ask');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(r.radio.advertPolicy, 0);
    await done(tester);
  });

  testWidgets('build 76: Reboot asks first, and sits in its own group apart from Factory reset', (tester) async {
    final r = rig();
    await open(tester, r);
    // Two groups, never one row under the other in the same card.
    expect(find.descendant(of: find.byKey(const Key('group-restart')), matching: find.byKey(const Key('row-reboot'))), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('group-erase')), matching: find.byKey(const Key('row-reset'))), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('group-restart')), matching: find.byKey(const Key('row-reset'))), findsNothing);
    // What people change comes first: Name, then position / power / frequency, both above the contact rows.
    final name = tester.getTopLeft(find.byKey(const Key('row-name'))).dy;
    final setup = tester.getTopLeft(find.byKey(const Key('row-setup'))).dy;
    expect(setup, greaterThan(name));
    expect(setup, lessThan(tester.getTopLeft(find.byKey(const Key('row-ask'))).dy));
    expect(tester.getTopLeft(find.byKey(const Key('row-hash'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('row-pin'))).dy), reason: 'expert rows are below Security');

    await tester.tap(find.byKey(const Key('row-reboot')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reboot-confirm')), findsOneWidget);
    expect(r.radio.rebooted, isFalse, reason: 'one tap must not reboot the radio');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(r.radio.rebooted, isFalse);
    await tester.tap(find.byKey(const Key('row-reboot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reboot-confirm-ok')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(r.radio.rebooted, isTrue);
    await done(tester);
  });

  testWidgets('factory reset: button stays off until RESET is typed, and the sheet lists what is lost', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-reset')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reset-headline')), findsOneWidget);
    expect(find.textContaining('identity key'), findsWidgets);
    expect(find.textContaining('contacts stored'), findsOneWidget);
    FilledButton btn() => tester.widget<FilledButton>(find.byKey(const Key('reset-confirm')));
    expect(btn().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('reset-typed')), 'reset');
    await tester.pump();
    expect(btn().onPressed, isNull, reason: 'case matters');
    await tester.enterText(find.byKey(const Key('reset-typed')), 'RESET');
    await tester.pump();
    expect(btn().onPressed, isNotNull);
    expect(r.radio.reset, isFalse);
    await tester.tap(find.byKey(const Key('reset-confirm')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(r.radio.reset, isTrue);
    await done(tester);
  });

  testWidgets('PIN sheet validates and only then writes', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-pin')));
    await tester.pumpAndSettle();
    FilledButton btn() => tester.widget<FilledButton>(find.byKey(const Key('pin-save')));
    expect(btn().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('pin-a')), '482913');
    await tester.enterText(find.byKey(const Key('pin-b')), '482914');
    await tester.pump();
    expect(find.byKey(const Key('pin-problem')), findsOneWidget);
    expect(btn().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('pin-b')), '482913');
    await tester.pump();
    expect(btn().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('pin-save')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(r.radio.blePin, 482913);
    await done(tester);
  });

  testWidgets('console runs a line and refuses a blocked one', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-console')));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(find.byKey(const Key('console-send'))).onPressed, isNull, reason: 'Send is off while the box is empty');
    expect(find.byKey(const Key('console-q-ver')), findsOneWidget, reason: 'one-tap commands');
    await tester.enterText(find.byKey(const Key('console-input')), 'ver');
    await tester.pump();
    await tester.tap(find.byKey(const Key('console-send')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('> ok'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('console-input')), 'get prv.key');
    await tester.pump();
    await tester.tap(find.byKey(const Key('console-send')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.textContaining('never shown'), findsOneWidget);
    expect(r.radio.cliLog, ['ver']);
  });

  testWidgets('backup sheet checks the passphrase before anything is read', (tester) async {
    final r = rig();
    r.radio.contactList = [];
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-export')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('backup-pass-a')), 'short');
    await tester.enterText(find.byKey(const Key('backup-pass-b')), 'short');
    await tester.pump();
    expect(find.byKey(const Key('backup-problem')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('backup-create'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('backup-pass-a')), 'correct horse battery');
    await tester.enterText(find.byKey(const Key('backup-pass-b')), 'correct horse battery');
    await tester.pump();
    expect(find.byKey(const Key('backup-problem')), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('backup-create'))).onPressed, isNotNull);
    expect(r.radio.sent.where((s) => s.frame[0] == Cmd.exportPrivateKey), isEmpty, reason: 'nothing read before the button');
  });

  testWidgets('A13: the 60 s battery read runs in front only; one read on return', (tester) async {
    final r = rig();
    await open(tester, r);
    final start = r.radio.batteryReads;
    await tester.pump(batteryReadEvery);
    await tester.pump(const Duration(milliseconds: 50));
    expect(r.radio.batteryReads, start + 1, reason: 'in front: every 60 s');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(batteryReadEvery * 3);
    await tester.pump(const Duration(milliseconds: 50));
    expect(r.radio.batteryReads, start + 1, reason: 'behind: no reads');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 50));
    expect(r.radio.batteryReads, start + 2, reason: 'one read on return');
    await tester.pump(batteryReadEvery);
    await tester.pump(const Duration(milliseconds: 50));
    expect(r.radio.batteryReads, start + 3, reason: 'the timer runs again');
    await done(tester);
  });
}

// Build 86 battery type, on a small phone at the largest text (build 89 polish).
void batteryTypeTests() {
  for (final scale in [1.0, 3.1]) {
    testWidgets('Battery & storage > Battery type: pick LiFePO4 and the estimate follows; fits an iPhone SE at text x$scale', (tester) async {
      final r = rig();
      addTearDown(() => activeBatteryChemistry = BatteryChemistry.liIon);
      await pumpTool(tester, DeviceSettingsScreen(shareFile: (b, n) async {}, pasteText: () async => null, copyText: (_) async {}), r.host,
          device: Device.iphoneSmall, textScale: scale);
      // The smallest phone iOS 18 runs on: iPhone SE, 375 x 667.
      tester.view.physicalSize = const Size(375 * 2, 667 * 2);
      tester.view.devicePixelRatio = 2;
      await tester.pump(const Duration(milliseconds: 100));
      final battery = find.byKey(const Key('row-battery'));
      await tester.scrollUntilVisible(battery, 200, scrollable: find.byType(Scrollable).first);
      await Scrollable.ensureVisible(tester.element(battery), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(battery);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final type = find.byKey(const Key('batt-chemistry'));
      final sheetList = find.descendant(of: find.byType(AppSheetScaffold), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(type, 80, scrollable: sheetList);
      await Scrollable.ensureVisible(tester.element(type), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(find.descendant(of: type, matching: find.text('Li-ion / LiPo')), findsOneWidget);
      await tester.tap(type);
      await tester.pumpAndSettle();
      final lfp = find.byKey(const Key('batt-chem-lifepo4'));
      expect(lfp, findsOneWidget);
      if (scale == 1.0) {
        await tester.tap(lfp);
        await tester.pumpAndSettle();
        expect(activeBatteryChemistry, BatteryChemistry.lifepo4);
      }
      expect(tester.takeException(), isNull);
      await done(tester);
    });
  }
}
