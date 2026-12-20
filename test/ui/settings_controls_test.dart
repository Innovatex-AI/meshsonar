// Settings: sliders (auto-ping, distance, heard hold, upload period), antenna type, upload toggles, discovery mode.
// Build 76: the upload rows (both switches, the interval, the last-upload line) are on Driving > Uploads; `show` opens
// that page by itself when the row lives there, and goes back to the first level for a row that does not.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/wardrive_api.dart' show DriveMode;
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/core/antenna_profile.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/ui/settings_screen.dart';

import 'fakes.dart';
import 'settings_test_kit.dart';

Finder get settingsScroll => settingsList;

Future<Harness> openSettings(WidgetTester tester, {Settings? settings}) async {
  useTallScreen(tester);
  final h = Harness();
  if (settings != null) h.settings.saved = settings;
  await h.pumpApp(tester);
  await openSettingsTab(tester);
  await tester.pumpAndSettle();
  return h;
}

/// Scrolls [key] into view (clear of the bottom navigation bar), opening the page it lives on first when it is one
/// level down.
Future<void> show(WidgetTester tester, String key) => showSetting(tester, key, step: 100);

Future<void> slideTo(WidgetTester tester, String key, int index) async {
  await show(tester, key);
  final sl = tester.widget<Slider>(find.byKey(Key(key)));
  sl.onChanged!(index.toDouble());
  sl.onChangeEnd!(index.toDouble());
  await tester.pumpAndSettle();
}

String valueText(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key('$key-value'))).data!;

