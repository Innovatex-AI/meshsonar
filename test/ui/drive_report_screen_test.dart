// The drive report on screen: it opens from the phone's copy or the server's, its choices are kept, and what is shared
// leaves out the start, the end and every privacy zone.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/driver_account.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/core/privacy_zones.dart';
import 'package:meshsonar/core/report/report_model.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/onboarding/ui_prefs.dart';
import 'package:meshsonar/ui/report/drive_report_screen.dart';
import 'package:meshsonar/ui/report/drive_share.dart';

import '../support/real_io.dart';
import 'fakes.dart';

final t0 = DateTime.utc(2026, 10, 16, 18);

class ReportClient extends FakeCmatClient {
  ReportClient(super.baseUrl);
  final List<String> asked = [];
  Object? error;
  @override
  Future<ServerDriveDetail> driverDrive(String driverKey, String sessionId) async {
    asked.add(sessionId);
    if (error != null) throw error!;
    return ServerDriveDetail.tryParse({
      'drive': {'id': sessionId, 'startedAt': t0.toIso8601String(), 'km': 5, 'review': 'ok', 'label': 'From the server'},
      'details': {'newCells': 3, 'repeaters': [], 'samples': [], 'weather': [{'at': t0.toIso8601String(), 'temperatureC': 10}], 'earlier': []},
      'pings': [
        for (var i = 0; i < 10; i++)
          {'id': 's$i', 'at': t0.add(Duration(minutes: i)).toIso8601String(), 'lat': 40.1 + i * 0.005, 'lon': -82.9, 'kind': 'tx', 'flood': true, 'heard': true, 'echoes': [{'repeaterId': 'ab12', 'key': 'ab12${'0' * 60}', 'name': 'Hill', 'snr': 4.5, 'hops': 1}]},
      ],
    })!;
  }

  @override
  Future<DriveRoutes?> driverDriveRoutes(String driverKey, String sessionId) async => throw const CmatException('slow', status: 503);
}

class ReportHarness extends Harness {
  @override
  FakeCmatClient newClient(Uri u) => ReportClient(u);
  ReportClient get c => state.client as ReportClient;
}

/// Ten pings going north, about 550 m apart.
List<DrivePing> drive({int n = 10}) => [
      for (var i = 0; i < n; i++)
        DrivePing(id: 'p$i', ts: t0.add(Duration(minutes: i)), lat: 40.1 + i * 0.005, lon: -82.93, noiseFloorDbm: -110, speedMps: 9, echoes: i.isOdd ? const [] : const [Echo(repeater: 'a1b2', snrDb: 6, hops: 1)]),
    ];

