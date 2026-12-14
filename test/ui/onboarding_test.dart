import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/ui/app.dart' show AppTab, ShellController;
import 'package:meshsonar/ui/connect_screen.dart';
import 'package:meshsonar/ui/onboarding/ui_prefs.dart';

import 'fakes.dart';

void main() {
  testWidgets('first run shows the intro; Next through all pages; not shown again', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    final prefs = UiPrefs();
    attachUiPrefs(h.state, prefs);
    await h.pumpApp(tester);
    expect(find.byKey(const Key('onboarding')), findsOneWidget);
    expect(find.text('Your mesh, in one app'), findsOneWidget);

    // Build 76: the radio page is second, so Connect is one tap from the first page.
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(find.text('Connect your radio'), findsOneWidget);
    expect(find.byKey(const Key('onboarding-connect')), findsOneWidget);
    // Build 77 (round 5 O4): "Next", not "Later" (it means the next page; Skip is there to leave).
    expect(find.text('Later'), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('onboarding-next')), matching: find.text('Next')), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(find.text('Find your way around'), findsOneWidget);
    for (final tab in ['Chats', 'Contacts', 'Map', 'Tools', 'Settings']) {
      expect(find.text(tab), findsWidgets);
    }
    expect(find.text('Coverage, and recording a drive'), findsOneWidget, reason: 'one line per tab');
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing to sign up for'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('onboarding')), findsNothing);
    expect(prefs.onboardingSeen, isTrue);
    expect(find.text('Chats'), findsWidgets);

    // A fresh app with the same prefs goes straight in.
    final h2 = Harness();
    attachUiPrefs(h2.state, prefs);
    await h2.pumpApp(tester);
    expect(find.byKey(const Key('onboarding')), findsNothing);
  });

  testWidgets('every page fits an iPhone SE (375x667) without overflow', (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = Harness();
    attachUiPrefs(h.state, UiPrefs());
    await h.pumpApp(tester);
    for (var i = 0; i < 3; i++) {
      expect(tester.takeException(), isNull, reason: 'page ${i + 1}');
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    expect(find.text('Get started'), findsOneWidget);
  });

  for (final scale in [2.0, 3.1]) {
    testWidgets('build 89: every page fits an iPhone SE at text x$scale (phones first), Next and Skip stay reachable', (tester) async {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = Harness();
      attachUiPrefs(h.state, UiPrefs());
      await h.pumpApp(tester);
      for (var i = 0; i < 3; i++) {
        final ex = tester.takeException();
        expect(ex, isNull, reason: 'page ${i + 1}: ${ex is FlutterError ? ex.diagnostics.first : ex}');
        final next = find.byKey(const Key('onboarding-next'));
        expect(tester.getRect(next).bottom, lessThanOrEqualTo(667), reason: 'Next on screen, page ${i + 1}');
        await tester.tap(next);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('intro is skippable', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    final prefs = UiPrefs();
    attachUiPrefs(h.state, prefs);
    await h.pumpApp(tester);
    await tester.tap(find.byKey(const Key('onboarding-skip')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('onboarding')), findsNothing);
    expect(prefs.onboardingSeen, isTrue);
  });

  testWidgets('"Try the Simulator" connects the simulator', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    attachUiPrefs(h.state, UiPrefs());
    await h.pumpApp(tester);
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-simulator')));
    await tester.pumpAndSettle();
    expect(h.state.radioKind, RadioKind.simulator);
    expect(h.state.connected, isTrue);
  });

  group('build 77 (round 5 O1 to O3)', () {
    Future<(Harness, UiPrefs)> firstRun(WidgetTester tester) async {
      useTallScreen(tester);
      final h = Harness();
      final prefs = UiPrefs(telemetryDisclosed: false);
      attachUiPrefs(h.state, prefs);
      await h.pumpApp(tester);
      return (h, prefs);
    }

    testWidgets('build 83: "Nothing to sign up for" is the last page; no privacy page or sheet; the old flag is marked', (tester) async {
      final (_, prefs) = await firstRun(tester);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const Key('onboarding-next')));
        await tester.pumpAndSettle();
      }
      expect(find.text('Nothing to sign up for'), findsOneWidget);
      expect(find.textContaining('Settings > Sharing & privacy'), findsOneWidget, reason: 'one line says where to turn sharing off');
      expect(find.descendant(of: find.byKey(const Key('onboarding-next')), matching: find.text('Get started')), findsOneWidget,
          reason: 'the last page');
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('onboarding')), findsNothing);
      expect(find.byKey(const Key('onboarding-page-collects')), findsNothing);
      expect(find.byKey(const Key('telemetry-sheet')), findsNothing);
      expect(prefs.onboardingSeen && prefs.telemetryDisclosed, isTrue);
    });

    testWidgets('Skip leaves at once', (tester) async {
      final (_, prefs) = await firstRun(tester);
      await tester.tap(find.byKey(const Key('onboarding-skip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('onboarding')), findsNothing);
      expect(prefs.onboardingSeen, isTrue);
      expect(prefs.telemetryDisclosed, isTrue);
    });

    testWidgets('Connect radio: the Connect screen alone; a connect opens setup over Chats', (tester) async {
      final (h, _) = await firstRun(tester);
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onboarding-connect')));
      await tester.pumpAndSettle();
      expect(find.byType(ConnectScreen), findsOneWidget);
      expect(find.byKey(const Key('telemetry-sheet')), findsNothing);
      await tester.tap(find.byKey(ValueKey('device-${h.bt.devices.first.id}')));
      await tester.pumpAndSettle();
      expect(h.state.connected, isTrue);
      expect(find.byType(ConnectScreen), findsNothing);
      // Build 118: Set up MeshSonar opens over Chats once the radio is connected; closing it leaves Chats.
      expect(find.byKey(const Key('setup-screen')), findsOneWidget);
      expect(ShellController.active?.tab, AppTab.chat, reason: 'a radio connected from the intro lands on Chats');
      await tester.tap(find.byKey(const Key('setup-later')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('setup-screen')), findsNothing);
      expect(ShellController.active?.tab, AppTab.chat);
    });

    testWidgets('Try a demo connects the simulator and lands on Chats', (tester) async {
      final (h, _) = await firstRun(tester);
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('onboarding-simulator')));
      await tester.pumpAndSettle();
      expect(h.state.radioKind, RadioKind.simulator);
      expect(ShellController.active?.tab, AppTab.chat);
    });

    testWidgets('the status bar is light on the dark intro, in the light theme too', (tester) async {
      await firstRun(tester);
      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.ancestor(of: find.byKey(const Key('onboarding')), matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>)).first);
      expect(region.value.statusBarBrightness, Brightness.dark, reason: 'iOS: dark bar background = light content');
      expect(region.value.statusBarIconBrightness, Brightness.light);
    });
  });

  test('file prefs persist the seen flag and drive names; damaged file = first run', () async {
    final dir = await Directory.systemTemp.createTemp('uiprefs');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/ui_prefs.json');
    final a = FileUiPrefs(f);
    await a.load();
    expect(a.onboardingSeen, isFalse);
    await a.markOnboardingSeen();
    await a.setLabel('s1', 'Morning run');
    final b = FileUiPrefs(f);
    await b.load();
    expect(b.onboardingSeen, isTrue);
    expect(b.labelFor('s1'), 'Morning run');
    await f.writeAsString('{not json');
    final c = FileUiPrefs(f);
    await c.load();
    expect(c.onboardingSeen, isFalse);
  });
}
