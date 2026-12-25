// The repeater admin page: nothing is asked of the repeater after a login (official MeshCore app v1.20), Pull on Status asks
// once, role matrix, firmware gating, route and Reset route in the menu, session end, AX layouts. Runs against the fake repeater.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/app/repeater_readings.dart';
import 'package:meshsonar/core/wardrive_api.dart';
import 'package:meshsonar/chat/db/stats_history_repository.dart';
import 'package:meshsonar/chat/store.dart';
import 'package:meshsonar/radio/admin_password_vault.dart';
import 'package:meshsonar/radio/has_connection.dart';
import 'package:meshsonar/radio/repeater_admin.dart';
import 'package:meshsonar/radio/repeater_settings.dart';
import 'package:meshsonar/ui/radios/repeater_admin/admin_common.dart' show shownValue;
import 'package:meshsonar/radio/claim_radio.dart' show RemoteLogin;
import 'package:meshsonar/radio/repeater_wire.dart';
import 'package:meshsonar/ui/radios/repeater_admin/admin_controller.dart';
import 'package:meshsonar/ui/radios/repeater_admin/repeater_dashboard_screen.dart';

import '../../support/repeater_admin_fake.dart';
import 'admin_rig.dart';
import '../../support/semantics_audit.dart';

class Dash {
  final AdminRig rig;
  final RemoteStatsHistoryRepository history;
  Dash(this.rig, this.history);
  RepeaterAdminController get c => rig.controller;
}

/// Logs in directly (the login sheet has its own tests), then shows the dashboard.
Future<Dash> openDash(WidgetTester tester,
    {String password = 'secret',
    double w = 390,
    double h = 2400,
    double textScale = 1.0,
    bool dark = false,
    int? level,
    bool gate = true,
    bool owns = false,
    String? route = 'Via 3',
    Future<void> Function()? resetRoute,
    RepeaterReadings? readings,
    bool status = true,
    Future<({double lat, double lon})?> Function()? phonePosition,
    void Function(FakeAdminRepeater)? setup}) async {
  sizeScreen(tester, w: w, h: h);
  final store = ChatStore.inMemory();
  addTearDown(store.close);
  final rig = (await tester.runAsync(() => makeRig(setup: setup, history: store.statsHistory, readings: readings, gateByFirmware: gate, phonePosition: phonePosition)))!;
  addTearDown(() async => tester.runAsync(() => rig.link.close()));
  await tester.runAsync(() async {
    await rig.controller.login(password);
  });
  if (level != null) rig.controller.session.adoptLogin(RemoteLogin(isAdmin: rig.controller.session.isAdmin, firmwareLevel: level));
  await tester.pumpWidget(app(RepeaterDashboardScreen(controller: rig.controller, keyHex: rig.rep.keyHex, ownsController: owns, routeLine: route, resetRoute: resetRoute), dark: dark, textScale: textScale));
  await settle(tester);
  await tester.pump(const Duration(milliseconds: 100));
  if (status) {
    await tester.runAsync(() => rig.controller.refreshStatus());
    await tester.pump();
  }
  return Dash(rig, store.statsHistory);
}

