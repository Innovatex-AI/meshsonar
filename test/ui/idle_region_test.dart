// Idle region detection wired into AppState (WP-R4): while not driving, fixes from the idle stream move the region
// tracker; same preset notifies and switches the view, a different preset prompts; the radio is never touched.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/app/services.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/idle_region_watcher.dart';
import 'package:meshsonar/core/region_lookup.dart';
import 'package:meshsonar/core/startup_location.dart' show LocationAccess;
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/ui/map/region_center.dart';

import 'fakes.dart';

const cmh = RegionIndexEntry(code: 'CMH', slug: 'cmh', name: 'Columbus, US', url: 'https://cmh.meshsonar.com', bbox: [-83.5, 39.75, -82.45, 40.65]);
const day = RegionIndexEntry(code: 'DAY', slug: 'day', name: 'Dayton, US', url: 'https://day.meshsonar.com', bbox: [-84.5, 39.5, -83.6, 40.2]);

class _Idle implements IdleLocationSource {
  final ctl = StreamController<GeoFix>.broadcast();
  final locateCtl = StreamController<GeoFix>.broadcast();
  int subs = 0;
  @override
  Stream<GeoFix> fixes({required bool background}) {
    subs++;
    return ctl.stream;
  }

  @override
  Stream<GeoFix> locate() => locateCtl.stream;

  @override
  Future<bool> hasAlways() async => false;
  @override
  Future<bool> permitted() async => true;
}

class _MemStore extends LastKnownStore {
  GeoFix? saved;
  _MemStore() : super(File('/nonexistent/none.json'));
  @override
  Future<GeoFix?> load() async => null;
  @override
  Future<void> save(GeoFix fix) async => saved = fix;
}

class _IdleHarness extends Harness {
  final idle = _Idle();
  final lastKnown = _MemStore();
  final bool differentPreset;
  final FakeLocationAccess? access;
  _IdleHarness({this.differentPreset = false, this.access});
  @override
  FakeCmatClient newClient(Uri u) => FakeCmatClient(u)
    ..siteConfigResult = SiteConfig(
        region: RegionInfo(slug: 'day', url: 'https://day.meshsonar.com'),
        radioPreset: differentPreset ? const RadioPreset(name: 'Narrow', freqMhz: 869.618, bwKhz: 62.5, sf: 8, cr: 8) : const RadioPreset(name: 'Same', freqMhz: 910.525, bwKhz: 62.5, sf: 7, cr: 5));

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
      openUrl: b.openUrl,
      repeaterCache: b.repeaterCache,
      exportDir: b.exportDir,
      shareFile: b.shareFile,
      clock: b.clock,
      newId: b.newId,
      regionIndexCache: b.regionIndexCache,
      idleLocation: idle,
      lastKnownStore: lastKnown,
      locationAccess: access,
    );
  }
}

GeoFix at(int n, double lat, double lon) => GeoFix(lat: lat, lon: lon, at: DateTime.utc(2026, 10, 24, 12).add(Duration(minutes: n)));

