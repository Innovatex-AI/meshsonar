// The website's account pages, native: devices and keys (reveal, new key, MeshMapper), a server drive with its pings, my
// reports, the full leaderboard, Download my data and Delete my account. Capability `driverAccount` / `driverDelete`.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/driver_account.dart';
import 'package:meshsonar/core/driver_summary.dart';
import 'package:meshsonar/core/model.dart' show DrivePing, DriveSession;
import 'package:meshsonar/core/region_stats_api.dart';
import 'package:meshsonar/ui/account/devices_screen.dart';
import 'package:meshsonar/ui/account/leaderboard_screen.dart';
import 'package:meshsonar/ui/account/reports_history_screen.dart';
import 'package:meshsonar/ui/account/server_drive_screen.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart' show dismissAppToast;
import 'package:meshsonar/ui/sessions_screen.dart' show showDriveMenu;
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/region/stats_panel.dart' show regionStatsApiFactory;
import 'package:meshsonar/ui/settings/delete_my_data.dart';

import 'fakes.dart';
import '../support/real_io.dart';

const _region = RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com');
const _myKey = 'secretkey-abcdef-1234';

class AcctClient extends FakeCmatClient {
  AcctClient(super.baseUrl);
  bool linked = true;
  Object? rotateError;
  String? rotatedTo;
  Object? deleteError;
  int deleteCalls = 0;
  final List<String> calls = [];
  int exports = 0;
  Object? devicesError;
  Object? driveError;
  Object? reportsError;
  List<ReportRow>? reports;

  @override
  Future<DriverDevices> driverDevices(String driverKey) async {
    calls.add('devices');
    if (devicesError != null) throw devicesError!;
    return DriverDevices(
      driver: const AccountDevice(id: 'd1', display: 'KE4BFI', status: DriverKeyStatus.approved, keyHint: '1234', revealable: true),
      linked: linked,
      devices: [
        const AccountDevice(id: 'd1', display: 'KE4BFI', status: DriverKeyStatus.approved, keyHint: '1234', revealable: true),
        if (linked) const AccountDevice(id: 'd2', display: 'iPad', status: DriverKeyStatus.approved, keyHint: '9876', revealable: true),
      ],
      mmKeys: linked ? [const MmForwardKey(id: 'm1', keyHint: 'wxyz', items: 40, items24h: 4, revealable: true)] : const [],
    );
  }

  @override
  Future<RevealedKey> revealKey(String driverKey, {required String kind, required String id}) async {
    calls.add('reveal:$kind:$id');
    return kind == 'mm' ? const RevealedKey(key: 'mmf_secret', configLink: 'meshmapper://custom-api?url=u&key=mmf_secret') : const RevealedKey(key: 'ms_other_phone_key');
  }

  @override
  Future<String> rotateKey(String driverKey, String newKey) async {
    if (rotateError != null) throw rotateError!;
    rotatedTo = newKey;
    return newKey.substring(newKey.length - 4);
  }

  @override
  Future<ServerDriveDetail> driverDrive(String driverKey, String sessionId) async {
    calls.add('drive:$sessionId');
    if (driveError != null) throw driveError!;
    return _drive(sessionId);
  }

  ServerDriveDetail _drive(String sessionId) => ServerDriveDetail.tryParse({
        'drive': {'id': sessionId, 'startedAt': '2026-10-30T10:00:00Z', 'km': 2.5, 'review': 'ok'},
        'pings': [
          {'id': 'p1', 'at': '2026-10-30T10:01:00Z', 'lat': 39.9, 'lon': -83.0, 'heard': true, 'echoes': [{'repeaterId': 'ab12', 'name': 'Hill', 'snr': 4.5}, {'repeaterId': 'cd34', 'snr': 2}]},
          {'id': 'p2', 'at': '2026-10-30T10:02:00Z', 'lat': 39.91, 'lon': -83.0, 'heard': false, 'echoes': []},
        ],
      })!;

  @override
  Future<void> updateServerDrive(String driverKey, String sessionId, {String? label, bool clearLabel = false, bool? hidden}) async {
    calls.add('update:$sessionId:${label ?? (clearLabel ? '-' : '')}:${hidden ?? ''}');
  }

  @override
  Future<void> deleteServerDrive(String driverKey, String sessionId) async => calls.add('delete:$sessionId');

