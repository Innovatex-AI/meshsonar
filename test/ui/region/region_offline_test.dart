// Offline-first behaviour of every Region tab panel (Repeaters is covered by its own tests):
//  - no network, stored copy: the data plus one "Offline - as of" banner (key region-offline-asof);
//  - no network, nothing stored: an honest "No connection" state (key region-offline-empty) whose Retry refetches;
//  - Live: says it needs a connection, never spins forever, and Retry reconnects.
// The stored copy is what EtagClient serves (a 200 with x-meshsonar-cache: offline + x-meshsonar-as-of); the fakes
// below answer exactly that, the real client path is covered in test/core/region_offline_api_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/etag_client.dart';
import 'package:meshsonar/core/region_overview_api.dart';
import 'package:meshsonar/core/region_stats_api.dart';
import 'package:meshsonar/ui/region/overview_panel.dart';
import 'package:meshsonar/ui/region/region_common.dart';
import 'package:meshsonar/ui/region/stats_panel.dart' show regionStatsApiFactory;
import 'package:meshsonar/ui/theme.dart';

const _asOfKey = Key('region-offline-asof');
const _emptyKey = Key('region-offline-empty');
const _retryKey = Key('region-offline-retry');

/// How the fake network behaves: [offline] = no connection; [stored] = EtagClient has a copy to serve.
class Net {
  bool offline = true;
  bool stored = false;
  DateTime asOf = DateTime.now().toUtc().subtract(const Duration(hours: 2));
  int calls = 0;

  /// Answers like the app's EtagClient: live 200, the stored copy flagged offline, or a socket error.
  Future<http.Response> answer(http.Request r, Object? Function(String name) body) async {
    calls++;
    final name = r.url.pathSegments.last;
    final b = body(name);
    if (!offline) return http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json'});
    if (!stored) throw const SocketException('Network is unreachable');
    return http.Response(jsonEncode(b), 200, headers: {
      'content-type': 'application/json',
      cacheSourceHeader: 'offline',
      cacheAsOfHeader: asOf.toIso8601String(),
    });
  }

  MockClient client(Object? Function(String name) body) => MockClient((r) => answer(r, body));
}

const _status = {'state': 'ready', 'reason': null, 'computedAt': '2026-10-24T10:00:00Z', 'source': 'meshsonar'};

Object? _overviewBody(String name) => switch (name) {
      'region-overview' => {
          'status': _status,
          'packets24h': 612,
          'observersOnline': 1,
          'observersTotal': 9,
          'repeaters': 326,
          'repeatersHeard24h': 64,
          'packetsPerHour': [],
          'recentEvents': [],
        },
      _ => {
          'status': _status,
          'rows': [
            {'key': 'abcdef0123456789', 'name': 'OH.COL.OBS1', 'online': true},
          ],
        },
    };

Widget _wrap(Widget child, {bool scroll = true}) => MaterialApp(
      theme: meshSonarTheme(Brightness.dark),
      home: Scaffold(body: scroll ? SingleChildScrollView(child: child) : child),
    );

Future<void> _tapRetry(WidgetTester t) async {
  await t.ensureVisible(find.byKey(_retryKey));
  await t.tap(find.byKey(_retryKey));
  await t.pumpAndSettle();
}

void main() {
  tearDown(() {
    regionApiFactory = (b) => RegionOverviewApi(b);
    regionStatsApiFactory = (b) => RegionStatsApi(b);
  });

  test('offline label text', () {
    final now = DateTime.utc(2026, 10, 24, 12);
    expect(offlineAsOfText(now.subtract(const Duration(hours: 3)), now: now), 'Offline - as of 3 h ago');
    expect(oldestAsOf([null, now, now.subtract(const Duration(hours: 1))]), now.subtract(const Duration(hours: 1)));
    expect(oldestAsOf([null, null]), isNull);
  });

  group('overview', () {
    testWidgets('stored copy: data plus Offline - as of', (t) async {
      final net = Net()..stored = true;
      regionApiFactory = (b) => RegionOverviewApi(b, client: net.client(_overviewBody));
      await t.pumpWidget(_wrap(const OverviewPanel(baseUrl: 'https://cmh.example', regionSlug: 'cmh')));
      await t.pumpAndSettle();
      expect(find.text('612'), findsOneWidget);
      expect(find.byKey(_asOfKey), findsOneWidget);
      expect(find.textContaining('Offline - as of 2 h ago'), findsOneWidget);
      expect(find.byKey(_emptyKey), findsNothing);
    });

    testWidgets('nothing stored: No connection, Retry loads once online', (t) async {
      final net = Net();
      regionApiFactory = (b) => RegionOverviewApi(b, client: net.client(_overviewBody));
      await t.pumpWidget(_wrap(const OverviewPanel(baseUrl: 'https://cmh.example', regionSlug: 'cmh')));
      await t.pumpAndSettle();
      expect(find.byKey(_emptyKey), findsOneWidget);
      expect(find.text('No connection'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      net.offline = false;
      await _tapRetry(t);
      expect(find.byKey(_emptyKey), findsNothing);
      expect(find.text('612'), findsOneWidget);
      expect(find.byKey(_asOfKey), findsNothing, reason: 'a live answer is not labelled offline');
    });
  });
}
