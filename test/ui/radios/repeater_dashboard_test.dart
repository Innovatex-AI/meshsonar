// The repeater admin page: nothing is asked of the repeater after a login (official MeshCore app v1.20, MeshCore One), Request
// status asks once, role matrix, firmware gating, route row and Reset route, session end, AX layouts. Runs against the fake repeater.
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
    void Function(FakeAdminRepeater)? setup}) async {
  sizeScreen(tester, w: w, h: h);
  final store = ChatStore.inMemory();
  addTearDown(store.close);
  final rig = (await tester.runAsync(() => makeRig(setup: setup, history: store.statsHistory, readings: readings, gateByFirmware: gate)))!;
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
    adminTest('after a login nothing is asked of the repeater until Request status is tapped', (tester) async {
      final d = await openDash(tester, status: false);
      final sent = d.rig.radio.sentFrames.length;
      final cli = d.rig.rep.received.length;
      await settle(tester, ms: 300);
      await tester.pump(const Duration(seconds: 5));
      expect(d.rig.radio.sentFrames.length, sent, reason: 'no frame to the radio after the login');
      expect(d.rig.rep.received.length, cli, reason: 'no command line read after the login');
      expect(find.text('Nothing asked yet'), findsOneWidget);
      expect(find.text('Request status'), findsOneWidget);
      expect(find.byKey(const Key('status-packets')), findsNothing);
      expect(find.byKey(const Key('v-clock')), findsOneWidget, reason: 'the clock comes free with the login answer');
      await tester.tap(find.byKey(const Key('dash-request-status')));
      await pumpUntilFound(tester, find.byKey(const Key('status-packets')));
      expect(_plain(tester, 'hero-battery'), '3.86 V');
      expect(_plain(tester, 'hero-noise'), '-108 dBm');
      expect(find.text('Refresh'), findsOneWidget);
      expect(d.rig.rep.received.length, cli, reason: 'status is one binary request, no command line');
    });

    adminTest('admin sees the figures, status rows, route and every section row', (tester) async {
      final d = await openDash(tester);
      expect(_plain(tester, 'hero-battery'), '3.86 V');
      expect(_plain(tester, 'hero-noise'), '-108 dBm');
      expect(find.text('Admin · Via 3'), findsOneWidget);
      for (final k in ['neighbours', 'telemetry', 'settings', 'access', 'console', 'regions']) {
        expect(find.byKey(Key('row-$k')), findsOneWidget, reason: k);
      }
      expect(find.byKey(const Key('row-health')), findsNothing, reason: 'no invented health check in admin');
      expect(find.byKey(const Key('dash-auto')), findsNothing);
      expect(find.text('Via 3'), findsOneWidget);
      expect(d.c.isAdmin, isTrue);
    });

    adminTest('a guest has no admin rows and gets the footer sentence', (tester) async {
      await openDash(tester, password: 'guest');
      expect(find.byKey(const Key('hero-battery')), findsOneWidget);
      expect(find.byKey(const Key('row-neighbours')), findsOneWidget);
      expect(find.byKey(const Key('row-telemetry')), findsOneWidget);
      for (final k in ['settings', 'access', 'console']) {
        expect(find.byKey(Key('row-$k')), findsNothing, reason: k);
      }
      expect(find.text('Signed in as Guest. Settings and the command line need the admin password.'), findsOneWidget);
      expect(find.byKey(const Key('factory-nag')), findsNothing);
    });
  });

  group('firmware gating', () {
    adminTest('Neighbours hide below remote level 2 and show from 2', (tester) async {
      await openDash(tester, level: 1);
      expect(find.byKey(const Key('row-neighbours')), findsNothing);
    });

    adminTest('Neighbours show at level 2', (tester) async {
      await openDash(tester, level: 2);
      expect(find.byKey(const Key('row-neighbours')), findsOneWidget);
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
      expect(d.c.hasRegions, isTrue, reason: '1.11 has regions (1.10)');
    });

    adminTest('a new repeater keeps every row; an unknown firmware hides nothing', (tester) async {
      final d = await openDash(tester);
      expect(d.c.visibleSettings.map((s) => s.key), containsAll(['dutycycle', 'path.hash.mode', 'loop.detect', 'owner.info']));
      final old = await openDash(tester, setup: (r) => r.firmware = 'v1.9.0');
      expect(old.c.hasRegions, isTrue, reason: 'unknown until the firmware line is read');
      await tester.runAsync(() => old.c.loadFirmware());
      expect(old.c.hasRegions, isFalse);
    });
  });

  group('status rows and truncated blocks', () {
    adminTest('STATUS rows come from the 56-byte struct', (tester) async {
      await openDash(tester);
      expect(find.text('Airtime TX / RX'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('v-airtime'))).data, '0.1% / 0.2%');
      expect(tester.widget<Text>(find.byKey(const Key('v-packets'))).data, '1,165 recv · 604 sent');
      expect(tester.widget<Text>(find.byKey(const Key('v-signal'))).data, '-103 dBm · SNR -3.0');
      expect(tester.widget<Text>(find.byKey(const Key('v-queue'))).data, '0');
      expect(tester.widget<Text>(find.byKey(const Key('v-errors'))).data, '8 radio · 193 bad packets');
      expect(tester.widget<Text>(find.byKey(const Key('v-clock'))).data, 'Right', reason: 'the clock comes from the login answer');
      for (final k in ['v-flood', 'v-direct', 'v-dups']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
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
    adminTest('Reset route asks first, then forgets the saved route; the route row then says None', (tester) async {
      var resets = 0;
      await openDash(tester, resetRoute: () async => resets++);
      await tester.ensureVisible(find.byKey(const Key('route-reset')));
      await tester.tap(find.byKey(const Key('route-reset')));
      await frames(tester);
      expect(resets, 0, reason: 'nothing before the confirm');
      await tester.tap(find.byKey(const Key('route-reset-confirm')));
      await frames(tester);
      expect(resets, 1);
      expect(tester.widget<Text>(find.byKey(const Key('v-route'))).data, 'None');
      expect(find.byKey(const Key('route-reset')), findsNothing);
    });

    adminTest('with no saved route the page says requests flood and offers no reset', (tester) async {
      await openDash(tester, route: null, resetRoute: () async {});
      expect(tester.widget<Text>(find.byKey(const Key('v-route'))).data, 'None');
      expect(find.byKey(const Key('route-reset')), findsNothing);
      expect(find.textContaining('each request floods'), findsOneWidget);
    });
  });

  group('menu and session', () {
    adminTest('Reboot repeater (Actions) confirms in an action sheet with no typed word, then reboots', (tester) async {
      final d = await openDash(tester);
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

  group('existing views are reachable', () {
    adminTest('Settings, Access list and Console open the existing views', (tester) async {
      await openDash(tester);
      for (final (row, page) in [('settings', 'subpage-settings'), ('access', 'subpage-passwords-and-access'), ('console', 'subpage-command-line')]) {
        await tester.ensureVisible(find.byKey(Key('row-$row')));
        await tester.tap(find.byKey(Key('row-$row')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(Key(page)), findsOneWidget, reason: row);
        await pumpUntil(tester, () => !_loading(tester), rounds: 400);
        Navigator.of(tester.element(find.byKey(Key(page)))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
    });

    adminTest('Telemetry shows the battery and temperature', (tester) async {
      await openDash(tester);
      await tester.tap(find.byKey(const Key('row-telemetry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // read when the page opens (the dashboard reads only the status after a login, like the official app)
      await pumpUntil(tester, () => find.byKey(const Key('tele-battery')).evaluate().isNotEmpty);
      expect(find.byKey(const Key('tele-battery')), findsOneWidget);
      expect(find.text('3.86 V'), findsWidgets);
      expect(find.byKey(const Key('tele-temp')), findsOneWidget);
      expect(find.text('Temperature'), findsOneWidget);
      expect(find.byKey(const Key('tele-battery-type')), findsNothing, reason: 'nothing to set without the app behind it');
    });

    adminTest('the battery type is one choice on the Telemetry page, and goes to MeshSonar with the reading', (tester) async {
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
      await openDash(tester, readings: readings);
      await settle(tester);
      expect(sent.single['batteryMv'], 3860, reason: 'Request status');
      await tester.tap(find.byKey(const Key('row-telemetry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => find.byKey(const Key('tele-battery')).evaluate().isNotEmpty);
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
    adminTest('the radio drops on the Settings page: back to the repeater page with the reason and Log in', (tester) async {
      final d = await openDash(tester);
      await tester.ensureVisible(find.byKey(const Key('row-settings')));
      await tester.tap(find.byKey(const Key('row-settings')));
      await frames(tester);
      expect(find.byKey(const Key('subpage-settings')), findsOneWidget);
      await tester.runAsync(() => d.rig.link.close());
      await tester.tap(find.byKey(const Key('section-identity')));
      await pumpUntil(tester, () => d.c.stage == AdminStage.login);
      await frames(tester);
      await frames(tester);
      expect(find.byKey(const Key('subpage-settings')), findsNothing);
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

    adminTest('the Settings page reboots with the same one question as the repeater page', (tester) async {
      final d = await openDash(tester);
      await tester.ensureVisible(find.byKey(const Key('row-settings')));
      await tester.tap(find.byKey(const Key('row-settings')));
      await frames(tester);
      await tester.ensureVisible(find.byKey(const Key('reboot-tile')));
      await tester.tap(find.byKey(const Key('reboot-tile')));
      await frames(tester);
      expect(find.byKey(const Key('typed-confirm')), findsNothing);
      await tester.tap(find.byKey(const Key('dash-reboot-confirm')));
      await pumpUntil(tester, () => d.rig.rep.rebootCount > 0);
      expect(d.rig.rep.rebootCount, 1);
    });

    adminTest('Sync clock on a repeater that is ahead offers the restart that sets it back, and does both', (tester) async {
      final d = await openDash(tester);
      d.rig.rep.clockOffsetSecs = 900;
      await tester.ensureVisible(find.byKey(const Key('act-sync-clock')));
      await tester.tap(find.byKey(const Key('act-sync-clock')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('act-sync-clock-confirm')));
      await pumpUntil(tester, () => find.byKey(const Key('act-clock-back-confirm')).evaluate().isNotEmpty);
      await frames(tester);
      expect(d.rig.rep.rebootCount, 0, reason: 'asked first');
      await tester.tap(find.byKey(const Key('act-clock-back-confirm')));
      await pumpUntil(tester, () => d.rig.rep.rebootCount == 1 && d.rig.rep.clockOffsetSecs.abs() < 5);
      expect(d.rig.rep.clockOffsetSecs.abs(), lessThan(5));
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

bool _loading(WidgetTester t) => false;

String _plain(WidgetTester t, String key) => t.widget<Text>(find.byKey(Key(key))).textSpan!.toPlainText();
