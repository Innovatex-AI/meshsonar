// Stream 7 WP4 UI: the version-2 disclosure (every category, its own switch, Continue / Turn all off, shown once to
// people who only saw the packet-header sheet), the per-category switches in Settings > Privacy & data sharing (on asks
// first; off stops at once and offers to delete what is saved on this phone, since nothing of it left the phone), the
// honest unavailable states (no barometer, weather not available yet), and the context section of the drive report.
import 'toast_test_kit.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/app/drive_context_hook.dart' show collectionDisclosureVersion;
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/data_categories.dart' as core;
import 'package:meshsonar/core/drive_context.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/core/phone_sensors.dart';
import 'package:meshsonar/core/units.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/onboarding/ui_prefs.dart';
import 'package:meshsonar/ui/report/drive_report_screen.dart';
import 'package:meshsonar/ui/settings/data_sharing.dart';
import 'package:meshsonar/ui/settings/privacy_section.dart' show driveDataLine;

import 'fakes.dart';
import 'settings_test_kit.dart';

final t0 = DateTime.utc(2026, 10, 16, 18);

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('ms_collect_ui_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  // Build 83: there is no disclosure sheet. Someone upgrading who never saw it gets no sheet; the Sharing switches
  // alone decide, and the app marks the old flag so nothing waits on it.
  testWidgetsT('no disclosure sheet on upgrade; the flag is marked and the switches decide', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    await h.state.init();
    final prefs = UiPrefs(seen: true, telemetryDisclosed: false);
    attachUiPrefs(h.state, prefs);
    await tester.pumpWidget(MeshSonarApp(state: h.state));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('telemetry-sheet')), findsNothing);
    expect(prefs.telemetryDisclosed, isTrue);
    expect(h.state.collectionOn(core.CategoryId.motion), isTrue);
  });

  group('registry', () {
    test('every core category has exactly one Settings entry, in disclosure order, all opt-out', () {
      expect(dataCategories.map((c) => c.coreId), core.dataCategories.map((c) => c.id));
      expect(telemetryCategory.toggleKey, 'telemetry-toggle', reason: 'existing key kept');
      for (final c in dataCategories) {
        expect(c.isOn(const Settings()), isTrue, reason: '${c.id} is on by default');
        final off = c.set(const Settings(), false);
        expect(c.isOn(off), isFalse, reason: c.id);
        for (final other in dataCategories.where((x) => x != c)) {
          expect(other.isOn(off), isTrue, reason: 'turning ${c.id} off leaves ${other.id} alone');
        }
        expect(c.title, core.dataCategory(c.coreId)!.title);
        if (c != telemetryCategory) expect(c.summary, core.dataCategory(c.coreId)!.disclosure);
      }
    });

    test('drive-context categories say nothing has left the phone; only packet headers has a server erase', () {
      for (final c in driveContextCategories) {
        expect(c.eraseFromServer, isNull, reason: '${c.id}: no server endpoint exists');
        if (c.coreId != core.CategoryId.weather) {
          expect(c.localOnly, isTrue);
          expect(c.offEffect, contains('Nothing of it has left this phone'));
          expect(c.destination, contains('Not uploaded'));
        }
      }
      expect(telemetryCategory.eraseFromServer, isNotNull);
    });
  });

  group('versioned disclosure flag', () {
    test('someone who saw only the v1 sheet sees the current sheet once; headers keep their consent', () async {
      final f = File('${tmp.path}/ui_prefs.json')..writeAsStringSync(jsonEncode({'onboarding_seen': true, 'telemetry_disclosed': true}));
      final p = FileUiPrefs(f);
      await p.load();
      expect(p.packetHeadersDisclosed, isTrue);
      expect(p.disclosedVersion, 1);
      expect(p.telemetryDisclosed, isFalse, reason: 'the app shell opens the current sheet');
      await p.markTelemetryDisclosed();
      final j = jsonDecode(f.readAsStringSync()) as Map;
      expect(j['collection_disclosed_v'], 3);
      expect(j['telemetry_disclosed'], isTrue);
      final again = FileUiPrefs(f);
      await again.load();
      expect(again.telemetryDisclosed, isTrue, reason: 'shown once');
    });

    test('0.38: someone who saw the v2 sheet sees the rewritten observer sheet (v3) once', () async {
      expect(collectionDisclosureVersion, 3);
      final f = File('${tmp.path}/ui_prefs_v2.json')
        ..writeAsStringSync(jsonEncode({'onboarding_seen': true, 'telemetry_disclosed': true, 'collection_disclosed_v': 2}));
      final p = FileUiPrefs(f);
      await p.load();
      expect(p.telemetryDisclosed, isFalse, reason: 'the observer text changed: shown again');
      await p.markTelemetryDisclosed();
      final again = FileUiPrefs(f);
      await again.load();
      expect(again.telemetryDisclosed, isTrue, reason: 'shown once');
    });

    test('the observer disclosure: radio connected + app open, public packets only, no Home observer, no own-ping contradiction', () {
      expect(telemetryCategory.disclosureLead, contains('Whenever your radio is connected and the app is open'));
      expect(telemetryCategory.disclosureLead, contains('public packets only'));
      expect(telemetryCategory.title, 'Share with MeshSonar');
      final all = [telemetryCategory.summary, telemetryCategory.disclosureLead, ...telemetryCategory.shared, ...telemetryCategory.neverShared]
          .join(' ')
          .toLowerCase();
      expect(all, isNot(contains('home')));
      // The repeats of your own pings ARE shared (marked as yours): "Never shared" must not say they are not.
      expect(telemetryCategory.shared.any((x) => x.contains('repeats of your own pings')), isTrue);
      expect(telemetryCategory.neverShared.any((x) => x.contains('their echoes')), isFalse);
      expect(telemetryCategory.neverShared.join(' '), contains('MQTT feed'));
      // No promise of background coverage beyond what iOS allows.
      expect(telemetryCategory.destination, contains('while the phone keeps it running'));
    });

    test('a fresh install has seen nothing', () async {
      final p = FileUiPrefs(File('${tmp.path}/none.json'));
      await p.load();
      expect(p.telemetryDisclosed, isFalse);
      expect(p.packetHeadersDisclosed, isFalse);
    });
  });

  group('Settings switches', () {
    Future<DiskHarness> open(WidgetTester tester, {void Function(DiskHarness h)? setup}) async {
      useTallScreen(tester);
      final h = DiskHarness(tmp);
      h.approveKey();
      setup?.call(h);
      await h.pumpDiskApp(tester);
      await openSettingsTab(tester);
      return h;
    }

    void seedContext(Harness h) {
      final s = DriveSession(id: 'd1', startedAt: t0, endedAt: t0.add(const Duration(minutes: 5)));
      h.store.seed(s, [DrivePing(id: 'p1', ts: t0, lat: 40.1, lon: -82.9)]);
      h.store.ctx.appendPingContext('d1', 'p1', PingContext(altM: 250, altAccM: 5, pressureHpa: 990));
      h.store.ctx.appendSamples('d1', [DriveSample(ts: t0, src: SampleSource.phone, battPct: 60, pressureHpa: 990)]);
    }

    testWidgetsT('one switch per category, each with its exact sentence', (tester) async {
      await open(tester);
      // Build 76: the master switch is on the first level of Sharing & privacy with one short line; the seven drive-data
      // switches are on the page "Drive data", each with what it records in a few words. The exact, whole
      // sentence of every category is on "What MeshSonar shares" (the last row of that page).
      for (final c in dataCategories) {
        await showSetting(tester, c.toggleKey);
        final sw = find.byKey(Key(c.toggleKey));
        expect(tester.widget<SwitchListTile>(sw).value, isTrue, reason: c.id);
        expect(find.descendant(of: sw, matching: find.text(c.title)), findsOneWidget, reason: c.id);
        if (identical(c, telemetryCategory)) {
          expect(find.byKey(const Key('settings-page-sharing')), findsNothing, reason: 'the master switch is on the first level');
          expect(find.descendant(of: sw, matching: find.text('On: the public packets your radio hears go to the live map.')), findsOneWidget);
        } else {
          expect(find.descendant(of: find.byKey(const Key('settings-page-sharing')), matching: sw), findsOneWidget, reason: c.id);
          expect(find.descendant(of: sw, matching: find.textContaining(driveDataLine(c))), findsOneWidget, reason: c.id);
          expect(driveDataLine(c), isNot(c.summary), reason: '${c.id}: short, without the title again');
        }
      }
      await showSetting(tester, 'privacy-what-shared');
      await tester.tap(find.byKey(const Key('privacy-what-shared')));
      await tester.pumpAndSettle();
      final page = find.byKey(const Key('what-shared-screen'));
      final scroll = find.descendant(of: page, matching: find.byType(Scrollable)).first;
      for (final c in dataCategories) {
        final fold = find.descendant(of: find.byKey(Key('what-shared-${c.id}')), matching: find.byType(ListTile)).first;
        await tester.ensureVisible(fold);
        await tester.pumpAndSettle();
        await tester.tap(fold);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text(c.disclosureLead), 200, scrollable: scroll);
        expect(find.descendant(of: page, matching: find.text(c.disclosureLead)), findsOneWidget, reason: '${c.id}: its exact sentence');
        if (!identical(c, telemetryCategory)) expect(c.disclosureLead, c.summary, reason: '${c.id}: one sentence, one source');
      }
    });

    testWidgetsT('off: stops at once, says nothing left the phone, Delete strips it from the drives here', (tester) async {
      final h = await open(tester, setup: seedContext);
      await showSetting(tester, 'collect-motion-toggle');
      await tester.tap(find.byKey(const Key('collect-motion-toggle')));
      await tester.pumpAndSettle();
      expect(h.state.settings.collectionOff, {'motion'}, reason: 'off before any question');
      expect(find.byKey(const Key('motion-local-dialog')), findsOneWidget);
      expect(find.textContaining('Nothing of it has left this phone'), findsOneWidget);
      expect(find.byKey(const Key('telemetry-erase-dialog')), findsNothing);
      await tester.tap(find.byKey(const Key('motion-local-delete')));
      await settleIo(tester, until: () => h.store.ctx.ctxBySession['d1']?['p1']?.altM == null);
      final ctx = h.store.ctx.ctxBySession['d1']!['p1']!;
      expect(ctx.altM, isNull);
      expect(ctx.pressureHpa, 990, reason: 'other categories stay');
      expect(find.text('Deleted the motion and altitude data from 1 drive on this phone.'), findsOneWidget);
      expect(h.tele.deletes, 0, reason: 'no server call for a category that never left the phone');
    });

    testWidgetsT('off and Keep leaves what is saved on the phone', (tester) async {
      final h = await open(tester, setup: seedContext);
      await showSetting(tester, 'collect-phone_battery-toggle');
      await tester.tap(find.byKey(const Key('collect-phone_battery-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('phone_battery-local-keep')));
      await tester.pumpAndSettle();
      expect(h.store.ctx.samplesBySession['d1']!.single.battPct, 60);
      expect(h.state.settings.collectionOn('phone_battery'), isFalse);
      expect(find.textContaining('Off: nothing is collected.'), findsOneWidget);
    });

    testWidgetsT('on is one tap with no dialog: the toast says where it goes; Undo turns it back off', (tester) async {
      final h = await open(tester, setup: (h) => h.settings.saved = h.settings.saved.withCollection('device', false));
      await showSetting(tester, 'collect-device-toggle');
      await tester.tap(find.byKey(const Key('collect-device-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('device-on-dialog')), findsNothing);
      expect(h.state.settings.collectionOn('device'), isTrue);
      expect(h.settings.saved.toJson().containsKey('collection_off'), isFalse);
      expect(find.text('Phone and app details is on. ${contextDestinationLine(h.state)}'), findsOneWidget, reason: 'one line, not the whole policy');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(h.state.settings.collectionOn('device'), isFalse);
    });

    testWidgetsT('honest states: no barometer support, weather not available yet', (tester) async {
      await open(tester);
      await showSetting(tester, 'collect-barometer-toggle');
      expect(find.textContaining('no barometer support'), findsOneWidget);
      await showSetting(tester, 'collect-weather-toggle');
      expect(find.textContaining('Not available yet on this server: it does not look up weather'), findsOneWidget);
    });

    testWidgetsT('a barometer that gave nothing on the last drive says so', (tester) async {
      final h = Harness()..barometer = FakeBarometer(fail: true);
      useTallScreen(tester);
      await h.state.init();
      await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
      await h.state.startDrive();
      await tester.pump();
      await h.state.stopDrive();
      expect(h.state.barometerStatus, SensorStatus.unavailable);
      await h.pumpApp(tester);
      await tester.pumpAndSettle();
      await openSettingsTab(tester);
      await showSetting(tester, 'collect-barometer-toggle');
      expect(find.textContaining('This phone has no barometer'), findsOneWidget);
    });
  });

  group('drive report context section', () {
    Harness seeded({UnitsPreference units = UnitsPreference.metric}) {
      final h = Harness();
      h.settings.saved = h.settings.saved.copyWith(units: units);
      final pings = [
        for (var i = 0; i < 4; i++) DrivePing(id: 'p$i', ts: t0.add(Duration(minutes: i)), lat: 40.1, lon: -82.9),
      ];
      h.store.seed(DriveSession(id: 'd1', startedAt: t0, endedAt: t0.add(const Duration(minutes: 5))), pings);
      for (var i = 0; i < 4; i++) {
        h.store.ctx.appendPingContext('d1', 'p$i', PingContext(altM: 250.0 + i, altAccM: 4));
      }
      h.store.ctx.appendSamples('d1', [
        for (var i = 0; i < 4; i++) ...[
          DriveSample(ts: t0.add(Duration(minutes: i)), src: SampleSource.phone, pressureHpa: 990.0 + i, battPct: 70 - i),
          DriveSample(
            ts: t0.add(Duration(minutes: i)),
            src: SampleSource.radio,
            battMv: 4000 - i,
            uptimeS: 1000 + 60 * i,
            errFlags: i == 3 ? 2 : 0,
            txAirS: 10 + i,
            rxAirS: 20 + 2 * i,
            pkts: PacketCounters(recv: 100 + 10 * i, sent: 5 + i, floodTx: 5 + i, directTx: 0, floodRx: 90 + 10 * i, directRx: 10),
            storageUsedKb: 120,
            storageTotalKb: 1984,
            mcuTempC: 24.0 + 3 * i,
          ),
        ],
      ]);
      h.store.ctx.writeSessionContext('d1',
          SessionContext(device: DeviceDetails(os: 'ios', osVersion: '18.6', model: 'iPhone15,2'), companionExt: CompanionDetails(model: 'Heltec V4', maxTxDbm: 22)));
      return h;
    }

    Finder list() => find.descendant(of: find.byKey(const Key('report-list')), matching: find.byType(Scrollable)).first;

    Future<void> openReport(WidgetTester tester, Harness h, String id) async {
      useTallScreen(tester);
      await h.pumpApp(tester);
      openDriveReport(tester.element(find.byType(Scaffold).first), id);
      await tester.pumpAndSettle();
    }

    /// Each reading is one line that opens its chart.
    Future<void> openRow(WidgetTester tester, String id) async {
      final row = find.byKey(Key('context-row-$id'));
      await tester.scrollUntilVisible(row, 300, scrollable: list());
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    testWidgetsT('pressure, altitude, batteries and radio counters, through Units', (tester) async {
      final h = seeded(units: UnitsPreference.imperial);
      await openReport(tester, h, 'd1');
      await tester.scrollUntilVisible(find.byKey(const Key('report-context')), 300, scrollable: list());
      expect(find.byKey(const Key('chart-ctx-pressure')), findsNothing, reason: 'closed until asked for');
      await openRow(tester, 'pressure');
      await tester.scrollUntilVisible(find.byKey(const Key('chart-ctx-pressure')), 300, scrollable: list());
      expect(find.text('Air pressure (inHg), phone barometer'), findsOneWidget);
      expect(find.textContaining('cabin pressure'), findsOneWidget);
      await openRow(tester, 'altitude');
      await tester.scrollUntilVisible(find.byKey(const Key('chart-ctx-altitude')), 300, scrollable: list());
      expect(find.text('GPS altitude (ft)'), findsOneWidget);
      await openRow(tester, 'radio-battery');
      await tester.scrollUntilVisible(find.byKey(const Key('chart-ctx-radio-battery')), 300, scrollable: list());
      await openRow(tester, 'radio-temp');
      expect(find.text('Radio chip temperature (°F)'), findsOneWidget);
      await openRow(tester, 'temp-bands');
      expect(find.byKey(const Key('chart-ctx-temp-bands')), findsOneWidget);
      expect(find.text('Noise floor and SNR by radio temperature'), findsOneWidget);
      expect(find.textContaining('the radio reported an error'), findsOneWidget, reason: 'an error is said on the closed line');
      await openRow(tester, 'details');
      await tester.scrollUntilVisible(find.byKey(const Key('ctx-err-flags')), 300, scrollable: list());
      expect(tester.widget<Text>(find.byKey(const Key('ctx-err-flags'))).data, 'channel-activity check (CAD) timed out');
      expect(tester.widget<Text>(find.byKey(const Key('ctx-packets'))).data, '3 sent, 30 heard');
      expect(tester.widget<Text>(find.byKey(const Key('ctx-storage'))).data, '120 of 1984 KB');
      expect(tester.widget<Text>(find.byKey(const Key('ctx-airtime'))).data, '5.0%');
      expect(tester.widget<Text>(find.byKey(const Key('ctx-device'))).data, 'iPhone, iOS 18.6');
      expect(find.textContaining('not how busy the channel was'), findsOneWidget);
    });

    testWidgetsT('a drive without context says so', (tester) async {
      final h = Harness();
      h.store.seed(DriveSession(id: 'old', startedAt: t0, endedAt: t0.add(const Duration(minutes: 1))),
          [DrivePing(id: 'x', ts: t0, lat: 40.1, lon: -82.9)]);
      await openReport(tester, h, 'old');
      await tester.scrollUntilVisible(find.byKey(const Key('report-context-none')), 300, scrollable: list());
      expect(find.byKey(const Key('report-context-none')), findsOneWidget);
    });

    testWidgetsT('a drive without context names the categories that are off', (tester) async {
      final h = Harness();
      h.settings.saved = h.settings.saved.withCollection('barometer', false).withCollection('motion', false);
      h.store.seed(DriveSession(id: 'old', startedAt: t0, endedAt: t0.add(const Duration(minutes: 1))),
          [DrivePing(id: 'x', ts: t0, lat: 40.1, lon: -82.9)]);
      await openReport(tester, h, 'old');
      await tester.scrollUntilVisible(find.byKey(const Key('report-context-none')), 300, scrollable: list());
      final t = tester.widget<Text>(find.byKey(const Key('report-context-none'))).data!;
      expect(t, contains('What is shared:'));
      expect(t, contains('Motion and altitude'));
    });
  });
}
