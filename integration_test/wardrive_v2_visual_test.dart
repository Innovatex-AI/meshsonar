// Wardriving plan v2 on real screens (build 121; build 123 adds the region rules, the Automatic ping caption and How it works): Settings > Driving "How automatic pings work", Ping details
// "Flood scope", and a drive on the debug Simulator radio with the Drive panel's Floods row and the status line of a flood and
// of a zero-hop check. Prints `SCREEN <name>` for scripts/verify_sim.sh (HARNESS=1) and `STATUS <message>` for every engine
// status of the drive, then `VERIFY_DONE`. STEPFAIL lines fail the run.
import 'dart:convert' show utf8;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/core/antenna_profile.dart';
import 'package:meshsonar/core/startup_location.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/radio/crypto.dart' show sha256, toHex;
import 'package:meshsonar/ui/app.dart' show AppScope;
import 'package:meshsonar/ui/info/method_screens.dart' show HowItWorksScreen;
import 'package:meshsonar/ui/settings_screen.dart' show openSettingsTarget;

import 'drive_visual_test.dart' as dv;
import 'screens.dart';

AppState _st(WidgetTester t) => AppScope.read(t.element(find.byType(Scaffold).first));

Future<void> _scrollTo(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  if (f.evaluate().isEmpty) {
    final sc = find.byType(Scrollable).evaluate().where((e) => (e.widget as Scrollable).axis == Axis.vertical);
    if (sc.isNotEmpty) {
      await t.scrollUntilVisible(f, 150, scrollable: find.byWidget(sc.last.widget), maxScrolls: 30);
    }
  }
  if (f.evaluate().isEmpty) throw StateError('$key not found');
  await t.ensureVisible(f.first);
  await pumpFor(t, const Duration(milliseconds: 600));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('wardriving v2 stage 1', (t) async {
    FlutterError.onError = (d) {
      final s = d.exceptionAsString();
      if (s.contains('Barometer is not available')) return;
      // ignore: avoid_print
      print('${s.contains('overflow') ? 'OVERFLOW' : 'EXC'} ${s.split('\n').take(3).join(' | ')}');
    };
    await app.main();
    var quietSince = DateTime.now();
    final promptEnd = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(promptEnd)) {
      await t.pump(const Duration(milliseconds: 200));
      for (final k in ['onboarding-skip', 'telemetry-keep']) {
        final f = find.byKey(Key(k));
        if (f.evaluate().isNotEmpty) {
          await t.tap(f.first, warnIfMissed: false);
          quietSince = DateTime.now();
        }
      }
      final shell = find.byWidgetPredicate((w) => w.key == const Key('shell-tabs') || w.key == const Key('shell-rail')).evaluate().isNotEmpty;
      if (shell && DateTime.now().difference(quietSince) > const Duration(seconds: 8)) break;
    }
    final st = _st(t);
    await dv.step('seed', () async {
      final simKey = toHex(sha256(utf8.encode('meshsonar-sim-companion')));
      await st.saveAntennaProfile(
        AntennaProfile(mount: AntennaMount.roofMagMount, gainDbi: 3, heightM: 1.8, updatedAt: DateTime.utc(2026, 11, 1)),
        radioKey: simKey,
      );
      await st.refreshLocationAccess();
      if (st.locationAccess != LocationAccess.granted) st.debugSetLocationAccess(LocationAccess.granted);
      if (!await st.connectSimulator()) throw StateError('could not connect the simulator radio');
      final end = DateTime.now().add(const Duration(seconds: 30));
      while ((!st.connected || st.busy) && DateTime.now().isBefore(end)) {
        await t.pump(const Duration(milliseconds: 250));
      }
      // Set up MeshSonar opens itself on a first connect: close it.
      for (var i = 0; i < 3; i++) {
        await pumpFor(t, const Duration(seconds: 2));
        final nav = t.state<NavigatorState>(find.byType(Navigator).first);
        if (!nav.canPop()) break;
        nav.pop();
      }
    });

    await dv.step('settings-driving', () async {
      openSettingsTarget(t.state<NavigatorState>(find.byType(Navigator).first), 'ping-rule');
      await pumpFor(t, const Duration(seconds: 2));
      await _scrollTo(t, 'interval');
      // 1.0.21 (123): checks and floods take turns, one flood a minute at most for each driver.
      if (find.textContaining('Checks and floods alternate', findRichText: true).evaluate().isEmpty) throw StateError('Automatic ping caption lacks "Checks and floods alternate"');
      await shot(t, 'wd-01-settings-driving');
      await _scrollTo(t, 'region-rules');
      final rules = t.widget<Text>(find.byKey(const Key('region-rules-text'))).data ?? '';
      if (!rules.contains('One flood a minute at most for each driver')) throw StateError('region rules text: $rules');
      await shot(t, 'wd-01b-region-rules');
      await _scrollTo(t, 'ping-rule');
      final text = t.widget<Text>(find.byKey(const Key('ping-rule-text'))).data ?? '';
      if (!text.contains('one flood a minute at most')) throw StateError('rule text: $text');
      if (find.byKey(const Key('smart-ping')).evaluate().isNotEmpty) throw StateError('Smart pinging switch still shown');
      if (find.byKey(const Key('ping-notes')).evaluate().isNotEmpty) throw StateError('notes switch still shown');
      await shot(t, 'wd-02-ping-rule');
      await popToRoots(t);
    });

    await dv.step('how-it-works', () async {
      t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(builder: (_) => const HowItWorksScreen()));
      await pumpFor(t, const Duration(seconds: 2));
      await shot(t, 'wd-08-how-it-works-drive');
      final f = find.textContaining('Floods only where they add something', findRichText: true);
      if (f.evaluate().isEmpty) throw StateError('How it works lacks "Floods only where they add something"');
      await t.ensureVisible(f.first);
      await pumpFor(t, const Duration(milliseconds: 600));
      await shot(t, 'wd-09-how-it-works-floods');
      await popToRoots(t);
    });

    await dv.step('ping-details', () async {
      openSettingsTarget(t.state<NavigatorState>(find.byType(Navigator).first), 'flood-scope');
      await pumpFor(t, const Duration(seconds: 3));
      await _scrollTo(t, 'flood-scope');
      final text = t.widget<Text>(find.byKey(const Key('flood-scope-text'))).data ?? '';
      // ignore: avoid_print
      print('FLOOD_SCOPE_TEXT $text');
      if (!text.startsWith('Unscoped')) throw StateError('the simulator (firmware code 9, no default scope) should read Unscoped: $text');
      await shot(t, 'wd-03-ping-details-scope');
      await _scrollTo(t, 'ping-airtime');
      await shot(t, 'wd-04-ping-details-airtime');
      await popToRoots(t);
    });

    final statuses = <String>[];
    await dv.step('drive', () async {
      await dv.toMapTab(t);
      for (var attempt = 1; attempt <= 3 && !st.driving; attempt++) {
        await dv.tapKey(t, ['start-stop']);
        final end = DateTime.now().add(const Duration(seconds: 15));
        while (!st.driving && DateTime.now().isBefore(end)) {
          await t.pump(const Duration(milliseconds: 200));
        }
      }
      if (!st.driving) throw StateError('drive did not start');
      st.driveStatus.addListener(() {
        final m = st.driveStatus.value.message;
        if (m != null && (statuses.isEmpty || statuses.last != m)) {
          statuses.add(m);
          // ignore: avoid_print
          print('STATUS $m');
        }
      });
      // The first ping (no map result here in a fresh simulator drive) is a flood; later ones are zero-hop checks.
      final end = DateTime.now().add(const Duration(seconds: 90));
      var shotFlood = false;
      while (DateTime.now().isBefore(end)) {
        await t.pump(const Duration(milliseconds: 250));
        final m = st.driveStatus.value.message ?? '';
        if (!shotFlood && m.startsWith('Heard')) {
          await shot(t, 'wd-05-driving-after-flood');
          shotFlood = true;
        }
        if (statuses.any((s) => s.contains('zero hop')) && statuses.any((s) => s.contains('answered') || s.contains('No answer'))) break;
      }
      await shot(t, 'wd-06-driving-after-check');
      await dv.openMedium(t);
      await _scrollTo(t, 'flood-scope-row');
      await shot(t, 'wd-07-drive-panel-floods');
      await dv.closeMedium(t);
      if (!statuses.any((s) => s.contains('zero hop'))) throw StateError('no zero-hop check seen: $statuses');
      await dv.tapKey(t, ['start-stop']);
      await pumpFor(t, const Duration(seconds: 3));
      for (final k in ['stop-confirm', 'drive-stop-confirm']) {
        if (find.byKey(Key(k)).evaluate().isNotEmpty) await dv.tapKey(t, [k]);
      }
      await pumpFor(t, const Duration(seconds: 5));
    });
    // ignore: avoid_print
    print('STATUSES ${statuses.join(' | ')}');
    // ignore: avoid_print
    print('VERIFY_DONE');
  }, timeout: const Timeout(Duration(minutes: 15)));
}