void main() {
  testWidgets('same preset: idle movement into another region notifies and the view follows; position is persisted', (tester) async {
    final h = _IdleHarness();
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    expect(h.state.currentRegion?.code, 'CMH');
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    expect(h.idle.subs, 1);

    for (var i = 0; i < 3; i++) {
      h.idle.ctl.add(at(i, 39.9, -84.0 - i * 0.01));
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(h.state.currentRegion?.code, 'DAY');
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.state.viewingRegion?.code, 'DAY');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Entered Dayton, US'), findsOneWidget);
    expect(h.lastKnown.saved?.lon, closeTo(-84.02, 1e-9));
    await tester.pumpAndSettle();
  });

  testWidgets('different preset: the view follows and the notice says where to compare; no prompt', (tester) async {
    final h = _IdleHarness(differentPreset: true);
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    for (var i = 0; i < 3; i++) {
      h.idle.ctl.add(at(i, 39.9, -84.0 - i * 0.01));
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(h.state.currentRegion?.code, 'DAY');
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.state.viewingRegion?.code, 'DAY');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('compare in Settings › Radio › Region preset'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('a drive pauses the idle stream (the engine feeds the tracker); stopping resumes it', (tester) async {
    useTallScreen(tester);
    final h = _IdleHarness();
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    expect(h.idle.subs, 1);
    await h.state.startDrive();
    await tester.pump(const Duration(milliseconds: 50));
    await h.state.stopDrive();
    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 1));
    expect(h.idle.subs, 2, reason: 're-subscribed after the drive');
  });

  // ---------- the map's location button between drives (Dec 13 2026: "GPS hangs, even when hitting locate") ----------

  GeoFix now(_IdleHarness h, {double lat = 40.0, double lon = -83.0, double acc = 30, int secondsAgo = 0}) =>
      GeoFix(lat: lat, lon: lon, accuracyM: acc, at: h.clockNow.subtract(Duration(seconds: secondsAgo)));

  testWidgets('choosing another region after the location button moves the map there', (tester) async {
    final h = _IdleHarness(access: FakeLocationAccess());
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    unawaited(h.state.locateNow());
    await tester.pump();
    h.idle.locateCtl.add(now(h, lat: 40.01, acc: 8));
    await tester.pumpAndSettle();
    expect(h.state.locateAsked, isTrue);
    await h.state.setViewingRegion(day.code);
    await tester.pumpAndSettle();
    expect(h.state.locateAsked, isFalse);
    expect(idleMapPosition(h.state), isNull, reason: 'the phone is not in the region that was picked');
  });

  testWidgets('the location button and Start drive go back to the region the phone is in', (tester) async {
    final h = _IdleHarness(access: FakeLocationAccess());
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    expect(h.state.showPhoneRegion(), isFalse, reason: 'nothing was picked');
    await h.state.setViewingRegion(day.code);
    await tester.pumpAndSettle();
    expect(h.state.viewingRegion?.code, 'DAY');
    await tester.tap(find.byKey(const Key('map-recenter')));
    await tester.pump();
    expect(h.state.viewingRegion?.code, 'CMH');
    expect(find.textContaining('where you are'), findsOneWidget);
    h.idle.locateCtl.add(now(h, lat: 40.01, acc: 8));
    await tester.pumpAndSettle();
    await h.state.setViewingRegion(day.code);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    await tester.pump();
    expect(h.state.viewingRegion?.code, 'CMH');
    await h.state.stopDrive();
    await tester.pumpAndSettle();
  });

  testWidgets('a map that shows an old position looks again by itself, without a spinner', (tester) async {
    final h = _IdleHarness(access: FakeLocationAccess());
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    unawaited(h.state.locateNow());
    await tester.pump();
    h.idle.locateCtl.add(now(h, lat: 40.01, acc: 8));
    await tester.pumpAndSettle();
    h.clockNow = h.clockNow.add(const Duration(minutes: 21));
    expect(h.state.phoneFixNote, isNotNull);
    h.state.refreshOldFix();
    await tester.pump();
    expect(h.state.locating, isFalse);
    expect(h.idle.locateCtl.hasListener, isTrue);
    h.idle.locateCtl.add(now(h, lat: 40.01, acc: 8));
    await tester.pumpAndSettle();
    expect(h.state.phoneFixNote, isNull);
  });

  testWidgets('cold start: one tap runs a precise stream; a cached fix is ignored, the first fresh one moves the phone at once', (tester) async {
    final h = _IdleHarness(access: FakeLocationAccess());
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    expect(h.state.locating, isFalse);
    unawaited(h.state.locateNow());
    await tester.pump();
    expect(h.state.locating, isTrue);
    expect(h.idle.locateCtl.hasListener, isTrue);
    h.idle.locateCtl.add(now(h, lat: 39.0, secondsAgo: 600)); // iOS's cached position when a stream starts
    await tester.pump();
    expect(h.state.locating, isTrue, reason: 'a 10 min old cached fix is not where the phone is');
    h.idle.locateCtl.add(now(h, lat: 40.01, acc: 40));
    await tester.pump();
    expect(h.state.locating, isFalse);
    expect(h.state.phoneFix?.fix.lat, 40.01);
    expect(h.state.phoneFix?.live, isTrue);
    expect(h.state.locateAsked, isTrue);
    // Still coarse: it keeps refining, then stops once accurate.
    expect(h.idle.locateCtl.hasListener, isTrue);
    h.clockNow = h.clockNow.add(const Duration(seconds: 3));
    h.idle.locateCtl.add(now(h, lat: 40.0101, acc: 8));
    await tester.pump();
    expect(h.state.phoneFix?.fix.lat, 40.0101);
    expect(h.idle.locateCtl.hasListener, isFalse, reason: 'accurate: the precise GPS is switched off');
    await tester.pumpAndSettle();
  });

  testWidgets('never asked: the tap shows the system question, then locates (no second tap needed)', (tester) async {
    final access = FakeLocationAccess(LocationAccess.notAsked, LocationAccess.granted);
    final h = _IdleHarness(access: access);
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    unawaited(h.state.locateNow());
    await tester.pump();
    expect(access.requests, 1);
    expect(h.state.locationAccess, LocationAccess.granted);
    expect(h.idle.locateCtl.hasListener, isTrue);
    h.idle.locateCtl.add(now(h, acc: 10));
    await tester.pump();
    expect(h.state.phoneFix?.fix.lat, 40.0);
    expect(h.state.locating, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('refused for good: the tap opens the app Settings page and starts no GPS', (tester) async {
    final access = FakeLocationAccess(LocationAccess.deniedForever);
    final h = _IdleHarness(access: access);
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    await h.state.locateNow();
    await tester.pump();
    expect(access.requests, 0);
    expect(access.appSettingsOpened, 1);
    expect(h.idle.locateCtl.hasListener, isFalse);
    expect(h.state.locating, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('Location Services off: the tap opens the location settings', (tester) async {
    final access = FakeLocationAccess(LocationAccess.servicesOff);
    final h = _IdleHarness(access: access);
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    await h.state.locateNow();
    await tester.pump();
    expect(access.locationSettingsOpened, 1);
    expect(h.idle.locateCtl.hasListener, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('no fix in time: the spinner stops, it says so in words, and the precise GPS is switched off', (tester) async {
    final h = _IdleHarness(access: FakeLocationAccess());
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    unawaited(h.state.locateNow());
    await tester.pump();
    expect(h.state.locating, isTrue);
    await tester.pump(h.state.locateGiveUpAfter + const Duration(milliseconds: 10));
    expect(h.state.locating, isFalse);
    expect(h.idle.locateCtl.hasListener, isFalse);
    expect(h.state.diagnostics.lines.join('\n'), contains('No location fix yet'));
    await tester.pumpAndSettle();
  });

  testWidgets('back from the background, a tap locates again; each run ends on its own (no GPS left on)', (tester) async {
    final h = _IdleHarness(access: FakeLocationAccess());
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    unawaited(h.state.locateNow());
    await tester.pump();
    h.idle.locateCtl.add(now(h, acc: 40));
    await tester.pump();
    expect(h.idle.locateCtl.hasListener, isTrue);
    await tester.pump(h.state.locateRunFor + const Duration(milliseconds: 10));
    expect(h.idle.locateCtl.hasListener, isFalse, reason: 'the precise stream runs for a bounded time');
    // Some time in the background later, the phone has moved.
    h.clockNow = h.clockNow.add(const Duration(minutes: 20));
    unawaited(h.state.locateNow());
    await tester.pump();
    expect(h.state.locating, isTrue);
    h.idle.locateCtl.add(now(h, lat: 40.2, acc: 12));
    await tester.pump();
    expect(h.state.phoneFix?.fix.lat, 40.2);
    expect(h.state.locating, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('during a drive the button does not start a second GPS (the drive already follows the phone)', (tester) async {
    useTallScreen(tester);
    final h = _IdleHarness(access: FakeLocationAccess());
    h.client.regionsIndexResult = const [cmh, day];
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    await tester.pump(const Duration(milliseconds: 50));
    await h.state.locateNow();
    expect(h.idle.locateCtl.hasListener, isFalse);
    expect(h.state.locating, isFalse);
    await h.state.stopDrive();
    await tester.pump(const Duration(seconds: 21));
  });
}
