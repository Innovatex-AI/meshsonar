// My repeaters (app 1.0, build 100): one hub call with the person's keys, worst first, Active/Quiet/Not heard lately figures, the alerts card
// (on sends the list, Change picks the quiet time, Turn off), the empty state, and the owner card on a repeater's page.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/app/my_repeater_alerts.dart';
import 'package:meshsonar/core/repeater_watch_api.dart';
import 'package:meshsonar/core/v1/insights_api.dart';
import 'package:meshsonar/core/v1/v1_client.dart' show resetV1NotLive;
import 'package:meshsonar/ui/my_repeaters/my_repeaters_common.dart';
import 'package:meshsonar/core/v1/nodes_api.dart' show NodesApi, nodesApiFactory;
import 'package:meshsonar/ui/my_repeaters/my_repeaters_screen.dart';
import 'package:meshsonar/ui/my_repeaters/repeater_graphs.dart';
import 'package:meshsonar/ui/my_repeaters/owner_card.dart';
import 'package:meshsonar/ui/network/network_context.dart';
import 'package:meshsonar/ui/theme.dart';

const k1 = '4f199584624bb836b6236a1becf56c22dc204f37e5775eda542895a88c4c164c';
const k2 = 'c48e58a12ba6d3040af2806c373e80452ef09c6a06b4d67eb82fa9cd3b69af65';
const k3 = 'd1a761a8d6478b879df8a2278225f4fc2c10d2f925f537c6cdd7921c7f147a0f';
const k4 = 'e2b761a8d6478b879df8a2278225f4fc2c10d2f925f537c6cdd7921c7f147a0f';

http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> repeaters() => {
      'data': {
        'columns': ['key', 'name', 'role', 'status', 'lastHeardAt', 'relays1h', 'relays24h', 'relays7d', 'adverts7d', 'snrMean7d', 'observers7d', 'trafficShare', 'bridge', 'uptime7d'],
        'rows': [
          [k1, 'Hilltop RPT', 'repeater', 'active', '2026-12-07T05:56:00.000Z', 3, 1843, 9000, 40, 6.25, 4, 0.123, null, 98.4],
          [k2, 'Kestrel-07', 'companion', 'active', null, null, null, null, null, null, null, null, null, null],
          [k3, 'Westside RPT', 'repeater', 'silent', '2026-11-20T11:50:00.000Z', 0, 0, 2, 1, null, 1, 0.0, null, 12.0],
          [k4, 'Library room', 'room', 'degraded', '2026-12-04T20:00:00.000Z', 0, 2, 40, 3, -4.5, 2, 0.0, null, 51.0],
        ],
        'total': 4,
        'truncated': false,
        'links': null,
        'missing': [],
      },
      'meta': {
        'apiVersion': '1.0',
        'generatedAt': '2026-12-07T06:00:00.000Z',
        'dataAt': '2026-12-07T05:59:00.000Z',
        'status': {'state': 'ready', 'reason': null},
      },
    };