  @override
  Future<List<ReportRow>> driverReports(String driverKey) async {
    calls.add('reports');
    if (reportsError != null) throw reportsError!;
    return reports ??
        [
          ReportRow(id: 'r1', createdAt: DateTime.utc(2026, 10, 31), status: 'triaged', category: 'gps', source: 'app', summary: 'No fix in the tunnel'),
        ];
  }

  @override
  Future<List<int>> exportAccount(String driverKey) async {
    exports++;
    return utf8.encode('{"format":"meshsonar.driver-export.v1"}');
  }

  @override
  Future<DriverDeleteCounts> deleteDriver(String driverKey) async {
    deleteCalls++;
    if (deleteError != null) throw deleteError!;
    return const DriverDeleteCounts(sessions: 3, pings: 120, reports: 1);
  }
}

class AcctHarness extends Harness {
  @override
  FakeCmatClient newClient(Uri u) => AcctClient(u);
  AcctClient get ac => state.client as AcctClient;
}

Future<AcctHarness> open(WidgetTester tester, {Set<String> caps = const {'driverAccount', 'driverDelete', 'networkLeaderboard'}, bool linked = true, AcctHarness? on}) async {
  useTallScreen(tester);
  tester.view.physicalSize = const Size(1080, 4800);
  final h = on ?? AcctHarness();
  h.approveKey();
  await h.state.init();
  h.ac.linked = linked;
  h.ac.siteConfigResult = SiteConfig(region: _region, capabilities: caps);
  await h.state.refreshUploadSiteConfig(force: true);
  await tester.pumpWidget(MeshSonarApp(state: h.state));
  await tester.pump();
  return h;
}

