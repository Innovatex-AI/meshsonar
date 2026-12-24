// Shared helpers for the Settings restructure tests (stream 6): a harness with real on-disk caches in a temp folder,
// a telemetry-capable client, and scrolling helpers for the settings list.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/services.dart';
import 'package:meshsonar/core/region_cache.dart';
import 'package:meshsonar/core/repeater_directory.dart';
import 'package:meshsonar/core/telemetry_uploader.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/settings/settings_index.dart';
import 'package:meshsonar/ui/settings/settings_kit.dart' show SettingsFold;
import 'package:meshsonar/ui/settings/settings_pages.dart';
import 'package:meshsonar/ui/settings_screen.dart' show SettingsSectionScreen;

import 'fakes.dart';
import '../support/real_io.dart';

Finder get settingsList =>
    find.descendant(of: find.byKey(const Key('settings-list')), matching: find.byType(Scrollable)).first;

/// The Settings page (one level down, build 76) that holds the row with widget key [key]; null = on the first level.
String? settingsPageOfKey(String key) {
  for (final e in settingsEntries) {
    if (e.id == key) return e.page;
  }
  if (key.startsWith('battery-mode')) return null;
  for (final (prefix, page) in const [
    ('battery-', 'battery'),
    ('meshtrack-', 'meshtrack'),
    ('collect-', 'sharing'),
    ('mqtt-', 'observer'),
    ('observer-status', 'observer'),
    ('telemetry-location', 'observer'),
    ('telemetry-erase', 'observer'),
    ('storage-', 'storage-items'),
    ('unit-', 'units'),
    ('profile-', 'profile'),
    ('site-', 'account-advanced'),
    ('key-', 'account-advanced'), // the upload key rows moved under Account › Advanced (build 129)
    ('auto-sync', 'uploads'),
    ('sync-', 'uploads'),
    ('diagnostics-power', 'diagnostics-advanced'),
    ('power-counter', 'diagnostics-advanced'),
    ('ble-diagnostics', 'diagnostics-advanced'),
    ('claim-', 'claims'),
    ('ping-preview', 'driving-advanced'),
    ('wardrive-counters', 'driving-advanced'),
    ('listen-window', 'driving-advanced'),
    ('interval', 'driving-advanced'), // ping timing is under Advanced ping settings
    ('min-distance', 'driving-advanced'),
    ('flood-every', 'driving-advanced'),
    // Build 77
    ('heard-hold', 'driving-advanced'),
    ('channel', 'driving-advanced'),
    ('upload-when', 'uploads'),
    ('upload-while-driving', 'uploads'),
    ('delivery-', 'delivery'),
    ('claims-', 'claims'),
  ]) {
    if (key.startsWith(prefix)) return page;
  }
  return null;
}

/// Opens Settings page [id] from the first level (going back first when another page is open).
Future<void> openSettingsPageRow(WidgetTester tester, String id) async {
  if (find.byKey(Key('settings-page-$id')).evaluate().isNotEmpty) return;
  if (find.byType(SettingsPageScreen).evaluate().isNotEmpty) {
    await tester.pageBack();
    await tester.pumpAndSettle();
  }
  await openSettingsSectionFor(tester, id == 'units' ? 'units-per-quantity' : 'page-$id');
  // The units page opens from a button in the Units row, not from a row of its own.
  final row = find.byKey(Key(id == 'units' ? 'units-per-quantity' : 'page-$id'));
  await tester.scrollUntilVisible(row, 200, scrollable: settingsList);
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

/// Back from a Settings page to the first level (no-op when none is open).
Future<void> closeSettingsPage(WidgetTester tester) async {
  if (find.byType(SettingsPageScreen).evaluate().isEmpty) return;
  await tester.pageBack();
  await tester.pumpAndSettle();
}

/// The section that holds the row with widget key [key], when the index knows it.
String? settingsSectionOfKey(String key) {
  if (key.startsWith('section-')) return key.substring('section-'.length);
  if (key == 'units-per-quantity' || key == 'units-tile') return settingsPage('units').section;
  if (key.startsWith('page-')) {
    final id = key.substring('page-'.length);
    for (final p in settingsPages) {
      if (p.id == id) return p.section;
    }
  }
  for (final e in settingsEntries) {
    if (e.id == key) return e.section;
  }
  final page = settingsPageOfKey(key);
  if (page != null) return settingsPage(page).section;
  return null;
}

/// On a phone (build 83) each Settings section is a page of its own: opens the one that holds [key], going back to the
/// list of sections first when another one is open. On a wide screen every section is reachable from the pane.
Future<void> openSettingsSectionFor(WidgetTester tester, String key) async {
  await dismissAppSheets(tester);
  if (find.byKey(const Key('settings-section-pane')).evaluate().isNotEmpty) return;
  final want = settingsSectionOfKey(key);
  final open = find.byType(SettingsSectionScreen);
  if (open.evaluate().isNotEmpty) {
    if (want != null && tester.widget<SettingsSectionScreen>(open.last).sectionId == want) return;
    if (want == null && find.byKey(Key(key)).evaluate().isNotEmpty) return;
    while (find.byType(SettingsSectionScreen).evaluate().isNotEmpty || find.byType(SettingsPageScreen).evaluate().isNotEmpty) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  }
  final candidates = want != null ? [want] : [for (final s in settingsSections) s.id];
  for (final id in candidates) {
    final row = find.byKey(Key('section-nav-$id'));
    if (row.evaluate().isEmpty) continue;
    await tester.scrollUntilVisible(row, 200, scrollable: settingsList);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    if (want != null || find.byKey(Key(key)).evaluate().isNotEmpty || settingsPageOfKey(key) != null) return;
    await tester.pageBack();
    await tester.pumpAndSettle();
  }
}

/// Opens the fold of the page in front that holds the row with widget key [key] (no-op when the row is on stage).
Future<void> openSettingsFoldFor(WidgetTester tester, String key) async {
  final row = find.byKey(Key(key), skipOffstage: false);
  if (find.byKey(Key(key)).evaluate().isNotEmpty || row.evaluate().isEmpty) return;
  final fold = find.ancestor(of: row, matching: find.byType(SettingsFold, skipOffstage: false));
  if (fold.evaluate().isEmpty) return;
  await tester.ensureVisible(fold.first);
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: fold.first, matching: find.byType(ListTile)).first);
  await tester.pumpAndSettle();
}