void main() {
  final seen = <Uri>[];
  final watchCalls = <http.Request>[];
  final now = DateTime.utc(2026, 12, 7, 6);

  MyRepeaterAlerts alerts({bool supported = true}) {
    final c = MockClient((r) async {
      watchCalls.add(r);
      if (r.method == 'DELETE') return json({'removed': true});
      final b = jsonDecode(r.body) as Map;
      return json({
        'device': {'quietMin': b['quietMin'], 'enabled': true},
        'repeaters': [
          for (final x in b['repeaters'] as List) {'key': x['key'], 'state': 'ok', 'quietAfterMin': x['key'] == k4 ? 720 : b['quietMin']},
        ],
      });
    });
    return MyRepeaterAlerts(
      baseUrl: () => Uri.parse('https://meshsonar.com'),
      driverKey: () => 'drv',
      registerPush: () async => (token: 'ab12', env: 'sandbox'),
      apiFactory: (b) => RepeaterWatchApi(b, client: c),
      pushSupported: () => supported,
    );
  }

  setUp(() {
    resetV1NotLive();
    seen.clear();
    watchCalls.clear();
    debugResetNetworkFavourites();
    debugSetMyRepeaterAlerts(alerts());
    insightsApiFactory = (b) => InsightsApi(b, client: MockClient((r) async {
          seen.add(r.url);
          return r.url.path == '/v1/insights/repeaters' ? json(repeaters()) : http.Response('<html>', 404);
        }));
  });
  tearDown(() {
    insightsApiFactory = (b) => InsightsApi(b);
    debugSetMyRepeaterAlerts(null);
  });

  Future<void> star(Iterable<String> keys) async {
    final store = NetworkFavouritesStore();
    debugResetNetworkFavourites(store);
    for (final k in keys) {
      await store.toggleFavourite(FavouriteKind.node, k);
    }
  }

  Future<void> pump(WidgetTester t, Widget w, {double width = 375}) async {
    t.view.physicalSize = Size(width, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: w));
    await t.pumpAndSettle();
  }

  testWidgets('nothing starred or claimed: how to add one, and no call', (t) async {
    await pump(t, MyRepeatersScreen(clock: () => now));
    expect(find.byKey(const Key('my-repeaters-empty')), findsOneWidget);
    expect(find.byKey(const Key('my-repeaters-claim-empty')), findsOneWidget);
    expect(find.byKey(const Key('my-repeaters-find')), findsOneWidget);
    expect(seen, isEmpty);
  });

  testWidgets('one hub call with the keys; repeaters and rooms only, worst first; Active/Quiet/Not heard lately figures', (t) async {
    // a server without the cards and the check-up
    addTearDown(() => nodesApiFactory = NodesApi.new);
    nodesApiFactory = (b) => NodesApi(b, client: MockClient((_) async => http.Response('{"error":{"code":"not_found","message":"No /v1 endpoint","requestId":"r"}}', 404, headers: {'content-type': 'application/json'})));
    await star([k1, k2, k3, k4]);
    await pump(t, MyRepeatersScreen(clock: () => now));
    final asked = seen.single;
    expect(asked.host, 'meshsonar.com');
    expect(asked.path, '/v1/insights/repeaters');
    expect(asked.queryParameters['keys']!.split(','), [k1, k2, k3, k4]..sort());
    expect(find.byKey(Key('my-repeater-$k2')), findsNothing, reason: 'a companion is not a repeater');
    final y1 = t.getTopLeft(find.byKey(Key('my-repeater-$k1'))).dy;
    final y3 = t.getTopLeft(find.byKey(Key('my-repeater-$k3'))).dy;
    final y4 = t.getTopLeft(find.byKey(Key('my-repeater-$k4'))).dy;
    expect(y3 < y4 && y4 < y1, isTrue, reason: 'Not heard lately, then Quiet, then Active');
    expect(t.widget<Text>(find.byKey(const Key('my-repeaters-figure-ok'))).data, '1');
    expect(t.widget<Text>(find.byKey(const Key('my-repeaters-figure-weak'))).data, '1');
    expect(t.widget<Text>(find.byKey(const Key('my-repeaters-figure-quiet'))).data, '1');
    expect(t.widget<Text>(find.byKey(const Key('my-repeaters-head'))).data, '1 repeater not heard lately');
    expect(find.descendant(of: find.byKey(Key('my-repeater-status-$k3')), matching: find.text('Not heard lately')), findsOneWidget);
    Finder on(String k, String text) => find.descendant(of: find.byKey(Key('my-repeater-$k')), matching: find.text(text));
    expect(on(k1, '1,843 packets'), findsOneWidget, reason: 'passed on in 24 h, from the list itself when the facts did not load');
    expect(on(k1, 'No reading yet'), findsOneWidget);
    expect(on(k1, 'Not known yet'), findsOneWidget, reason: 'neighbors: unknown is never 0');
    expect(find.text('Room server'), findsOneWidget);
    expect(find.byKey(const Key('my-repeaters-updated')), findsOneWidget);
    expect(watchCalls, isEmpty, reason: 'alerts are off: the list stays on the phone');
    expect(t.takeException(), isNull);
  });

  testWidgets('each card draws battery, days and hours from one read of all cards; an unfinished one is asked for again', (t) async {
    final asked = <Uri>[];
    var whole = false;
    addTearDown(() => nodesApiFactory = NodesApi.new);
    nodesApiFactory = (b) => NodesApi(b, client: MockClient((r) async {
          asked.add(r.url);
          return json({
            'data': {
              'cards': [
                {
                  'key': k1,
                  'facts': {'relayed24h': 371, 'relayed7d': 5644, 'batteryMv': 3900, 'batteryAt': '2026-12-06T05:00:00Z', 'neighbours': 20, 'neighboursNotSeen2d': 2, 'strongestNeighbour': {'name': 'Ridge', 'snrDb': 12.8}, 'days': [for (var d = 1; d < 8; d++) ['2026-12-0$d', d * 100, 5000, 9000]]},
                  'series': {'battery': [['2026-12-05T05:00:00Z', 3790], ['2026-12-06T05:00:00Z', 3900]], 'tempC': null, 'tempAt': null, 'hours': {'from': '2026-11-30T07:00:00Z', 'packets': [null, 0, for (var h = 0; h < 166; h++) 5]}},
                },
                if (whole) {'key': k3, 'facts': {'heardOutside': true}, 'series': {'battery': [], 'hours': null}},
              ],
              'pending': [], 'missing': [],
            },
            'meta': {'apiVersion': '1.0', 'generatedAt': '2026-12-07T06:00:00.000Z', 'dataAt': null, 'status': {'state': whole ? 'ready' : 'partial', 'reason': null}},
          });
        }));
    await star([k1, k3]);
    for (final width in [375.0, 834.0]) {
      whole = false;
      asked.clear();
      await t.pumpWidget(const SizedBox());
      await pump(t, MyRepeatersScreen(clock: () => now), width: width);
      Finder on(String k, Finder f) => find.descendant(of: find.byKey(Key('my-repeater-$k')), matching: f);
      expect(asked.first.path, '/v1/repeater-cards');
      expect(asked.first.queryParameters['keys']!.split(','), containsAll([k1, k3]));
      expect(on(k1, find.byType(BatteryLine)), findsOneWidget);
      expect(on(k1, find.byType(DayColumns)), findsOneWidget);
      expect(on(k1, find.byType(HourStrip)), findsOneWidget);
      expect(on(k1, find.text('Strongest Ridge, 12.8 dB')), findsOneWidget);
      expect(on(k3, find.text('Loading')), findsWidgets);
      whole = true;
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect(asked, hasLength(2));
      expect(on(k3, find.text('Not counted')), findsOneWidget);
      expect(on(k3, find.byType(HourStrip)), findsNothing);
      expect(on(k3, find.text('Loading')), findsNothing);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('alerts: Turn on sends the three repeaters, Change sets 1 hour, Turn off forgets this phone', (t) async {
    await star([k1, k2, k3, k4]);
    await pump(t, MyRepeatersScreen(clock: () => now));
    await t.tap(find.byKey(const Key('my-repeaters-alerts-on')));
    await t.pumpAndSettle();
    final put = watchCalls.single;
    expect(put.method, 'PUT');
    expect(((jsonDecode(put.body) as Map)['repeaters'] as List).map((e) => (e as Map)['key']).toSet(), {k1, k3, k4});
    expect(find.text('Alerts are on'), findsOneWidget);
    expect(find.textContaining('Alert after 12 hours of silence'), findsOneWidget, reason: 'a rarely heard one waits longer');
    await t.tap(find.byKey(const Key('my-repeaters-alerts-change')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('quiet-60')));
    await t.pumpAndSettle();
    expect((jsonDecode(watchCalls.last.body) as Map)['quietMin'], 60);
    await t.tap(find.byKey(const Key('my-repeaters-alerts-off')));
    await t.pumpAndSettle();
    expect(watchCalls.last.method, 'DELETE');
    expect(find.byKey(const Key('my-repeaters-alerts-on')), findsOneWidget);
    await t.pump(const Duration(seconds: 3)); // the "Alerts on" toast
    expect(t.takeException(), isNull);
  });

  testWidgets('Remove: a starred one goes at once with its alert, Undo brings it back', (t) async {
    await star([k1, k3]);
    await pump(t, MyRepeatersScreen(clock: () => now));
    await t.tap(find.byKey(const Key('my-repeaters-alerts-on')));
    await t.pumpAndSettle();
    Set<Object?> sent() => ((jsonDecode(watchCalls.last.body) as Map)['repeaters'] as List).map((e) => (e as Map)['key']).toSet();
    expect(sent(), containsAll([k1, k3]));
    await t.tap(find.byKey(const Key('my-repeater-remove-$k3')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('my-repeater-$k3')), findsNothing);
    expect(find.byKey(const Key('my-repeater-$k1')), findsOneWidget);
    expect(find.text('Westside RPT removed.'), findsOneWidget);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('my-repeater-$k3')), findsOneWidget);
    expect(sent(), contains(k3));
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
  });

  testWidgets('Remove by a swipe, down to the last one: the empty page, and the server stops watching it', (t) async {
    await star([k1]);
    // Only the asked one, as the server answers.
    insightsApiFactory = (b) => InsightsApi(b, client: MockClient((r) async {
          final all = repeaters();
          final d = all['data'] as Map<String, dynamic>;
          d['rows'] = [(d['rows'] as List).first];
          return json(all);
        }));
    await pump(t, MyRepeatersScreen(clock: () => now));
    await t.tap(find.byKey(const Key('my-repeaters-alerts-on')));
    await t.pumpAndSettle();
    await t.drag(find.byKey(const Key('my-repeater-$k1')), const Offset(-330, 0));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('my-repeaters-empty')), findsOneWidget);
    expect((jsonDecode(watchCalls.last.body) as Map)['repeaters'], isEmpty);
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('a device without alerts: the button says so and is off', (t) async {
    debugSetMyRepeaterAlerts(alerts(supported: false));
    await star([k1]);
    await pump(t, MyRepeatersScreen(clock: () => now));
    final b = t.widget<FilledButton>(find.byKey(const Key('my-repeaters-alerts-on')));
    expect(b.onPressed, isNull);
    expect(find.text('Not on this device'), findsOneWidget);
  });

  testWidgets('the server is down: plain words and Try again', (t) async {
    await star([k1]);
    insightsApiFactory = (b) => InsightsApi(b, client: MockClient((r) async => http.Response('oops', 500)));
    await pump(t, MyRepeatersScreen(clock: () => now));
    expect(find.byKey(const Key('my-repeaters-error')), findsOneWidget);
    expect(find.byKey(const Key('my-repeaters-retry')), findsOneWidget);
  });

  testWidgets('owner card: only on my repeaters; the switch mutes this one', (t) async {
    Widget page(String key, String role) => Scaffold(body: SingleChildScrollView(child: MyRepeaterOwnerCard(nodeKey: key, name: 'Hilltop RPT', role: role)));
    await pump(t, page(k1, 'repeater'));
    expect(find.byKey(const Key('node-owner-card')), findsNothing, reason: 'not starred or claimed');
    await star([k1, k2]);
    await pump(t, page(k2, 'companion'));
    expect(find.byKey(const Key('node-owner-card')), findsNothing, reason: 'not a repeater');
    await pump(t, page(k1, 'repeater'));
    expect(find.byKey(const Key('node-owner-card')), findsOneWidget);
    expect(find.byKey(const Key('node-owner-manage')), findsNothing, reason: 'Administer, above it on the page, is the one way in');
    expect(find.byKey(const Key('node-owner-all')), findsOneWidget);
    final a = myRepeaterAlertsOf(t.element(find.byKey(const Key('node-owner-card'))));
    await a.setList([(key: k1, label: 'Hilltop RPT')]);
    await a.setEnabled(true);
    await t.pumpAndSettle();
    expect(t.widget<SwitchListTile>(find.byKey(const Key('node-owner-alert'))).value, isTrue);
    await t.tap(find.byKey(const Key('node-owner-alert')));
    await t.pumpAndSettle();
    expect(a.isMuted(k1), isTrue);
    expect((jsonDecode(watchCalls.last.body) as Map)['repeaters'], isEmpty);
  });
}
