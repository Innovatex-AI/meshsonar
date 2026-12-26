// Radio page: the antenna sits right under TX power, edited in place (no sheet), and is saved with the same check mark as
// the radio's own settings, for this radio, on this phone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/antenna_profile.dart';
import 'package:meshsonar/radio/tools/radio_tools.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart' show dismissAppToast;
import 'package:meshsonar/ui/radio/radio_page.dart';
import 'package:meshsonar/ui/tools/tools_host.dart';

import '../../support/device_radio_fake.dart';
import '../../support/tools_rig.dart';
import '../../support/tools_ui_rig.dart';
import '../fakes.dart';
import 'radio_page_test.dart' show saveDraft, wait;

final radioKey = '07' * 32;

void main() {
  testWidgets('pick a mount, the usual height fills in, a gain, Save: kept for this radio', (tester) async {
    addTearDown(dismissAppToast);
    final h = Harness();
    await h.state.init();
    final radio = DeviceRadioFake();
    final tools = RadioTools(radio, testArbiter());
    final host = FakeToolsHost()..toolsValue = tools;
    tester.view.physicalSize = const Size(390 * 3, 3600 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
      state: h.state,
      child: MaterialApp(theme: meshSonarTheme(Brightness.light), home: ToolsHostScope(host: host, child: const RadioPage())),
    ));
    await wait(tester);
    final tx = tester.getTopLeft(find.byKey(const Key('row-tx'))).dy;
    expect(tester.getTopLeft(find.byKey(const Key('row-antenna'))).dy, greaterThan(tx), reason: 'under TX power');
    expect(find.byKey(const Key('antenna-height-field')), findsNothing, reason: 'nothing to fill in before a mount is picked');

    expect(find.text('Not set'), findsOneWidget);
    await tester.tap(find.byKey(const Key('row-antenna')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('antenna-mount-roofMagMount')));
    await tester.pump();
    final height = tester.widget<TextField>(find.byKey(const Key('antenna-height-field'))).controller!.text;
    expect(height, isNotEmpty, reason: 'the usual height of a roof mount');
    expect(find.byKey(const Key('radio-save-bar')), findsOneWidget);
    expect(find.textContaining('Enter the antenna gain'), findsWidgets, reason: 'gain still missing');

    await tester.enterText(find.byKey(const Key('antenna-gain-field')), '5.8');
    await tester.pump();
    await saveDraft(tester);
    await wait(tester);
    final p = h.state.settings.antennaProfiles[radioKey];
    expect(p, isNotNull);
    expect(p!.mount, AntennaMount.roofMagMount);
    expect(p.gainDbi, 5.8);
    expect(p.heightM, closeTo(1.5, 0.2));
    expect(find.byKey(const Key('radio-save-bar')), findsNothing, reason: 'the page now shows what was saved');
    dismissAppToast();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('switching "Add new contacts automatically" tells the contact book to read the rule again; a name does not', (tester) async {
    addTearDown(dismissAppToast);
    final h = Harness();
    await h.state.init();
    var asked = 0;
    h.state.onContactRulesChanged = () async => asked++;
    final host = FakeToolsHost()..toolsValue = RadioTools(DeviceRadioFake(), testArbiter());
    tester.view.physicalSize = const Size(390 * 3, 3600 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
      state: h.state,
      child: MaterialApp(theme: meshSonarTheme(Brightness.light), home: ToolsHostScope(host: host, child: const RadioPage())),
    ));
    await wait(tester);
    await tester.enterText(find.byKey(const Key('setup-name-field')), 'INNOVATEX');
    await tester.pump();
    await saveDraft(tester);
    await wait(tester);
    expect(asked, 0);
    await tester.tap(find.byKey(const Key('row-autoadd-all-switch')));
    await tester.pump();
    await saveDraft(tester);
    await wait(tester);
    expect(asked, 1);
    dismissAppToast();
    await tester.pumpWidget(const SizedBox());
  });
}
