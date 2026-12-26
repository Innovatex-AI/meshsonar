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
    KnownPlace Function(String)? places,
    Listenable? radioChanges,
    void Function(BuildContext)? connectRadio,
    void Function(FakeAdminRepeater)? setup}) async {
  sizeScreen(tester, w: w, h: h);
  final store = ChatStore.inMemory();
  addTearDown(store.close);
  final rig = (await tester.runAsync(() => makeRig(setup: setup, history: store.statsHistory, readings: readings, gateByFirmware: gate, placeForPrefix: places, radioChanges: radioChanges, connectRadio: connectRadio)))!;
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
      expect(find.byKey(const Key('v-battery')), findsNothing);
      expect(d.c.snapshot?.clock, isNotNull, reason: 'the clock comes free with the login answer');
      await tester.tap(find.byKey(const Key('request-status')));
      await pumpUntilFound(tester, find.byKey(const Key('v-battery')));
      expect(_text(tester, 'v-battery'), endsWith('% / 3.86 V'));
      expect(_text(tester, 'v-noise'), '-108 dBm');
      expect(d.rig.rep.received.length, cli, reason: 'status is one binary request, no command line');
      await refresh(tester, d.rig, 'status');
      expect(find.byKey(const Key('status-problem')), findsNothing);
    });

    test('every readable setting has a place: on Settings, on its own page, or under More settings', () async {
      final rig = await makeRig();
      final c = rig.controller;
      await c.login('secret');
      const placed = {'name', 'radio', 'owner.info', 'advert.interval', 'flood.advert.interval', 'lat', 'lon', 'path.hash.mode', 'repeat'};
      final more = {for (final d in c.section('advanced')) d.key};
      expect(more.intersection(placed), isEmpty);
      expect({...placed, ...more}, {for (final d in repeaterSettings) if (!d.secret && d.getCommand != null && d.key != 'allow.read.only') d.key});
      await rig.link.close();
    });

    adminTest('a guest sees Status and Guest tools, no settings and no factory password warning', (tester) async {
      await openDash(tester, password: 'guest');
      expect(find.byKey(const Key('role-guest')), findsOneWidget);
      expect(find.byKey(const Key('v-battery')), findsOneWidget);
      expect(find.byKey(const Key('tab-guest')), findsOneWidget);
      expect(find.byKey(const Key('admin-settings')), findsNothing);
      expect(find.byKey(const Key('factory-nag')), findsNothing);
    });
  });

  group('firmware gating', () {
    adminTest('Neighbours hide below remote level 2 and show from 2', (tester) async {
      await openDash(tester, level: 1);
      await tapTab(tester, 'settings');
      expect(find.byKey(const Key('tool-neighbours')), findsNothing);
    });

    adminTest('Neighbours show at level 2', (tester) async {
      await openDash(tester, level: 2);
      await tapTab(tester, 'settings');
      expect(find.byKey(const Key('tool-neighbours')), findsOneWidget);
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

  group('status rows and truncated blocks', () {
    adminTest('STATUS rows come from the 56-byte struct', (tester) async {
      await openDash(tester);
      for (final (k, v) in [
        ('received', 'Total: 1,165'), ('sent', 'Total: 604'), ('rssi', '-103 dBm'), ('snr', '-3.0 dB'), ('dups', '402'), //
      ]) {
        expect(_text(tester, 'v-$k'), contains(v), reason: k);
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

  group('menu and session', () {
    adminTest('Reset path forgets the saved path', (tester) async {
      var resets = 0;
      await openDash(tester, resetRoute: () async => resets++);
      await tapKey(tester, 'admin-menu');
      await tester.tap(find.byKey(const Key('menu-reset-path')));
      await frames(tester);
      expect(resets, 1);
    });

    adminTest('leaving logs out', (tester) async {
      final d = await openDash(tester, owns: true);
      final key = d.c.session.keyHex;
      AdminSessions.set(key, const RemoteLogin(isAdmin: true));
      await tester.pumpWidget(const SizedBox());
      await pumpUntil(tester, () => !d.c.session.loggedIn);
      expect(d.c.session.loggedIn, isFalse);
      expect(AdminSessions.of(key), isNull);
    });

    adminTest('an admin on the factory password is warned, and Change opens the password page', (tester) async {
      await openDash(tester, password: 'password', setup: (r) => r.adminPassword = 'password');
      expect(find.byKey(const Key('factory-nag')), findsOneWidget);
      await tester.tap(find.byKey(const Key('factory-nag-change')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('new-password')), findsOneWidget);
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
      final d = await openDash(tester, readings: readings);
      await settle(tester);
      expect(sent.single['batteryMv'], 3860, reason: 'the status answer');
      await openTool(tester, d.rig, 'telemetry');
      await settle(tester);
      expect(sent.last, containsPair('tempC', 45.0));
      expect(find.text('Battery type: Li-ion / LiPo'), findsOneWidget);
      expect(find.text("Your readings show on this repeater's MeshSonar page."), findsOneWidget);
      await tester.tap(find.byKey(const Key('tele-battery-type')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('tele-type-lifepo4')));
      await frames(tester);
      await settle(tester);
      expect(find.text('Battery type: LiFePO4'), findsOneWidget);
      expect(sent.last['battery'], 'lifepo4');
    });
  });

  group('a login that ends or changes while a page is open', () {
    adminTest('the radio drops on a page under Settings: back to the repeater page with the reason and Log in', (tester) async {
      final d = await openDash(tester);
      await openTool(tester, d.rig, 'more');
      expect(find.text('More settings'), findsOneWidget);
      await tester.runAsync(() => d.rig.link.close());
      await tester.tap(find.byKey(const Key('refresh-setting:txdelay')));
      await pumpUntil(tester, () => d.c.stage == AdminStage.login);
      await frames(tester);
      await frames(tester);
      expect(find.byKey(const Key('refresh-setting:txdelay')), findsNothing);
      expect(find.byKey(const Key('repeater-login')), findsOneWidget);
      expect(find.textContaining('Your radio disconnected'), findsOneWidget);
    });

    adminTest('the radio drops: the page says so at once and connects it; back again, it goes on without a login', (tester) async {
      final radio = ValueNotifier(0);
      addTearDown(radio.dispose);
      var opened = 0;
      final d = await openDash(tester, radioChanges: radio, connectRadio: (_) => opened++);
      expect(find.byKey(const Key('role-admin')), findsOneWidget);
      d.rig.radio.drop();
      radio.value++;
      await tester.pump();
      expect(find.byKey(const Key('role-admin')), findsNothing);
      expect(find.text('Your radio disconnected.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('radio-connect')));
      expect(opened, 1);
      await tester.runAsync(d.rig.reconnect);
      radio.value++;
      await tester.pump();
      expect(find.byKey(const Key('radio-down')), findsNothing);
      expect(find.byKey(const Key('role-admin')), findsOneWidget);
      await refresh(tester, d.rig, 'status');
      expect(d.c.stage, AdminStage.ready);
      expect(find.byKey(const Key('status-problem')), findsNothing);
    });

    adminTest('asked while the radio is away: the login offers to connect it, and Log in when it is back', (tester) async {
      final radio = ValueNotifier(0);
      addTearDown(radio.dispose);
      var opened = 0;
      final d = await openDash(tester, status: false, radioChanges: radio, connectRadio: (_) => opened++);
      d.rig.radio.drop();
      radio.value++;
      await tester.pump();
      await tester.tap(find.byKey(const Key('request-status')));
      await pumpUntilFound(tester, find.byKey(const Key('login-connect')));
      expect(find.byKey(const Key('login-go')), findsNothing);
      await tester.tap(find.byKey(const Key('login-connect')));
      expect(opened, 1);
      await tester.runAsync(d.rig.reconnect);
      radio.value++;
      await tester.pump();
      expect(find.text('Your radio is back. Log in again.'), findsOneWidget);
      expect(find.byKey(const Key('login-go')), findsOneWidget);
    });

    adminTest('Sync clock on a repeater that is ahead offers the restart that sets it back, and does both', (tester) async {
      final d = await openDash(tester, setup: (r) => r.clockOffsetSecs = 900);
      await tapTab(tester, 'settings');
      await tester.ensureVisible(find.byKey(const Key('tool-clock')));
      await tester.tap(find.byKey(const Key('tool-clock')));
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
      await tester.ensureVisible(find.byKey(const Key('tool-clock')));
      await tester.tap(find.byKey(const Key('tool-clock')));
      await pumpUntilFound(tester, find.text('The clock is already right.'));
      expect(find.text('The clock is already right.'), findsOneWidget);
      expect(find.byKey(const Key('act-clock-back-confirm')), findsNothing);
      expect(d.rig.rep.rebootCount, 0);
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
