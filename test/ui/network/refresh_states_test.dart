// Network lists that are already on screen, when the next read fails: a refresh that fails keeps the rows, a page of
// older rows that fails is not asked for again by scrolling, and "My nodes" finds a node on any page.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/v1/nodes_api.dart';
import 'package:meshsonar/core/v1/packets_api.dart' show PacketsApi;
import 'package:meshsonar/ui/network/network_context.dart';
import 'package:meshsonar/ui/network/nodes/nodes_section.dart';
import 'package:meshsonar/ui/network/nodes/observers_directory.dart';
import 'package:meshsonar/ui/network/packets/packet_list_view.dart';
import 'package:meshsonar/ui/theme.dart';

const base = 'https://cmh.meshsonar.com';
Map<String, dynamic> fixture(String name) => jsonDecode(File('test/fixtures/analyzer/$name.json').readAsStringSync()) as Map<String, dynamic>;
http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
http.Response busy() => json({
      'error': {'code': 'rate_limited', 'message': 'internal words', 'requestId': 'r'}
    }, 429);

Widget app(Widget child) => MaterialApp(theme: meshSonarTheme(Brightness.dark), home: Scaffold(body: child));

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

void size(WidgetTester t, Size s) {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  late NetworkFavouritesStore store;
  setUp(() {
    resetV1NotLive();
    store = NetworkFavouritesStore();
    debugResetNetworkFavourites(store);
  });
  tearDown(() => nodesApiFactory = (b) => NodesApi(b));

  Future<void> pullDown(WidgetTester t, Finder list) async {
    await t.fling(list, const Offset(0, 400), 1200);
    await settle(t);
    await settle(t);
  }

  testWidgets('My nodes: a starred node on the second page is found', (t) async {
    size(t, const Size(402, 874));
    final all = fixture('nodes');
    final rows = (all['data'] as List).cast<Map<String, dynamic>>();
    final last = rows.last;
    nodesApiFactory = (b) => NodesApi(b, client: MockClient((r) async {
          final second = r.url.queryParameters['cursor'] != null;
          return json({
            ...all,
            'data': second ? [last] : rows.take(rows.length - 1).toList(),
            'page': {'limit': 100, 'next': second ? null : 'c2'},
          });
        }));
    store.toggleFavourite(FavouriteKind.node, last['key'] as String);
    await t.pumpWidget(app(const NodeDirectoryView(baseUrl: base, regionSlug: 'cmh')));
    await settle(t);
    await t.tap(find.byKey(const Key('nodes-mine')));
    await settle(t);
    expect(find.byKey(Key('node-row-${last['key']}')), findsOneWidget);
    expect(find.byKey(const Key('nodes-empty')), findsNothing);
  });

  testWidgets('nodes: a refresh that fails keeps the list and says so', (t) async {
    size(t, const Size(402, 874));
    var fail = false;
    nodesApiFactory = (b) => NodesApi(b, client: MockClient((r) async => fail ? busy() : json(fixture('nodes'))));
    await t.pumpWidget(app(const NodeDirectoryView(baseUrl: base, regionSlug: 'cmh')));
    await settle(t);
    expect(find.text('Hilltop RPT'), findsOneWidget);
    fail = true;
    await pullDown(t, find.byKey(const Key('nodes-list')));
    expect(find.text('Hilltop RPT'), findsOneWidget);
    expect(find.text('Could not refresh. Too many requests just now. Try again in a minute.'), findsOneWidget);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('observers: a refresh that fails keeps the list and says so', (t) async {
    size(t, const Size(402, 874));
    var fail = false;
    nodesApiFactory = (b) => NodesApi(b, client: MockClient((r) async => fail ? busy() : json(fixture('observers'))));
    await t.pumpWidget(app(const ObserversDirectoryView(baseUrl: base, regionSlug: 'cmh')));
    await settle(t);
    expect(find.byKey(const Key('observers-intro')), findsOneWidget);
    fail = true;
    await pullDown(t, find.byKey(const Key('observers-list')));
    expect(find.byKey(const Key('observers-intro')), findsOneWidget);
    expect(find.byKey(const Key('observers-error')), findsNothing);
    expect(find.textContaining('Could not refresh.'), findsOneWidget);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('packets: older rows that fail are asked for once, then only by the button', (t) async {
    size(t, const Size(402, 400));
    final first = fixture('packets');
    first['page'] = {'limit': 50, 'next': 'c2', 'prev': null};
    var older = 0, fail = true;
    final client = MockClient((r) async {
      if (r.url.path == '/v1/packets' && r.url.queryParameters['cursor'] != null) {
        older++;
        return fail ? busy() : json({...first, 'data': [], 'page': {'limit': 50, 'next': null}});
      }
      if (r.url.path == '/v1/packets') return json(first);
      return json({'error': {'code': 'not_found', 'message': 'x', 'requestId': 'r'}}, 404);
    });
    await t.pumpWidget(app(PacketListView(baseUrl: base, regionSlug: 'cmh', api: PacketsApi(base, client: client), pollEvery: const Duration(hours: 1))));
    await settle(t);
    final list = find.byKey(const Key('packets-list'));
    for (var i = 0; i < 6; i++) {
      await t.drag(list, const Offset(0, -900));
      await settle(t);
    }
    expect(older, 1, reason: 'scrolling at the end must not ask over and over');
    expect(find.text('Older packets did not load. Try again'), findsOneWidget);
    fail = false;
    await t.tap(find.byKey(const Key('packets-more')));
    await settle(t);
    expect(older, 2);
    expect(find.text('No older packets in this window.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
