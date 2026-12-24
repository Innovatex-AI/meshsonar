// The Settings pages the owner called "too much" stay small: a limit on controls and words for each, counted top to bottom as
// the page opens (test/support/page_count.dart). What was cut is behind a fold on the same page; the last tests check that a
// search result inside a fold opens it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart' show RadioKind;
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/power_profile.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/info/method_screens.dart';
import 'package:meshsonar/ui/settings/battery_section.dart' show WhatsRunningScreen;
import 'package:meshsonar/ui/settings/delete_my_data.dart';
import 'package:meshsonar/ui/settings/privacy_section.dart' show WhatIsSharedScreen;
import 'package:meshsonar/ui/settings/settings_pages.dart';
import 'package:meshsonar/ui/settings_screen.dart' show SettingsSectionScreen;

import '../../support/page_count.dart';
import '../fakes.dart';
import '../privacy_profile_rows_test.dart' show PHarness;

Future<Harness> _open(WidgetTester t, Widget page, {bool radio = true}) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final h = PHarness()..approveKey();
  h.client.siteConfigResult = const SiteConfig(region: RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com'), capabilities: {'driverSettings'});
  await h.state.init();
  if (radio) await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
  await t.pumpWidget(AppScope(state: h.state, child: MaterialApp(theme: meshSonarTheme(Brightness.dark), home: page)));
  await t.pump(const Duration(milliseconds: 300));
  await t.pump(const Duration(milliseconds: 300));
  return h;
}

void main() {
  setUp(PowerProfile.debugReset);
  tearDown(PowerProfile.debugReset);

  // name: (page, most controls, most words)
  final pages = <String, (Widget, int, int)>{
    'Driving': (const SettingsSectionScreen(sectionId: 'wardriving'), 15, 95),
    'Advanced ping settings': (const SettingsPageScreen(pageId: 'driving-advanced'), 10, 110),
    'Advanced battery settings': (const SettingsPageScreen(pageId: 'battery'), 7, 85),
    'What is running now': (const WhatsRunningScreen(), 7, 85),
    'Sharing and privacy': (const SettingsSectionScreen(sectionId: 'privacy'), 8, 90),
    'Drive data': (const SettingsPageScreen(pageId: 'sharing'), 15, 135),
    'What MeshSonar shares': (const WhatIsSharedScreen(), 12, 150),
    'Sharing details': (const SettingsPageScreen(pageId: 'observer'), 6, 140),
    'Account': (const SettingsSectionScreen(sectionId: 'driver'), 6, 75),
    'Account, Advanced': (const SettingsPageScreen(pageId: 'account-advanced'), 7, 85),
    'How you appear': (const SettingsPageScreen(pageId: 'profile'), 6, 50),
    'Delete my data and account': (const DeleteMyDataScreen(), 7, 180),
    'How it works': (const HowItWorksScreen(), 8, 180),
    'Method': (const MethodScreen(), 9, 60),
  };
  for (final MapEntry(key: name, value: (page, controls, words)) in pages.entries) {
    testWidgets('$name stays small', (t) async {
      final h = await _open(t, page);
      final n = await countPage(t);
      debugPrint('COUNT $name: ${n.controls}/${n.words}');
      expect(n.controls, lessThanOrEqualTo(controls));
      expect(n.words, lessThanOrEqualTo(words));
      await h.state.disconnect();
      await t.pump(const Duration(seconds: 1));
    });
  }

  for (final (page, row, fold) in [('driving-advanced', 'region-rules', 'ping-facts'), ('battery', 'battery-compass', 'battery-more')]) {
    testWidgets('$page: a search result for $row opens its fold; opened normally the fold is closed', (t) async {
      final h = await _open(t, SettingsPageScreen(pageId: page));
      expect(find.byKey(Key(row)), findsNothing);
      await t.pumpWidget(AppScope(state: h.state, child: MaterialApp(home: SettingsPageScreen(key: UniqueKey(), pageId: page, highlight: row))));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.descendant(of: find.byKey(Key('fold-$fold')), matching: find.byKey(Key(row)).hitTestable()), findsOneWidget);
      await h.state.disconnect();
      await t.pump(const Duration(seconds: 1));
    });
  }

  for (final (name, page) in [
    ('Advanced ping settings', const SettingsPageScreen(pageId: 'driving-advanced')),
    ('Advanced battery settings', const SettingsPageScreen(pageId: 'battery')),
    ('What MeshSonar shares', const WhatIsSharedScreen()),
  ]) {
    testWidgets('$name with every fold open lays out at 320 dp and 2x text', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await _open(t, page, radio: false);
      t.view.physicalSize = const Size(320, 640);
      await t.pump();
      final folds = find.byType(ExpansionTile);
      for (var i = folds.evaluate().length - 1; i >= 0; i--) {
        final head = find.descendant(of: folds.at(i), matching: find.byType(ListTile)).first;
        await t.ensureVisible(head);
        await t.pump();
        await t.tap(head);
        await t.pump();
        await t.pump(const Duration(seconds: 1));
      }
      await countPage(t); // reads it top to bottom, so every line is painted
      expect(t.takeException(), isNull);
      h.state.dispose();
    });
  }
}