Future<ReportHarness> open(WidgetTester t, {String id = 'd1', bool account = false, Companion companion = const Companion(), List<DrivePing>? pings, Object? error, Future<void> Function(ReportHarness h)? before}) async {
  useTallScreen(t);
  final h = ReportHarness();
  if (account) h.approveKey();
  h.cache.items = const [RepeaterRef(key: 'a1b2c3d4', name: 'Westerville North', lat: 40.1, lon: -82.93)];
  h.store.seed(DriveSession(id: 'd1', startedAt: t0, endedAt: t0.add(const Duration(minutes: 9)), companion: companion), pings ?? drive());
  await h.state.init();
  if (account) {
    h.c
      ..error = error
      ..siteConfigResult = const SiteConfig(region: RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com'), capabilities: {'driverAccount'});
    await h.state.refreshUploadSiteConfig(force: true);
  }
  await before?.call(h);
  await t.pumpWidget(MeshSonarApp(state: h.state));
  await t.pump();
  openDriveReport(t.element(find.byType(Scaffold).first), id);
  await t.pumpAndSettle();
  return h;
}

final _list = find.descendant(of: find.byKey(const Key('report-list')), matching: find.byType(Scrollable)).first;

Future<File> _sent(WidgetTester t, ReportHarness h, ReportFile kind) async {
  final button = find.byKey(Key('report-send-${kind.name}'));
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pump();
  await waitForRealIo(t, () => h.shared.isNotEmpty);
  expect(h.shared, isNotEmpty, reason: h.state.diagnostics.lines.lastOrNull);
  final f = h.shared.removeLast();
  await t.pumpAndSettle();
  return f;
}

void main() {
  testWidgets('a drive on this phone opens without an account, with its figures and repeaters', (t) async {
    final h = await open(t);
    expect(find.byKey(const Key('report-tiles')), findsOneWidget);
    expect(find.text('5 of 10'), findsOneWidget);
    expect(h.c.asked, isEmpty);
    await t.scrollUntilVisible(find.byKey(const Key('report-repeaters')), 400, scrollable: _list);
    expect(find.descendant(of: find.byKey(const Key('report-repeaters')), matching: find.text('Westerville North')), findsOneWidget);
    expect(find.byKey(const Key('report-routes-card')), findsNothing);
  });

  testWidgets('a drive that is only on the server opens too; routes that fail can be asked for again', (t) async {
    await open(t, id: 'server-only', account: true);
    expect(find.text('10 of 10'), findsOneWidget);
    expect(find.text('3 new map cells'), findsOneWidget);
    expect(find.textContaining('From the server'), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const Key('report-routes-card')), 400, scrollable: _list);
    expect(find.text('The routes could not be loaded.'), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const Key('weather-credit')), 400, scrollable: _list);
  });

  testWidgets('a drive neither the phone nor the server has says so', (t) async {
    await open(t, id: 'gone', account: true, error: const CmatException('no such drive', status: 404));
    expect(find.text('This drive is not on this phone or on the server.'), findsOneWidget);
    expect(find.byKey(const Key('report-retry')), findsNothing);
  });

  testWidgets('no connection: the phone\'s copy still opens; a practice drive is never asked about', (t) async {
    final h = await open(t, account: true, error: const CmatException('offline'));
    expect(h.c.asked, ['d1']);
    expect(find.text('5 of 10'), findsOneWidget);
    final p = await open(t, account: true, companion: const Companion(firmware: 'v1.9.0-sim'));
    expect(p.c.asked, isEmpty);
  });

  testWidgets('a drive with no pings says so and offers only its file', (t) async {
    await open(t, pings: const []);
    expect(find.byKey(const Key('report-empty')), findsOneWidget);
    await t.tap(find.byKey(const Key('report-export')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('report-send-pdf')), findsNothing);
    expect(find.byKey(const Key('share-drive-file')), findsOneWidget);
  });

  testWidgets('Customize takes a section away and keeps the choice', (t) async {
    final h = await open(t);
    expect(find.byKey(const Key('report-map')), findsOneWidget);
    await t.tap(find.byKey(const Key('report-customize')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('report-show-map')));
    await t.pumpAndSettle();
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('report-map')), findsNothing);
    expect(uiPrefsFor(h.state).driveReport, isNotNull);
  });

  testWidgets('a repeater has its own page', (t) async {
    await open(t);
    final row = find.descendant(of: find.byKey(const Key('report-repeaters')), matching: find.text('Westerville North'));
    await t.scrollUntilVisible(row, 400, scrollable: _list);
    await t.ensureVisible(row);
    await t.pumpAndSettle();
    await t.tap(row);
    await t.pumpAndSettle();
    expect(find.text('Every time you heard it direct'), findsOneWidget);
  });

  testWidgets('picture, PDF and spreadsheet are real files; the spreadsheet has no place at the start and end', (t) async {
    final h = await open(t);
    await t.tap(find.byKey(const Key('report-export')));
    await waitForRealIo(t, () => find.byKey(const Key('report-preview')).evaluate().isNotEmpty);
    await t.pumpAndSettle();
    final kinds = {ReportFile.picture: 'drive-2026-10-16.png', ReportFile.pdf: 'drive-report-2026-10-16.pdf', ReportFile.sheet: 'drive-2026-10-16.csv'};
    for (final MapEntry(key: kind, value: name) in kinds.entries) {
      final f = await _sent(t, h, kind), bytes = (await t.runAsync(f.readAsBytes))!;
      expect(f.path, endsWith(name));
      switch (kind) {
        case ReportFile.picture:
          expect(bytes.sublist(1, 4), 'PNG'.codeUnits);
        case ReportFile.pdf:
          expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
        case ReportFile.sheet:
          final csv = utf8.decode(bytes);
          expect(csv, contains('40.12'));
          expect(csv, isNot(contains('40.1,')), reason: 'the start');
          expect(csv, isNot(contains('40.145')), reason: 'the end');
      }
    }
  });

  testWidgets('a privacy zone is cut out even when the start and end are shown', (t) async {
    final h = await open(t, before: (h) async {
      await h.state.privacyZones.ensureLoaded();
      await h.state.privacyZones.setZones(const [PrivacyZone(lat: 40.12, lon: -82.93, radiusM: 300)]);
    });
    await t.tap(find.byKey(const Key('report-export')));
    await t.pumpAndSettle();
    final hide = find.byKey(const Key('report-hide-ends'));
    await t.ensureVisible(hide);
    await t.pumpAndSettle();
    await t.tap(hide);
    await t.pumpAndSettle();
    final sheet = find.byKey(const Key('report-send-sheet'));
    await t.ensureVisible(sheet);
    await waitForRealIo(t, () => t.widget<OutlinedButton>(sheet).onPressed != null);
    final csv = (await t.runAsync((await _sent(t, h, ReportFile.sheet)).readAsString))!;
    expect(csv, contains('40.1,'), reason: 'the start is shown now');
    expect(csv, isNot(contains('40.12,')), reason: 'the zone is not');
  });
}