/// Scrolls [key] into view, clear of the bottom bar. A row that lives on a page one level down opens that page first.
Future<void> showSetting(WidgetTester tester, String key, {double step = 200}) async {
  if (find.byKey(Key(key)).evaluate().isEmpty) await openSettingsSectionFor(tester, key);
  if (find.byKey(Key(key)).evaluate().isEmpty) {
    final page = settingsPageOfKey(key);
    if (page != null) {
      await openSettingsPageRow(tester, page);
    } else {
      await closeSettingsPage(tester);
    }
  }
  if (find.byKey(Key(key)).evaluate().isEmpty && settingsSectionOfKey(key) == null && settingsPageOfKey(key) == null) {
    await scrollSettingsUntil(tester, find.byKey(Key(key)), step: step);
    return;
  }
  await openSettingsFoldFor(tester, key);
  await tester.scrollUntilVisible(find.byKey(Key(key)), step, scrollable: settingsList);
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

/// Lets real file I/O (temp folders) finish, then settles the UI. Each awaited file call needs the real event loop
/// once and then a pump to deliver its result, so this alternates the two a number of times.
Future<void> settleIo(WidgetTester tester, {int rounds = 25, bool Function()? until}) async {
  // Always at least [rounds] slices. With [until], keep going until it holds, up to 30 s of real time
  // (a fixed 20x the rounds, 5 s, could run out under a loaded full-suite run).
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  if (until != null) await waitForRealIo(tester, until, slice: const Duration(milliseconds: 10));
  await tester.pumpAndSettle();
}

class TeleClient extends FakeCmatClient implements TelemetryTransport {
  TeleClient(super.baseUrl);
  int deletes = 0;
  @override
  Future<TelemetryHttpResult> postTelemetry(String driverKey, List<int> body) async =>
      const TelemetryHttpResult(200, body: {'stored': 1});

  @override
  Future<TelemetryHttpResult> deleteTelemetry(String driverKey) async {
    deletes++;
    return const TelemetryHttpResult(200, body: {'deleted': 7});
  }
}

/// [Harness] plus a real region cache and public node map file in [dir], and a client that can erase telemetry.
class DiskHarness extends Harness {
  final Directory dir;
  DiskHarness(this.dir);

  late final RegionCache regionCache = RegionCache(Directory('${dir.path}/region_cache'));
  late final File nodeMapFile = File('${dir.path}/node_directory.json');
  // Fixed clock and a long TTL: the seeded map is never "stale", so no test reaches for the network.
  late final RepeaterDirectory nodeMap =
      RepeaterDirectory(cacheFile: nodeMapFile, clock: () => DateTime.utc(2026, 10, 16, 18), ttl: const Duration(days: 3650));

  @override
  FakeCmatClient newClient(Uri u) => TeleClient(u);

  TeleClient get tele => state.client as TeleClient;

  @override
  AppServices buildServices() {
    final b = super.buildServices();
    return AppServices(
      store: b.store,
      settingsStore: b.settingsStore,
      cmatClientFactory: b.cmatClientFactory,
      syncServiceFactory: b.syncServiceFactory,
      bluetoothScanner: b.bluetoothScanner,
      simulatorScanner: b.simulatorScanner,
      linkFactory: b.linkFactory,
      location: b.location,
      simulatedLocation: b.simulatedLocation,
      engineFactory: b.engineFactory,
      repeaterCache: b.repeaterCache,
      exportDir: b.exportDir,
      shareFile: b.shareFile,
      openUrl: b.openUrl,
      newId: b.newId,
      clock: b.clock,
      regionIndexCache: b.regionIndexCache,
      regionCache: regionCache,
      directory: nodeMap,
      observerEngineFactory: b.observerEngineFactory,
      planRepository: b.planRepository,
      incomingLinks: b.incomingLinks,
      secretStore: b.secretStore,
    );
  }

  /// init() reads real files, so it runs outside the test's fake clock.
  Future<void> pumpDiskApp(WidgetTester tester) async {
    await tester.runAsync(state.init);
    await tester.pumpWidget(MeshSonarApp(state: state));
    await tester.pump();
  }

  /// Writes a small node map cache file (the shape RepeaterDirectory.load reads).
  void seedNodeMap() {
    nodeMapFile.parent.createSync(recursive: true);
    nodeMapFile.writeAsStringSync(jsonEncode({
      'fetched_at': '2026-10-16T17:00:00Z',
      'center': {'lat': 40.0, 'lon': -83.0},
      'radius_km': 150,
      'total_nodes': 1,
      'source': 'test',
      'repeaters': [
        {'key': 'aa11', 'name': 'Hilltop', 'lat': 40.1, 'lon': -83.1},
      ],
    }));
  }
}
