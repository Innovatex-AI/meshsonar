// How much there is on the Layers sheet, the Map guide and the Drive report on a phone (390 x 844), as each opens. The limits
// keep them from filling up again (the owner found them too much, build 139).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/drive_context.dart';
import 'package:meshsonar/core/map_prefs.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/drive/drive_map_model.dart';
import 'package:meshsonar/ui/map/active_map_definition.dart';
import 'package:meshsonar/ui/map/layers/layers_sheet.dart';
import 'package:meshsonar/ui/map/legend_sheet.dart';
import 'package:meshsonar/ui/report/drive_report_screen.dart';

import '../support/page_count.dart';
import 'drive_weather_test.dart' show WeatherHarness, ready, t0;

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

/// A drive with radio readings, phone and radio context, and weather: the fullest report.
WeatherHarness _fullDrive() {
  final h = WeatherHarness()..approveKey();
  h.cache.items = const [RepeaterRef(key: 'a1b2c3d4', name: 'Westerville North', lat: 40.1, lon: -82.93), RepeaterRef(key: 'c3d4e5f6', name: 'Alum Creek', lat: 40.12, lon: -82.95)];
  h.store.seed(DriveSession(id: 'd1', startedAt: t0, endedAt: t0.add(const Duration(minutes: 90))), [
    for (var i = 0; i < 6; i++)
      DrivePing(
        id: 'n$i',
        ts: t0.add(Duration(minutes: i * 15)),
        lat: 40.1 + i * 0.01,
        lon: -82.93,
        echoes: i == 4 ? const [] : [Echo(repeater: i.isEven ? 'a1b2' : 'c3d4', snrDb: 9.0 - i * 2, rssiDbm: -80.0 - i, hops: 1)],
        noiseFloorDbm: -108.0 + i,
        txDbm: 22,
        speedMps: 5.0 * i,
        gpsAccuracyM: 5,
      ),
  ], syncedFirst: 6);
  for (var i = 0; i < 6; i++) {
    h.store.ctx.appendPingContext('d1', 'n$i', PingContext(altM: 250.0 + i, altAccM: 4));
  }
  h.store.ctx.appendSamples('d1', [
    for (var i = 0; i < 4; i++) ...[
      DriveSample(ts: t0.add(Duration(minutes: i * 20)), src: SampleSource.phone, battPct: 82 - i * 3, pressureHpa: 1014.0 - i),
      DriveSample(ts: t0.add(Duration(minutes: i * 20 + 1)), src: SampleSource.radio, battMv: 4100 - i * 20, uptimeS: 1000 + i * 1200, errFlags: 0, txAirS: 10 + i, rxAirS: 20 + 2 * i,
          pkts: PacketCounters(recv: 100 + 10 * i, sent: 5 + i, floodTx: 5 + i, directTx: 0, floodRx: 90 + 10 * i, directRx: 10), storageUsedKb: 120, storageTotalKb: 1984, mcuTempC: 24.0 + 3 * i),
    ],
  ]);
  h.store.ctx.writeSessionContext('d1', SessionContext(device: DeviceDetails(os: 'ios', osVersion: '27.2', model: 'iPhone19,2'), companionExt: CompanionDetails(model: 'Heltec V4', maxTxDbm: 22)));
  return h;
}

Future<void> _openReport(WidgetTester t) async {
  _phone(t);
  final h = _fullDrive();
  await h.state.init();
  h.weather.script = (_, _) async => ready();
  h.weather.siteConfigResult = const SiteConfig(region: RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com'), capabilities: {'driveEnv'});
  await h.state.refreshSiteConfig();
  await t.pumpWidget(MeshSonarApp(state: h.state));
  await t.pump();
  openDriveReport(t.element(find.byType(Scaffold).first), 'd1');
  await t.pumpAndSettle();
}

void main() {
  setUp(() => ActiveMapDefinition.debugSet());
  tearDown(() => ActiveMapDefinition.debugSet());

  testWidgets('Layers sheet: few rows per tab, and every folded switch is one tap away', (t) async {
    _phone(t);
    final h = WeatherHarness();
    await h.state.init();
    h.weather.siteConfigResult = const SiteConfig(region: RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com'), capabilities: {'coverageV2', 'coverageHeard'});
    await h.state.refreshSiteConfig();
    final model = DriveMapModel(h.state, prefs: MapPrefs());
    addTearDown(model.dispose);
    await t.pumpWidget(AppScope(state: h.state, child: MaterialApp(theme: meshSonarTheme(Brightness.dark), home: Scaffold(body: SafeArea(child: MapLayersSheet(model: model))))));
    // A switch row counts twice (the row and its switch).
    for (final (tab, controls, words) in [('layers', 38, 95), ('filters', 17, 40), ('style', 25, 75)]) {
      await t.tap(find.byKey(Key('layers-tab-$tab')));
      await t.pump(const Duration(milliseconds: 400));
      final n = await countPage(t);
      expect(n.controls, lessThanOrEqualTo(controls), reason: tab);
      expect(n.words, lessThanOrEqualTo(words), reason: tab);
    }
    final list = find.descendant(of: find.byKey(const Key('layers-sheet')), matching: find.byType(Scrollable)).first;
    for (final (tab, fold, inside) in [
      ('layers', 'layers-more-coverage-toggle', ['layer-heardcells', 'layer-redundancy']),
      ('layers', 'layers-more-repeaters-toggle', ['layer-estimated', 'layer-links', 'layer-snrlinks']),
      ('style', 'map-look-names-toggle', ['map-look-style', 'map-look-font', 'map-look-ink']),
    ]) {
      await t.tap(find.byKey(Key('layers-tab-$tab')));
      await t.pump(const Duration(milliseconds: 400));
      await t.scrollUntilVisible(find.byKey(Key(fold)), 100, scrollable: list);
      await t.ensureVisible(find.byKey(Key(fold)));
      await t.pump(const Duration(milliseconds: 400));
      for (final k in inside) {
        expect(find.byKey(Key(k), skipOffstage: false), findsNothing, reason: '$k is folded');
      }
      await t.tap(find.byKey(Key(fold)));
      await t.pump(const Duration(milliseconds: 400));
      for (final k in inside) {
        await t.scrollUntilVisible(find.byKey(Key(k)), 100, scrollable: list);
      }
    }
  });

  testWidgets('Map guide: under 280 words', (t) async {
    _phone(t);
    await t.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: Scaffold(body: MapLegendSheet(coverageV2: true, onDone: () {}))));
    await t.pumpAndSettle();
    final n = await countPage(t);
    expect(n.words, lessThan(280));
    expect(n.controls, lessThanOrEqualTo(7));
  });

  testWidgets('Drive report: under 380 words for the fullest drive, charts closed', (t) async {
    await _openReport(t);
    final n = await countPage(t);
    expect(n.words, lessThan(380));
    expect(n.controls, lessThanOrEqualTo(45));
  });
}