void main() {
  test('slider stops cover the allowed ranges exactly', () {
    expect(intervalStops.first, Settings.minIntervalSec);
    expect(intervalStops.last, Settings.maxIntervalSec);
    for (var i = 1; i < intervalStops.length; i++) {
      expect(intervalStops[i] - intervalStops[i - 1], 30, reason: 'checks and floods keep their own 15 s turns');
    }
    expect(distanceStops.first, Settings.minDistance);
    expect(distanceStops.last, Settings.maxDistance);
    expect(syncEveryStops.first, 1);
    expect(syncEveryStops.last, 30);
    expect(holdStops, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    expect(nearestStop(distanceStops, 110), distanceStops.indexOf(100));
    expect(nearestStop(distanceStops, 9999), distanceStops.length - 1);
    expect(nearestStop(intervalStops, 0), 0);
  });

  test('stored values outside the ranges are clamped on load', () {
    final s = Settings.fromJson({'interval_sec': 0, 'min_distance_m': 5000, 'sync_every_min': 99, 'antenna': {'type': 'mag-mount'}});
    expect(s.intervalSec, 30, reason: 'the automatic ping is never closer than 30 s (wardriving plan v2)');
    expect(s.minDistanceM, 500);
    expect(s.syncEveryMin, 30);
    expect(s.antenna.type, 'internal');
  });

  testWidgets('defaults read "Every 30 s" and "15 m"; no "manual" wording', (tester) async {
    await openSettings(tester);
    await show(tester, 'interval');
    expect(valueText(tester, 'interval'), 'Every 30 s');
    await show(tester, 'min-distance');
    expect(valueText(tester, 'min-distance'), '15 m');
    // The section's paragraph says checks and floods take 15 s turns once the car has moved.
    expect(find.textContaining('a zero-hop check of nearby repeaters and a #wardriving flood take turns 15 s apart'), findsOneWidget);
    expect(find.textContaining('manual'), findsNothing);
    expect(find.textContaining('0 = '), findsNothing);
  });

  testWidgets('sliders save their stop and the label follows', (tester) async {
    final h = await openSettings(tester);
    await slideTo(tester, 'interval-slider', 0);
    expect(h.settings.saved.intervalSec, 30);
    await slideTo(tester, 'interval-slider', intervalStops.length - 1);
    expect(h.settings.saved.intervalSec, 120);
    expect(valueText(tester, 'interval'), 'Every 2 min');
    await slideTo(tester, 'min-distance-slider', 0);
    expect(h.settings.saved.minDistanceM, 15);
    await slideTo(tester, 'min-distance-slider', distanceStops.length - 1);
    expect(h.settings.saved.minDistanceM, 500);
    await slideTo(tester, 'heard-hold-slider', 6);
    expect(h.settings.saved.heardHoldPings, 7);
    expect(valueText(tester, 'heard-hold'), '7 pings');
    expect(find.byKey(const Key('sync-every-slider')), findsNothing, reason: 'one level down, on Driving > Uploads');
    await slideTo(tester, 'sync-every-slider', 14);
    expect(find.byKey(const Key('settings-page-uploads')), findsOneWidget);
    expect(h.settings.saved.syncEveryMin, 15);
    expect(valueText(tester, 'sync-every'), 'Every 15 min');
    expect(h.state.settings.syncEveryMin, 15);
  });

  testWidgets('a real drag on the interval slider saves once, at the end', (tester) async {
    final h = await openSettings(tester);
    await show(tester, 'interval-slider');
    final saves = h.settings.saveCount;
    await tester.drag(find.byKey(const Key('interval-slider')), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(h.settings.saveCount, saves + 1);
    expect(h.settings.saved.intervalSec, greaterThan(30));
    expect(intervalStops, contains(h.settings.saved.intervalSec));
  });

  test('the minimum distance defaults to 15 m; a file from before 0.26.1 holding the old 100 m moves once, a later 100 m stays', () {
    expect(const Settings().minDistanceM, 15);
    expect(Settings.fromJson(const {}).minDistanceM, 15);
    expect(Settings.fromJson({'min_distance_m': 100}).minDistanceM, 15, reason: 'old explicit default');
    expect(Settings.fromJson({'min_distance_m': 250}).minDistanceM, 250, reason: 'a real choice is kept');
    final chosen = Settings.fromJson(const Settings().copyWith(minDistanceM: 100).toJson());
    expect(chosen.minDistanceM, 100, reason: 'written by 0.26.1 or later: a deliberate 100 m stays');
  });

  testWidgets('an odd stored distance shows the nearest stop', (tester) async {
    await openSettings(tester, settings: const Settings(minDistanceM: 110));
    await show(tester, 'min-distance');
    expect(valueText(tester, 'min-distance'), '100 m');
  });

  // The antenna follows the radio (app overhaul): no global toggle and no separate antenna list in Settings; each saved
  // radio's actions show its mount, gain and height.
  testWidgets('antenna: no global type toggle or list; each saved radio shows its mount, gain and height', (tester) async {
    await openSettings(tester,
        settings: const Settings().copyWith(antennaProfiles: {
          'abcdef0123': AntennaProfile(
              mount: AntennaMount.roofMagMount, gainDbi: 5.8, heightM: 1.8, updatedAt: DateTime.utc(2026, 10, 16)),
          'ffee000111': AntennaProfile(
              mount: AntennaMount.fixedMast, gainDbi: null, heightM: 9, updatedAt: DateTime.utc(2026, 10, 16)),
        }));
    expect(find.byKey(const Key('antenna-type')), findsNothing);
    expect(find.byKey(const Key('settings-antenna-external')), findsNothing);
    expect(find.byKey(const Key('antenna-group'), skipOffstage: false), findsNothing);
    for (final (key, mount, gain, height) in [
      ('abcdef0123', 'Roof mag-mount', '5.8 dBi', '1.8 m'),
      ('ffee000111', 'Fixed mast', null, '9 m'),
    ]) {
      await openSavedRadioActions(tester, key);
      final row = find.byKey(const Key('saved-radio-antenna'));
      expect(find.descendant(of: row, matching: find.textContaining(mount)), findsWidgets, reason: key);
      if (gain != null) expect(find.descendant(of: row, matching: find.textContaining(gain)), findsWidgets, reason: key);
      expect(find.descendant(of: row, matching: find.textContaining(height)), findsWidgets, reason: key);
      expect(find.descendant(of: row, matching: find.textContaining('dBi')), gain == null ? findsNothing : findsWidgets,
          reason: '"Don\'t know" gain shows no dBi value');
      Navigator.of(tester.element(row)).pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('build 77: one Upload choice; the interval is used only while driving; the row says what is set', (tester) async {
    final h = await openSettings(tester);
    // The row that opens Uploads says what is set.
    await show(tester, 'page-uploads');
    expect(tester.widget<Text>(find.byKey(const Key('page-uploads-caption'))).data, 'While driving, every 5 min.');
    await show(tester, 'sync-every-slider');
    expect(tester.widget<Slider>(find.byKey(const Key('sync-every-slider'))).onChanged, isNotNull);
    expect(valueText(tester, 'sync-every'), 'Every 5 min');
    expect(find.byType(SwitchListTile).evaluate().where((e) => e.widget.key == const Key('sync-during-drive')), isEmpty,
        reason: 'the two switches are one choice now');
    expect(find.text('While driving'), findsOneWidget);
    expect(find.text('When the drive ends'), findsOneWidget);
    expect(find.text('Only when I tap Upload'), findsOneWidget);

    await show(tester, 'upload-when-atEnd');
    await tester.tap(find.byKey(const Key('upload-when-atEnd')));
    await tester.pumpAndSettle();
    expect((h.settings.saved.autoSync, h.settings.saved.syncDuringDrive), (true, false));
    expect(tester.widget<Slider>(find.byKey(const Key('sync-every-slider'))).onChanged, isNull);
    expect(find.descendant(of: find.byKey(const Key('sync-every')), matching: find.textContaining('Only used while Upload is "While driving"')),
        findsOneWidget);

    await show(tester, 'upload-when-manual');
    await tester.tap(find.byKey(const Key('upload-when-manual')));
    await tester.pumpAndSettle();
    expect(h.settings.saved.autoSync, isFalse);
    expect(tester.widget<Slider>(find.byKey(const Key('sync-every-slider'))).onChanged, isNull);
    await closeSettingsPage(tester);
    expect(tester.widget<Text>(find.byKey(const Key('page-uploads-caption'))).data, 'Only when you tap Upload.');

    await show(tester, 'upload-when-whileDriving');
    await tester.tap(find.byKey(const Key('upload-when-whileDriving')));
    await tester.pumpAndSettle();
    expect((h.settings.saved.autoSync, h.settings.saved.syncDuringDrive), (true, true));
    expect(tester.widget<Slider>(find.byKey(const Key('sync-every-slider'))).onChanged, isNotNull);
  });

  testWidgets('last upload line shows time / failure', (tester) async {
    final h = await openSettings(tester);
    await show(tester, 'last-upload');
    expect(find.textContaining('No uploads yet'), findsOneWidget);
    h.approveKey();
    await h.state.init();
    h.store.seed(DriveSession(id: 's1', startedAt: DateTime.utc(2026, 10, 16, 17)), [silentPing('x')]);
    await h.state.syncSession('s1');
    await tester.pumpAndSettle();
    expect(find.textContaining('Last upload'), findsOneWidget);
    expect(find.textContaining('OK'), findsOneWidget);
    h.sync.failWith = 'SocketException: network is unreachable';
    h.store.seed(DriveSession(id: 's2', startedAt: DateTime.utc(2026, 10, 16, 17)), [silentPing('y')]);
    await h.state.syncSession('s2');
    await tester.pumpAndSettle();
    expect(find.textContaining('Last upload failed'), findsOneWidget);
    await closeSettingsPage(tester);
    expect(tester.widget<Text>(find.byKey(const Key('page-uploads-caption'))).data, endsWith('last upload failed.'));
  });

  testWidgets('Listen only: greys the interval/distance sliders, persists, and the mode locks while driving',
      (tester) async {
    final h = await openSettings(tester);
    await show(tester, 'send-pings');
    expect(h.settings.saved.discoveryMode, isFalse, reason: 'Standard (sending) is the default');
    expect(tester.widget<Slider>(find.byKey(const Key('interval-slider'))).onChanged, isNotNull);
    expect(tester.widget<Slider>(find.byKey(const Key('min-distance-slider'))).onChanged, isNotNull);

    await tester.tap(find.byKey(const Key('drive-mode-listen')));
    await tester.pumpAndSettle();
    expect(h.settings.saved.discoveryMode, isTrue);
    await show(tester, 'interval-slider');
    expect(tester.widget<Slider>(find.byKey(const Key('interval-slider'))).onChanged, isNull);
    await show(tester, 'min-distance-slider');
    expect(tester.widget<Slider>(find.byKey(const Key('min-distance-slider'))).onChanged, isNull);

    // Back to Standard (not driving yet), then a drive starts: the mode locks, disabled rather than hidden.
    await show(tester, 'send-pings');
    await tester.tap(find.byKey(const Key('drive-mode-standard')));
    await tester.pumpAndSettle();
    expect(h.settings.saved.discoveryMode, isFalse);

    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    await tester.pumpAndSettle();
    await show(tester, 'send-pings');
    expect(tester.widget<SegmentedButton<DriveMode>>(find.byKey(const Key('drive-mode-selector'))).onSelectionChanged, isNull,
        reason: 'privacy-critical choice: disabled, not hidden, while a drive is active');
    await h.state.stopDrive();
  });

  testWidgets('discovery mode on at Start drive: the engine is told listenOnly, not the usual auto-ping config',
      (tester) async {
    final h = Harness()..settings.saved = const Settings().copyWith(discoveryMode: true);
    await h.pumpApp(tester);
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await h.state.startDrive();
    await tester.pumpAndSettle();
    expect(h.engines.single.config!.listenOnly, isTrue);
    await h.state.stopDrive();
  });
}