void main() {
  group('role matrix', () {
    adminTest('after a login nothing is asked of the repeater until Pull is tapped', (tester) async {
      final d = await openDash(tester, status: false);
      final sent = d.rig.radio.sentFrames.length;
      final cli = d.rig.rep.received.length;
      await settle(tester, ms: 300);
      await tester.pump(const Duration(seconds: 5));
      expect(d.rig.radio.sentFrames.length, sent, reason: 'no frame to the radio after the login');
      expect(d.rig.rep.received.length, cli, reason: 'no command line read after the login');
      expect(find.byKey(const Key('v-battery')), findsNothing);
      expect(d.c.snapshot?.clock, isNotNull, reason: 'the clock comes free with the login answer');
      await tester.tap(find.byKey(const Key('pull-status')));
      await pumpUntilFound(tester, find.byKey(const Key('v-battery')));
      expect(_text(tester, 'v-battery'), '3.86 V');
      expect(_text(tester, 'v-noise'), '-108 dBm');
      expect(_text(tester, 'pull-line-status'), startsWith('Pulled'));
      expect(d.rig.rep.received.length, cli, reason: 'status is one binary request, no command line');
    });

    adminTest('admin has three tabs, and every section with its own Pull', (tester) async {
      final d = await openDash(tester);
      expect(find.text('Admin · Via 3'), findsOneWidget);
      for (final id in ['status', 'telemetry', 'neighbours']) {
        expect(find.byKey(Key('pull-$id')), findsOneWidget, reason: id);
      }
      await tapTab(tester, 'settings');
      for (final id in [...RepeaterAdminController.settingSections.keys, 'firmware']) {
        expect(find.byKey(Key('pull-$id')), findsOneWidget, reason: id);
      }
      for (final k in ['regions', 'access', 'advanced']) {
        expect(find.byKey(Key('row-$k')), findsOneWidget, reason: k);
      }
      expect(d.c.isAdmin, isTrue);
    });

    test('every readable setting is in exactly one section', () async {
      final rig = await makeRig();
      final c = rig.controller;
      await c.login('secret');
      final all = [for (final id in [...RepeaterAdminController.settingSections.keys, 'advanced']) ...c.section(id).map((d) => d.key)];
      expect(all.toSet().length, all.length);
      expect(all.toSet(), {for (final d in repeaterSettings) if (!d.secret && d.getCommand != null && d.key != 'allow.read.only') d.key});
      await rig.link.close();
    });

    adminTest('a guest has no tabs and is told why', (tester) async {
      await openDash(tester, password: 'guest');
      expect(find.byKey(const Key('v-battery')), findsOneWidget);
      expect(find.byKey(const Key('pull-neighbours')), findsOneWidget);
      expect(find.byKey(const Key('admin-tabs')), findsNothing);
      expect(find.byKey(const Key('admin-settings')), findsNothing);
      expect(find.text('You are logged in as a guest. Settings and the command line need the admin password.'), findsOneWidget);
      expect(find.byKey(const Key('factory-nag')), findsNothing);
    });
  });

  group('firmware gating', () {
    adminTest('Neighbours hide below remote level 2 and show from 2', (tester) async {
      await openDash(tester, level: 1);
      expect(find.byKey(const Key('pull-neighbours')), findsNothing);
    });

    adminTest('Neighbours show at level 2', (tester) async {
      await openDash(tester, level: 2);
      expect(find.byKey(const Key('pull-neighbours')), findsOneWidget);
    });

    adminTest('settings rows newer than the repeater firmware are hidden', (tester) async {
      final d = await openDash(tester, setup: (r) => r.firmware = 'v1.11.0 (Build: 1 Jan 2026)');
      await tester.runAsync(() => d.c.loadFirmware());
      final keys = d.c.visibleSettings.map((s) => s.key).toSet();
      expect(keys, isNot(contains('dutycycle')));
      expect(keys, isNot(contains('path.hash.mode')));
      expect(keys, isNot(contains('loop.detect')));
      expect(keys, isNot(contains('owner.info')));
      expect(keys, contains('name'));
      expect(keys, contains('af'), reason: 'firmware before 1.15 knows the duty cycle as the airtime factor');
      expect(d.c.hasRegions, isTrue, reason: '1.11 has regions (1.10)');
    });

    adminTest('a new repeater keeps every row; an unknown firmware hides nothing', (tester) async {
      final d = await openDash(tester);
      expect(d.c.visibleSettings.map((s) => s.key), containsAll(['dutycycle', 'path.hash.mode', 'loop.detect', 'owner.info']));
      expect(d.c.visibleSettings.map((s) => s.key), isNot(contains('af')), reason: 'the duty cycle is the same setting');
      final old = await openDash(tester, setup: (r) => r.firmware = 'v1.9.0');
      expect(old.c.hasRegions, isTrue, reason: 'unknown until the firmware line is read');
      await tester.runAsync(() => old.c.loadFirmware());
      expect(old.c.hasRegions, isFalse);
    });
  });

  group('position', () {
    adminTest('Use my phone\'s location sets latitude and longitude after one question', (tester) async {
      final d = await openDash(tester, phonePosition: () async => (lat: 40.12345, lon: -82.54321));
      await tapTab(tester, 'settings');
      expect(find.byKey(const Key('position-use-phone')), findsNothing, reason: 'nothing pulled yet');
      await tester.runAsync(() => d.c.loadSection('position'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('position-use-phone')));
      await tester.tap(find.byKey(const Key('position-use-phone')));
      await tester.pumpAndSettle();
      expect(find.textContaining('40.12345, -82.54321'), findsOneWidget);
      expect(d.rig.rep.received.where((l) => l.contains('set lat')), isEmpty, reason: 'nothing before the yes');
      await tester.tap(find.byKey(const Key('position-use-phone-confirm')));
      await pumpUntilFound(tester, find.text('Position saved.'));
      expect(d.c.settings['lat']!.value, '40.12345');
      expect(d.c.settings['lon']!.value, '-82.54321');
      await tester.pump(const Duration(seconds: 6));
    });

    adminTest('no position from the phone: says so, sends nothing', (tester) async {
      final d = await openDash(tester, phonePosition: () async => null);
      await tapTab(tester, 'settings');
      await tester.runAsync(() => d.c.loadSection('position'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('position-use-phone')));
      await tester.tap(find.byKey(const Key('position-use-phone')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('did not give a position'), findsOneWidget);
      expect(d.rig.rep.received.where((l) => l.contains('set l')), isEmpty);
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('status rows and truncated blocks', () {
    adminTest('STATUS rows come from the 56-byte struct', (tester) async {
      await openDash(tester);
      for (final (k, v) in [
        ('airtime-tx', '0.1%'), ('airtime-rx', '0.2%'), ('received', '1,165'), ('sent', '604'), //
        ('signal', '-103 dBm · -3.0 dB'), ('queue', '0'), ('errors', '8'), ('bad', '193'), ('clock', 'Right'),
      ]) {
        expect(_text(tester, 'v-$k'), v, reason: k);
      }
      expect(_text(tester, 'v-dups'), '402');
      expect(find.text('402 flood, 0 direct'), findsOneWidget);
    });

    test('a truncated status block decodes what is there and flags the rest as missing', () {
      final full = const RepeaterStats(battMilliVolts: 3900, txQueueLen: 1, noiseFloorDbm: -100, lastRssiDbm: -90, packetsRecv: 5, packetsSent: 6, airTimeSecs: 10, upTimeSecs: 1000, rxAirTimeSecs: 50, errEvents: 3).encode();
      for (final len in [24, 40, 42, 44, 48, 52, 56]) {
        final p = RepeaterStats.parse(Uint8List.sublistView(full, 0, len))!;
        expect(p.bytes, len);
        expect(p.battMilliVolts, 3900);
        expect(p.upTimeSecs, 1000);
        expect(p.hasErrEvents, len >= 42);
        expect(p.hasSnr, len >= 44);
        expect(p.hasRxAir, len >= 52);
        if (len < 52) expect(p.rxAirTimeSecs, 0);
      }
      expect(RepeaterStats.parse(Uint8List(23)), isNull);
    });

    test('a short block carries n/a flags for the fields it lacks', () {
      // the fake always answers 56 bytes; the short block's flags are what the rows read
      final short = RepeaterStats.parse(Uint8List.sublistView(const RepeaterStats(battMilliVolts: 3800, txQueueLen: 0, noiseFloorDbm: -99, lastRssiDbm: -90, packetsRecv: 1, packetsSent: 1, airTimeSecs: 1, upTimeSecs: 100).encode(), 0, 40))!;
      expect(short.hasRxAir, isFalse);
      expect(short.hasSnr, isFalse);
    });
  });

  group('route', () {
    adminTest('Reset route asks first, then forgets the saved route; the page then says it has none', (tester) async {
      var resets = 0;
      await openDash(tester, resetRoute: () async => resets++);
      await tester.tap(find.byKey(const Key('admin-menu')));
      await frames(tester);
      expect(find.text('Path: Via 3'), findsOneWidget);
      await tester.tap(find.byKey(const Key('route-reset')));
      await frames(tester);
      expect(resets, 0, reason: 'nothing before the confirm');
      await tester.tap(find.byKey(const Key('route-reset-confirm')));
      await frames(tester);
      expect(resets, 1);
      expect(find.textContaining('No path (floods)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('admin-menu')));
      await frames(tester);
      expect(find.byKey(const Key('route-reset')), findsNothing);
    });

    adminTest('with no saved route the page says requests flood and offers no reset', (tester) async {
      await openDash(tester, route: null, resetRoute: () async {});
      await tester.tap(find.byKey(const Key('admin-menu')));
      await frames(tester);
      expect(find.byKey(const Key('route-reset')), findsNothing);
      expect(find.textContaining('requests flood'), findsOneWidget);
    });
  });

  group('menu and session', () {
    adminTest('Reboot repeater (Actions) confirms in an action sheet with no typed word, then reboots', (tester) async {
      final d = await openDash(tester);
      await tapTab(tester, 'settings');
      await tester.ensureVisible(find.byKey(const Key('dash-reboot')));
      await tester.tap(find.byKey(const Key('dash-reboot')));
      await frames(tester);
      expect(find.byKey(const Key('typed-confirm')), findsNothing);
      expect(find.text('Reboot INNO-OB-2?'), findsOneWidget);
      expect(d.rig.rep.rebootCount, 0);
      await tester.tap(find.byKey(const Key('dash-reboot-confirm')));
      await pumpUntil(tester, () => d.rig.rep.rebootCount > 0);
      expect(d.rig.rep.rebootCount, 1);
    });

    adminTest('a guest has no Actions and no Reboot', (tester) async {
      await openDash(tester, password: 'guest');
      expect(find.byKey(const Key('group-manage')), findsNothing);
      expect(find.byKey(const Key('dash-reboot')), findsNothing);
      await tester.tap(find.byKey(const Key('admin-menu')));
      await frames(tester);
      expect(find.byKey(const Key('admin-menu-logout')), findsOneWidget);
    });

    adminTest('Log out ends the session', (tester) async {
      final d = await openDash(tester);
      await tester.tap(find.byKey(const Key('admin-menu')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('admin-menu-logout')));
      await pumpUntil(tester, () => d.c.stage == AdminStage.login);
      expect(d.c.stage, AdminStage.login);
      expect(AdminSessions.of(d.c.session.keyHex), isNull);
    });

    adminTest('leaving logs out unless Stay logged in is on', (tester) async {
      final d = await openDash(tester, owns: true);
      final key = d.c.session.keyHex;
      AdminSessions.set(key, const RemoteLogin(isAdmin: true));
      await tester.pumpWidget(const SizedBox());
      await pumpUntil(tester, () => !d.c.session.loggedIn);
      expect(d.c.session.loggedIn, isFalse);
      expect(AdminSessions.of(key), isNull);
    });

    adminTest('Stay logged in keeps the login for a while after leaving', (tester) async {
      final d = await openDash(tester, owns: true);
      final key = d.c.session.keyHex;
      RepeaterDashboardScreen.stayFor = const Duration(milliseconds: 30);
      addTearDown(() => RepeaterDashboardScreen.stayFor = const Duration(minutes: 10));
      AdminSessions.set(key, const RemoteLogin(isAdmin: true));
      d.c.stayLoggedIn = true;
      await tester.pumpWidget(const SizedBox());
      expect(AdminSessions.of(key), isNotNull, reason: 'kept');
      await tester.pump(const Duration(milliseconds: 100));
      expect(AdminSessions.of(key), isNull, reason: 'after the stay time it is dropped');
    });

    adminTest('the default password card appears for an admin on the factory password and jumps to Passwords and access', (tester) async {
      await openDash(tester, password: 'password', setup: (r) => r.adminPassword = 'password');
      expect(find.byKey(const Key('factory-nag')), findsOneWidget);
      expect(find.text('Change now'), findsOneWidget);
      await tester.tap(find.byKey(const Key('factory-nag-change')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('subpage-passwords-and-access')), findsOneWidget);
    });
  });

  group('large text and iPad', () {
    // WP14: AX2 and AX5 at 393 / 375 / 744 / 1024 wide.
    for (final (w, h) in [(393.0, 852.0), (375.0, 667.0), (744.0, 1133.0), (1024.0, 768.0)]) {
      for (final scale in [2.0, 3.1]) {
        adminTest('dashboard at ${w.toInt()} wide, text ${scale}x: no overflow, tap targets, labels', (tester) async {
          final sem = tester.ensureSemantics();
          await openDash(tester, w: w, h: h * 4, textScale: scale);
          expect(tester.takeException(), isNull);
          expectHeader(tester);
          sem.dispose();
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        });
      }
    }

    adminTest('1.5x text in dark mode lays out without overflow', (tester) async {
      await openDash(tester, textScale: 1.5, dark: true, h: 4000);
      expect(tester.takeException(), isNull);
    });
  });

  group('telemetry', () {
    adminTest('Pull shows the battery and temperature', (tester) async {
      final d = await openDash(tester, status: false);
      await pull(tester, d.rig, 'telemetry');
      expect(_text(tester, 'tele-battery'), '3.86 V');
      expect(find.byKey(const Key('tele-temp')), findsOneWidget);
      expect(find.byKey(const Key('tele-battery-type')), findsNothing, reason: 'nothing to set without the app behind it');
    });

    adminTest('the battery type is one choice on the Telemetry card, and goes to MeshSonar with the reading', (tester) async {
      final sent = <Map>[];
      final readings = RepeaterReadings(
        driverKey: () => 'driver-key-123',
        api: () => WardriveApi(Uri.parse('https://meshsonar.com'), client: MockClient((r) async {
              sent.addAll((jsonDecode(r.body)['readings'] as List).cast<Map>());
              return http.Response('{"stored":1}', 200);
            })),
        sharing: () => true,
        supported: () => true,
        clock: DateTime.now,
      );
      final d = await openDash(tester, readings: readings);
      await settle(tester);
      expect(sent.single['batteryMv'], 3860, reason: 'Pull on Status');
      await pull(tester, d.rig, 'telemetry');
      await settle(tester);
      expect(sent.last, containsPair('tempC', 45.0));
      expect(find.text('Li-ion / LiPo'), findsOneWidget);
      expect(find.text("Your readings show on this repeater's MeshSonar page."), findsOneWidget);
      await tester.tap(find.byKey(const Key('tele-battery-type')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('tele-type-lifepo4')));
      await frames(tester);
      await settle(tester);
      expect(find.text('LiFePO4'), findsOneWidget);
      expect(sent.last['battery'], 'lifepo4');
    });
  });

  group('a login that ends or changes while a page is open', () {
    adminTest('the radio drops on a page under Settings: back to the repeater page with the reason and Log in', (tester) async {
      final d = await openDash(tester);
      await openFromSettings(tester, 'advanced');
      expect(find.byKey(const Key('subpage-advanced')), findsOneWidget);
      await tester.runAsync(() => d.rig.link.close());
      await tester.tap(find.byKey(const Key('pull-setting-txdelay')));
      await pumpUntil(tester, () => d.c.stage == AdminStage.login);
      await frames(tester);
      await frames(tester);
      expect(find.byKey(const Key('subpage-advanced')), findsNothing);
      expect(find.byKey(const Key('admin-open-login')), findsOneWidget);
      expect(find.textContaining('Your radio disconnected'), findsOneWidget);
    });

    adminTest('testing a wrong password keeps the admin login', (tester) async {
      final d = await openDash(tester);
      final ok = await tester.runAsync(() => d.c.testPassword('not-it'));
      expect(ok, isFalse);
      expect(d.c.session.loggedIn, isTrue);
      expect(d.c.isAdmin, isTrue);
    });

    adminTest('testing the guest password says so: the repeater now treats this phone as a guest', (tester) async {
      final d = await openDash(tester);
      expect(await tester.runAsync(() => d.c.testPassword('guest')), isFalse);
      expect(d.c.signedInAsGuest, isTrue);
    });

    adminTest('Sync clock on a repeater that is ahead offers the restart that sets it back, and does both', (tester) async {
      final d = await openDash(tester, setup: (r) => r.clockOffsetSecs = 900);
      await tapTab(tester, 'settings');
      await tester.ensureVisible(find.byKey(const Key('act-sync-clock')));
      await tester.tap(find.byKey(const Key('act-sync-clock')));
      await pumpUntil(tester, () => find.byKey(const Key('act-clock-back-confirm')).evaluate().isNotEmpty);
      await frames(tester);
      expect(d.rig.rep.rebootCount, 0, reason: 'asked first');
      expect(find.textContaining('Its clock is 15 min ahead'), findsOneWidget);
      await tester.tap(find.byKey(const Key('act-clock-back-confirm')));
      await pumpUntil(tester, () => d.rig.rep.rebootCount == 1 && d.rig.rep.clockOffsetSecs.abs() < 5);
      expect(d.rig.rep.clockOffsetSecs.abs(), lessThan(5));
    });

    adminTest('Sync clock on a clock that is right says so and never offers a restart', (tester) async {
      final d = await openDash(tester);
      d.rig.rep.clockOffsetSecs = 1; // MeshCore refuses a sync that is not later than its own clock
      await tapTab(tester, 'settings');
      await tester.ensureVisible(find.byKey(const Key('act-sync-clock')));
      await tester.tap(find.byKey(const Key('act-sync-clock')));
      await pumpUntilFound(tester, find.text('The clock is already right.'));
      expect(find.text('The clock is already right.'), findsOneWidget);
      expect(find.byKey(const Key('act-clock-back-confirm')), findsNothing);
      expect(d.rig.rep.rebootCount, 0);
    });

    adminTest('a frequency the firmware reports as 910.5250244 reads 910.525 MHz', (tester) async {
      final d = await openDash(tester);
      expect(shownValue(settingFor('radio')!, '910.5250244,62.5,7,5'), '910.525 MHz, 62.5 kHz, SF7, CR5');
      expect(d.c.isAdmin, isTrue);
    });
  });

  test('a new admin password replaces the saved one and ends the factory password warning', () async {
    final vault = AdminPasswordVault();
    final rig = await makeRig(setup: (r) => r.adminPassword = 'password');
    final c = RepeaterAdminController(session: rig.controller.session, title: 'x', vault: vault);
    await c.login('password');
    expect(c.factoryPasswordInUse, isNotNull);
    final plan = await c.plan(settingFor('password')!, 'newpass99');
    final r = await c.apply(plan, Confirmation(acknowledged: true, typed: plan.typedPhrase ?? ''));
    expect(r.outcome, ApplyOutcome.verified);
    expect(await c.savedPassword(), 'newpass99');
    expect(c.factoryPasswordInUse, isNull);
    await rig.link.close();
  });
}

String _text(WidgetTester t, String key) => t.widget<Text>(find.byKey(Key(key))).data!;