/// An iPhone SE-wide screen at the largest everyday text size: nothing may overflow.
void usePhoneLargeText(WidgetTester tester) {
  tester.view.physicalSize = const Size(750, 1334);
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void push(WidgetTester tester, Widget w) => Navigator.of(tester.element(find.byType(Scaffold).first)).push(MaterialPageRoute<void>(builder: (_) => w));

void main() {
  tearDown(() => regionStatsApiFactory = (b) => RegionStatsApi(b));

  testWidgets('devices: this phone, the account list, a sibling key and the MeshMapper link are shown on tap and never listed', (tester) async {
    final h = await open(tester);
    push(tester, const DevicesScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('devices-row-self')), findsOneWidget);
    expect(find.byKey(const Key('devices-row-d2')), findsOneWidget);
    expect(find.byKey(const Key('devices-mm-m1')), findsOneWidget);
    expect(find.text(_myKey), findsNothing, reason: 'the key is masked until asked for');
    expect(find.byKey(const Key('devices-key-hidden')), findsOneWidget);
    expect(find.byKey(const Key('devices-key-copy')), findsOneWidget, reason: 'copy is one tap: the key need not be on screen first');
    expect(find.text('Each phone has its own key.'), findsOneWidget, reason: 'the intro is one short line');
    expect(find.byKey(const Key('devices-this-next')), findsNothing, reason: 'a working key needs no next step');
    expect(find.textContaining('Works · no uploads yet · ends in 1234'), findsOneWidget, reason: 'no "created never · last upload never"');
    expect(find.byKey(const Key('devices-profile-website')), findsOneWidget, reason: 'the account note has its button to the website');
    await tester.tap(find.byKey(const Key('devices-key-toggle')));
    await tester.pump();
    expect(find.byKey(const Key('devices-key-shown')), findsOneWidget);
    expect(find.text('Hides in 30 s. Keep it private.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Hides in 20 s. Keep it private.'), findsOneWidget, reason: 'the time left counts down');
    await tester.pump(keyRevealFor + const Duration(seconds: 1));
    expect(find.byKey(const Key('devices-key-shown')), findsNothing, reason: 'hides itself after 30 s');

    await tester.tap(find.byKey(const Key('reveal-driver-d2')));
    await tester.pumpAndSettle();
    expect(find.text('ms_other_phone_key'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Copy key'), findsOneWidget, reason: 'copy is the main button');
    expect(find.byKey(const Key('reveal-how')), findsNothing, reason: 'no MeshMapper line (and no blank line) under a phone key');
    expect(find.textContaining('Closes in '), findsOneWidget);
    await tester.tap(find.byKey(const Key('reveal-close')));
    await tester.pumpAndSettle();
    expect(find.text('ms_other_phone_key'), findsNothing);

    await tester.tap(find.byKey(const Key('reveal-mm-m1')));
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(find.byKey(const Key('reveal-text'))).data, startsWith('meshmapper://custom-api'));
    expect(find.text('Paste it into MeshMapper › Custom API Endpoint.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Copy link'), findsOneWidget);
    expect(h.ac.calls, containsAll(['reveal:driver:d2', 'reveal:mm:m1']));
    await tester.pump(keyRevealFor + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reveal-dialog')), findsNothing, reason: 'the dialog closes itself after 30 s');
  });

  testWidgets('devices: an anonymous key lists only itself and explains MeshMapper needs an account', (tester) async {
    await open(tester, linked: false);
    push(tester, const DevicesScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('devices-unlinked')), findsOneWidget);
    expect(find.byKey(const Key('devices-mm-needs-account')), findsOneWidget);
    expect(find.byKey(const Key('devices-row-d2')), findsNothing);
    expect(find.widgetWithText(TextButton, 'Sign in on the website'), findsOneWidget, reason: 'the note has its next step as a button');
    expect(find.byKey(const Key('devices-profile-website')), findsNothing);
  });

  testWidgets('devices: a phone that is not set up can be set up right there', (tester) async {
    final h = await open(tester);
    await h.state.forgetKey();
    push(tester, const DevicesScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('devices-nokey')), findsOneWidget);
    await tester.tap(find.byKey(const Key('devices-setup')));
    await tester.pumpAndSettle();
    expect(h.state.hasKey, isTrue);
    expect(find.byKey(const Key('devices-nokey')), findsNothing);
    expect(find.byKey(const Key('devices-this-phone')), findsOneWidget);
  });

  testWidgets('devices: a failed list says so with a full-size Try again that loads it', (tester) async {
    final h = await open(tester);
    h.ac.devicesError = const CmatException('network error: down');
    push(tester, const DevicesScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('devices-this-phone')), findsOneWidget, reason: 'this phone\'s key is local and still shown');
    expect(find.byKey(const Key('devices-account')), findsNothing);
    expect(tester.getSize(find.byKey(const Key('devices-retry'))).height, greaterThanOrEqualTo(44));
    h.ac.devicesError = null;
    await tester.tap(find.byKey(const Key('devices-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('devices-account')), findsOneWidget);
  });

  test('devices: a key that does not work says what to do next; a working one says nothing', () {
    expect(keyNextStep(DriverKeyStatus.rejected), 'The server turned this key down. Make a new key below.');
    expect(keyNextStep(DriverKeyStatus.revoked), 'This key was switched off. Make a new key below.');
    expect(keyNextStep(DriverKeyStatus.pending), 'Pull down to check again.');
    expect(keyNextStep(DriverKeyStatus.approved), isNull);
    expect(keyLine(DriverKeyStatus.approved, createdAt: DateTime(2026, 10, 1), lastSeenAt: DateTime(2026, 10, 30), keyHint: '1234'),
        'Works · last upload Oct 30, 2026 · made Oct 1, 2026 · ends in 1234');
  });

  test('devices: phones with the same name are told apart by their model', () {
    expect(deviceModelLine({'model': 'iPhone17,1', 'os': 'ios', 'osVersion': '26.1', 'appBuild': '167'}), 'iPhone 16 Pro · iOS 26.1');
    expect(deviceModelLine({'model': 'iPad14,3', 'os': 'ios'}), 'iPad Pro 11-inch (4th gen) · iPadOS');
    expect(deviceModelLine({'model': 'SM-X400', 'os': 'android', 'osVersion': '16'}), 'SM-X400 · Android 16');
    expect(deviceModelLine(null), isNull);
    expect(deviceModelLine({'appBuild': '167'}), isNull);
    expect(keyLine(DriverKeyStatus.approved, keyHint: '1234', model: 'SM-X400 · Android 16'), 'SM-X400 · Android 16 · Works · no uploads yet · ends in 1234');
  });

  testWidgets('devices: 375 pt wide at 2x text lays out with no overflow, and every button is at least 44 pt', (tester) async {
    await open(tester);
    usePhoneLargeText(tester);
    push(tester, const DevicesScreen());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final k in ['devices-key-toggle', 'devices-key-copy', 'devices-rotate']) {
      final size = tester.getSize(find.byKey(Key(k)));
      expect(size.height, greaterThanOrEqualTo(44), reason: k);
      expect(size.width, greaterThanOrEqualTo(44), reason: k);
    }
    await tester.scrollUntilVisible(find.byKey(const Key('devices-website')), 300, scrollable: find.descendant(of: find.byKey(const Key('devices-screen')), matching: find.byType(Scrollable)).first);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('reveal-mm-m1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reveal-mm-m1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reveal-dialog')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'the key sheet fits too');
  });

  testWidgets('devices: no capability = the key still shows, the account lists say the server does not offer them', (tester) async {
    await open(tester, caps: const {});
    push(tester, const DevicesScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('devices-unavailable')), findsOneWidget);
    expect(find.byKey(const Key('devices-this-phone')), findsOneWidget);
    expect(find.byKey(const Key('devices-rotate-why')), findsOneWidget, reason: 'a greyed button says why');
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('devices-rotate'))).onPressed, isNull);
  });

  testWidgets('new key: confirm, then the phone holds the new key and the old one is gone', (tester) async {
    final h = await open(tester);
    push(tester, const DevicesScreen());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('devices-rotate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rotate-key-dialog-confirm')));
    await tester.pumpAndSettle();
    expect(h.ac.rotatedTo, isNotNull);
    expect(isDriverKeyShape(h.ac.rotatedTo!), isTrue);
    expect(h.state.settings.driverKey, h.ac.rotatedTo);
    expect(h.state.settings.pendingDriverKey, isNull);
    expect(find.byKey(const Key('devices-rotate-result')), findsOneWidget);
  });

  testWidgets('new key: a refused answer keeps the old key and drops the staged one', (tester) async {
    final h = await open(tester);
    h.ac.rotateError = const CmatException('Too many requests', status: 429);
    final err = await h.state.rotateDriverKey();
    expect(err, isNotNull);
    expect(h.state.settings.driverKey, _myKey);
    expect(h.state.settings.pendingDriverKey, isNull);
  });

  testWidgets('new key: a lost answer keeps the staged key; the next check adopts it when the server switched', (tester) async {
    final h = await open(tester);
    h.ac.rotateError = const CmatException('timed out');
    final err = await h.state.rotateDriverKey();
    expect(err, contains('No answer'));
    final staged = h.state.settings.pendingDriverKey;
    expect(staged, isNotNull);
    expect(h.state.settings.driverKey, _myKey, reason: 'never lose the working key until the server says');
    // the server did switch: the staged key is the live one
    h.ac.statusError = null;
    h.ac.statusResult = (status: DriverKeyStatus.approved, display: 'KD8XYZ');
    await h.state.settlePendingKey();
    expect(h.state.settings.driverKey, staged);
    expect(h.state.settings.pendingDriverKey, isNull);
  });

  testWidgets('new key: a lost answer where the server did NOT switch drops the staged key', (tester) async {
    final h = await open(tester);
    h.ac.rotateError = const CmatException('timed out');
    await h.state.rotateDriverKey();
    h.ac.statusError = const CmatException('unknown key', status: 401); // staged key unknown...
    await h.state.settlePendingKey();
    // ...and the old key still works (status(old) also errors 401 in this fake, so both are unknown): nothing to keep
    expect(h.state.settings.pendingDriverKey, isNull);
  });

  testWidgets('server drive: map, totals and per-ping list; rename, hide and delete go to the server', (tester) async {
    final h = await open(tester);
    final d = ServerDrive.tryParse({'id': 's1', 'startedAt': '2026-10-30T10:00:00Z'})!;
    push(tester, ServerDriveScreen(drive: d));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('server-drive-totals')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('server-drive-totals'))).data, contains('2 pings'));
    expect(tester.widget<Text>(find.byKey(const Key('server-drive-totals'))).data, contains('50% heard'));
    expect(find.byKey(const Key('drive-key')), findsOneWidget, reason: 'the drive key sits on the server drive map (MAP slice 6)');
    expect(find.byKey(const Key('drive-key-zone')), findsNothing, reason: 'the server copy never shows the phone\'s zones');
    expect(find.byKey(const Key('drive-map-layers')), findsOneWidget, reason: 'the server drive map has the Layers button (build 75)');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('server-ping-p1')), 300, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Hill 4.5 dB'), findsOneWidget);
    expect(find.text('Heard by Hill 4.5 dB, Unknown repeater 2.0 dB'), findsOneWidget, reason: 'a repeater the server has no name for never shows as its key');
    expect(find.text('Pings (2)'), findsOneWidget);
    // Build 76: the drive key on the map says "Not heard" too, so look in the unheard ping's own row.
    expect(find.descendant(of: find.byKey(const ValueKey('server-ping-p2')), matching: find.text('Not heard')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('server-ping-p1')), matching: find.text('Not heard')), findsNothing);
    expect(find.byKey(const Key('server-drive-hidden-note')), findsNothing);
    await tester.tap(find.byKey(const Key('server-drive-hide')));
    await tester.pumpAndSettle();
    expect(h.ac.calls, contains('update:s1::true'));
    expect(find.byKey(const Key('server-drive-hidden-note')), findsOneWidget, reason: 'the page says it is hidden now, not only the button');
    expect(find.widgetWithText(OutlinedButton, 'Show on maps'), findsOneWidget);
    await tester.tap(find.byKey(const Key('server-drive-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-drive-delete-dialog-confirm')));
    await tester.pumpAndSettle();
    expect(h.ac.calls, contains('delete:s1'));
    expect(find.byKey(const Key('server-drive-screen')), findsNothing, reason: 'closes after deleting');
  });

  testWidgets('server drive that is also on this phone: Hide, Delete and the phone\'s own report; a new name goes to both; the list hears of every change', (tester) async {
    final h = AcctHarness();
    h.store.seed(DriveSession(id: 's1', startedAt: DateTime.utc(2026, 10, 30, 10), endedAt: DateTime.utc(2026, 10, 30, 10, 5)), [
      DrivePing(id: 'p1', ts: DateTime.utc(2026, 10, 30, 10, 1), lat: 39.9, lon: -83.0, echoes: const []),
    ], syncedFirst: 1);
    await open(tester, on: h);
    var changes = 0;
    push(tester, ServerDriveScreen(drive: ServerDrive(id: 's1', startedAt: DateTime.utc(2026, 10, 30, 10)), onChanged: () => changes++));
    await tester.pumpAndSettle();
    for (final k in ['server-drive-report', 'server-drive-rename', 'server-drive-hide', 'server-drive-delete']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const Key('server-drive-hide')));
    await tester.pumpAndSettle();
    expect(h.ac.calls, contains('update:s1::true'));
    expect(changes, 1);
    dismissAppToast(); // it sits over the sheet's Save
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-drive-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('server-drive-name')), 'Hill loop');
    await tester.tap(find.byKey(const Key('server-drive-name-save')));
    await tester.pumpAndSettle();
    expect(h.ac.calls, contains('update:s1:Hill loop:'));
    expect((await h.store.session('s1'))!.label, 'Hill loop', reason: 'one name for the drive, here and on the server');
    expect(changes, 2);
  });

  testWidgets('the menu of a drive on this phone leads to Hide and Delete on the server once some of it is uploaded', (tester) async {
    for (final sent in [0, 1]) {
      final h = AcctHarness();
      h.store.seed(DriveSession(id: 's1', startedAt: DateTime.utc(2026, 10, 30, 10), endedAt: DateTime.utc(2026, 10, 30, 10, 5)), [
        DrivePing(id: 'p1', ts: DateTime.utc(2026, 10, 30, 10, 1), lat: 39.9, lon: -83.0, echoes: const []),
      ], syncedFirst: sent);
      await open(tester, on: h);
      final x = h.state.sessions.single;
      unawaited(showDriveMenu(tester.element(find.byType(Scaffold).first), x, active: false));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('menu-server-s1'));
      expect(row, sent == 0 ? findsNothing : findsOneWidget);
      expect(find.text(sent == 0 ? 'Delete' : 'Delete from this phone'), findsOneWidget, reason: 'two places to delete from: each says which');
      if (sent == 1) {
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('server-drive-hide')), findsOneWidget);
        expect(find.byKey(const Key('server-drive-delete')), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('server drive: rename saves from the keyboard; an emptied name shows the date again, not a blank title', (tester) async {
    final h = await open(tester);
    final d = ServerDrive.tryParse({'id': 's1', 'startedAt': '2026-10-30T10:00:00Z'})!;
    push(tester, ServerDriveScreen(drive: d));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('server-drive-rename')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const Key('server-drive-name'))).autofocus, isTrue, reason: 'the keyboard is up without a second tap');
    await tester.enterText(find.byKey(const Key('server-drive-name')), 'Hill loop ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(h.ac.calls, contains('update:s1:Hill loop:'), reason: 'Done on the keyboard saves, trimmed');
    expect(find.widgetWithText(AppBar, 'Hill loop'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6)); // the "Renamed." toast goes
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-drive-rename')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('server-drive-name-clear')));
    await tester.tap(find.byKey(const Key('server-drive-name-save')));
    await tester.pumpAndSettle();
    expect(h.ac.calls.last, 'update:s1::', reason: 'an empty name clears the label');
    expect(tester.widget<Text>(find.descendant(of: find.byType(AppBar), matching: find.byType(Text))).data, startsWith('Oct 30, 2026'));
  });

  testWidgets('server drive: a failed load has Try again; a drive the server dropped has Back instead', (tester) async {
    final h = await open(tester);
    final d = ServerDrive.tryParse({'id': 's1', 'startedAt': '2026-10-30T10:00:00Z'})!;
    h.ac.driveError = const CmatException('network error: down');
    push(tester, ServerDriveScreen(drive: d));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('server-drive-error')), findsOneWidget);
    expect(find.byKey(const Key('server-drive-back')), findsNothing);
    h.ac.driveError = null;
    await tester.tap(find.byKey(const Key('server-drive-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('server-drive-totals')), findsOneWidget);
    expect(h.ac.calls.where((c) => c == 'drive:s1').length, 2);
    Navigator.of(tester.element(find.byKey(const Key('server-drive-screen')))).pop();
    await tester.pumpAndSettle();

    h.ac.driveError = const CmatException('not found', status: 404);
    push(tester, ServerDriveScreen(drive: d));
    await tester.pumpAndSettle();
    expect(find.text('The server no longer has this drive.'), findsOneWidget);
    expect(find.byKey(const Key('server-drive-retry')), findsNothing, reason: 'asking again cannot bring it back');
    await tester.tap(find.byKey(const Key('server-drive-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('server-drive-error')), findsNothing);
  });

  testWidgets('server drive: 375 pt wide at 2x text lays out with no overflow; the three actions are at least 44 pt', (tester) async {
    await open(tester);
    usePhoneLargeText(tester);
    final d = ServerDrive.tryParse({'id': 's1', 'startedAt': '2026-10-30T10:00:00Z', 'endedAt': '2026-10-30T11:00:00Z', 'label': 'A long name for a Saturday drive'})!;
    push(tester, ServerDriveScreen(drive: d));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    for (final k in ['server-drive-rename', 'server-drive-hide', 'server-drive-delete']) {
      await tester.scrollUntilVisible(find.byKey(Key(k)), 200, scrollable: find.descendant(of: find.byKey(const Key('server-drive-screen')), matching: find.byType(Scrollable)).first);
      expect(tester.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(44), reason: k);
      expect(tester.getSize(find.byKey(Key(k))).width, lessThanOrEqualTo(375 - 32), reason: '$k fits the page');
    }
    await tester.scrollUntilVisible(find.byKey(const ValueKey('server-ping-p2')), 300, scrollable: find.descendant(of: find.byKey(const Key('server-drive-screen')), matching: find.byType(Scrollable)).first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('my reports: lists what was sent with plain-words status', (tester) async {
    await open(tester);
    push(tester, const ReportsHistoryScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-r1')), findsOneWidget);
    expect(find.textContaining('working on it'), findsOneWidget);
    expect(find.text('GPS or location'), findsOneWidget);
    expect(find.text('No fix in the tunnel'), findsOneWidget);
    expect(find.textContaining('triaged'), findsNothing, reason: 'the server\'s status code is not shown, only its plain words');
    expect(find.text('1 report · kept for 90 days'), findsOneWidget);
    expect(find.textContaining('Sent Oct 31, 2026').evaluate().isNotEmpty || find.textContaining('Sent Oct 30, 2026').evaluate().isNotEmpty, isTrue);
  });

  testWidgets('my reports: empty has Check again; a failed load has Try again; both ask the server again', (tester) async {
    final h = await open(tester);
    h.ac.reports = [];
    push(tester, const ReportsHistoryScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reports-empty')), findsOneWidget);
    h.ac.reports = null;
    h.ac.reportsError = const CmatException('network error: down');
    await tester.tap(find.byKey(const Key('reports-empty-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reports-error')), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('reports-retry'))).height, greaterThanOrEqualTo(44));
    h.ac.reportsError = null;
    await tester.tap(find.byKey(const Key('reports-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-r1')), findsOneWidget);
    expect(h.ac.calls.where((c) => c == 'reports').length, 3);
  });

  testWidgets('my reports: a phone that is not set up says so (it was a blank page)', (tester) async {
    final h = AcctHarness();
    await h.state.init();
    await tester.pumpWidget(MeshSonarApp(state: h.state));
    await tester.pump();
    await h.state.updateSettings(h.state.settings.copyWith(driverKey: ''));
    push(tester, const ReportsHistoryScreen());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('set-up-phone')), findsOneWidget, reason: 'the button that helps, not a Try again that cannot');
    expect(find.byKey(const Key('reports-retry')), findsNothing);
    await tester.tap(find.byKey(const Key('set-up-phone')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-r1')), findsOneWidget, reason: 'set up: the reports load by themselves');
  });

  testWidgets('my reports: 375 pt wide at 2x text lays out with no overflow', (tester) async {
    final h = await open(tester);
    usePhoneLargeText(tester);
    h.ac.reports = [
      ReportRow(id: 'r1', createdAt: DateTime.utc(2026, 10, 31), status: 'new', category: 'upload', source: 'app', summary: 'My drives from Saturday never reached the map, the app says uploaded'),
      ReportRow(id: 'r2', createdAt: DateTime.utc(2026, 10, 30), status: 'closed', category: 'radio', source: 'app', summary: ''),
    ];
    push(tester, const ReportsHistoryScreen());
    await tester.pumpAndSettle();
    expect(find.text('2 reports · kept for 90 days'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaderboard: period and scope switches ask the right endpoint; offline copy is labelled', (tester) async {
    final paths = <String>[];
    regionStatsApiFactory = (b) => RegionStatsApi(b, client: MockClient((r) async {
          paths.add('${r.url.path}?${r.url.query}');
          return http.Response(
              jsonEncode({'period': r.url.queryParameters['period'], 'rows': [{'rank': 1, 'callsign': 'KD8XYZ', 'km': 12.5, 'drives': 3, 'cells': 40, 'repeatersHeard': 5}]}), 200,
              headers: {'content-type': 'application/json'});
        }));
    await open(tester);
    push(tester, const LeaderboardScreen());
    await tester.pumpAndSettle();
    expect(find.text('KD8XYZ (you)'), findsOneWidget, reason: 'the row matching the name this phone shows is marked');
    expect(paths.last, '/api/cmh/leaderboard?period=30d');
    await tester.tap(find.text('All time'));
    await tester.pumpAndSettle();
    expect(paths.last, '/api/cmh/leaderboard?period=all');
    await tester.tap(find.text('Every region'));
    await tester.pumpAndSettle();
    expect(paths.last, '/api/cmh/network-leaderboard?period=all');
    expect(find.byKey(const Key('leaderboard-not-listed')), findsNothing, reason: 'this phone\'s name is on the list');
    expect(find.byKey(const Key('leaderboard-join')), findsNothing, reason: 'already on it');
    expect(tester.getSize(find.byKey(const Key('leaderboard-period'))).width, greaterThan(380), reason: 'the switches span the page');
    expect(tester.getSize(find.byKey(const Key('leaderboard-period'))).height, greaterThanOrEqualTo(44));
  });

  testWidgets('leaderboard: a driver who is not listed is told why; a failed load has Try again', (tester) async {
    var fail = false;
    var hits = 0;
    regionStatsApiFactory = (b) => RegionStatsApi(b, client: MockClient((r) async {
          hits++;
          if (fail) return http.Response('nope', 500);
          return http.Response(jsonEncode({'period': '30d', 'rows': [{'rank': 1, 'callsign': 'W8AAA', 'km': 12.5, 'drives': 3, 'cells': 40, 'repeatersHeard': 5}]}), 200,
              headers: {'content-type': 'application/json'});
        }));
    await open(tester);
    usePhoneLargeText(tester);
    push(tester, const LeaderboardScreen());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '375 pt wide at 2x text: no overflow');
    expect(find.byKey(const Key('leaderboard-not-listed')), findsOneWidget);
    // Round 5 D-9: a way onto the list, with what it needs and shows.
    expect(find.byKey(const Key('leaderboard-join')), findsOneWidget);
    expect(find.text('Set this phone up first. The list shows your callsign and your distance.'), findsOneWidget);
    expect(find.text('30 days'), findsOneWidget);
    fail = true;
    await tester.tap(find.text('All time'));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('leaderboard-error')).evaluate().isNotEmpty) {
      // no stored copy for this period: the error and its button
      expect(tester.getSize(find.byKey(const Key('leaderboard-retry'))).height, greaterThanOrEqualTo(44));
      fail = false;
      final before = hits;
      // At large text the wrapped period and region segments push the button below the fold: scroll to it first.
      await tester.ensureVisible(find.byKey(const Key('leaderboard-retry')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leaderboard-retry')));
      await tester.pumpAndSettle();
      expect(hits, greaterThan(before));
      // At the largest text the row reads "1. W8AAA" (the rank badge moves into the title, build 91).
      expect(find.textContaining('W8AAA', skipOffstage: false), findsOneWidget);
    } else {
      expect(find.byKey(const Key('leaderboard-offline')), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaderboard: without the network capability there is no scope switch', (tester) async {
    regionStatsApiFactory = (b) => RegionStatsApi(b, client: MockClient((r) async => http.Response(jsonEncode({'period': '30d', 'rows': []}), 200, headers: {'content-type': 'application/json'})));
    await open(tester, caps: const {});
    push(tester, const LeaderboardScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('leaderboard-scope')), findsNothing);
    expect(find.text('No one on the leaderboard yet'), findsOneWidget);
  });

  testWidgets('Download my data hands the server file to the share sheet', (tester) async {
    final h = await open(tester);
    push(tester, const DeleteMyDataScreen());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('export-data')), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('export-data')));
    await waitForRealIo(tester, () => find.byKey(const Key('export-result')).evaluate().isNotEmpty);
    expect(tester.widget<Text>(find.byKey(const Key('export-result'))).data, startsWith('Done'));
    expect(h.ac.exports, 1);
    expect(h.shared.single.path, contains('meshsonar-account-export-'));
    expect(h.shared.single.readAsStringSync(), contains('driver-export.v1'));
  });

  testWidgets('Delete my account: confirm, the server deletes, the phone forgets the key and does not make a new one', (tester) async {
    final h = await open(tester);
    push(tester, const DeleteMyDataScreen());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('delete-account')), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('delete-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delete-account-confirm')));
    await tester.pumpAndSettle();
    expect(h.ac.deleteCalls, 1);
    expect(h.state.hasKey, isFalse);
    expect(h.state.settings.autoKey, isFalse);
    expect(find.byKey(const Key('delete-account-result')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('delete-account-result'))).data, contains('3 drives'));
  });

  testWidgets('Delete my account: Cancel (and dismissing the sheet) changes nothing', (tester) async {
    final h = await open(tester);
    push(tester, const DeleteMyDataScreen());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('delete-account')), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('delete-account')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delete-account-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('delete-account-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delete-account-dialog')), findsNothing);
    expect(h.ac.deleteCalls, 0);
    expect(h.state.hasKey, isTrue);
    expect(find.byKey(const Key('delete-account-result')), findsNothing);
  });

  testWidgets('Delete my account: offline changes nothing and says so', (tester) async {
    final h = await open(tester);
    h.ac.deleteError = const CmatException('network error: down');
    push(tester, const DeleteMyDataScreen());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('delete-account')), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('delete-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delete-account-confirm')));
    await tester.pumpAndSettle();
    expect(h.state.hasKey, isTrue);
    expect(tester.widget<Text>(find.byKey(const Key('delete-account-result'))).data, contains('Nothing was changed'));
  });

  testWidgets('Delete my account on a server without the endpoint keeps the website hand-off', (tester) async {
    await open(tester, caps: const {});
    push(tester, const DeleteMyDataScreen());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('delete-account-website')), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('delete-account')), findsNothing);
  });
}
