// The neighbor and paths maps an owner sees without a login: on the page of a repeater from Contacts and on Administer. Always a map
// and a sentence, also with no data, no network, or a repeater the network never heard.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/v1/nodes_api.dart';
import 'package:meshsonar/ui/repeaters/network_maps.dart';
import 'package:meshsonar/ui/theme.dart';

import 'data.dart';

NodePage pageOf({bool data = true, PacketPosition? at = const PacketPosition(40.05, -82.91), String? reason}) => NodePage(
      detail: NodeDetail(key: kEaston, name: 'Easton', role: 'repeater', position: at, positionReason: reason),
      neighbours: data
          ? [NeighbourRow(node: PacketNode(key: keyOf(0), name: 'Worthington Park', role: 'repeater'), prefix: '20', count: 40, avgSnr: 6, position: const PacketPosition(40.09, -83.01))]
          : const [],
      paths: data ? pathRows() : const [],
    );

Future<void> pumpMaps(WidgetTester t, NodePage p, {double? lat, double? lon, bool neighbours = true}) async {
  await t.pumpWidget(MaterialApp(
    theme: meshSonarTheme(Brightness.light),
    home: Scaffold(body: SingleChildScrollView(child: RepeaterMaps(page: p, baseUrl: 'https://x.test', regionSlug: 'hub', lat: lat, lon: lon, showNeighbours: neighbours, tiles: false))),
  ));
  await t.pump();
}

void main() {
  Finder k(String s) => find.byKey(Key(s));

  testWidgets('both maps, with their counts', (t) async {
    await pumpMaps(t, pageOf());
    expect(k('neighbour-map'), findsOneWidget);
    expect(k('paths-map'), findsOneWidget);
    expect(find.text('Neighbors (1)'), findsOneWidget);
    expect(find.text('Paths through (4)'), findsOneWidget);
    expect(k('maps-place'), findsNothing);
  });

  testWidgets('the count is the one of the repeater page: neighbors not seen for 2 days are named apart', (t) async {
    // Real tablet, 12-26: Contacts said 27 where the repeater's page counts 24 and 3 more.
    NeighbourRow row(int i, Duration ago) => NeighbourRow(
        node: PacketNode(key: keyOf(i), name: 'R$i', role: 'repeater'), prefix: '2$i', count: 4, avgSnr: 6, lastAt: DateTime.now().subtract(ago), position: PacketPosition(40.09 + i / 100, -83.01));
    await pumpMaps(
        t,
        NodePage(
          detail: const NodeDetail(key: kEaston, name: 'Easton', role: 'repeater', position: PacketPosition(40.05, -82.91)),
          neighbours: [row(0, const Duration(hours: 1)), row(1, const Duration(hours: 40)), row(2, const Duration(days: 5))],
          paths: pathRows(),
        ));
    expect(find.text('Neighbors (2)'), findsOneWidget);
    expect(find.text('1 more not seen in 2 days'), findsOneWidget);
  });

  testWidgets('no data yet: the repeater on a map and a sentence for each', (t) async {
    await pumpMaps(t, pageOf(data: false));
    expect(k('maps-place'), findsOneWidget);
    expect(k('maps-neighbours-none'), findsOneWidget);
    expect(k('maps-paths-none'), findsOneWidget);
  });

  testWidgets('a part that did not load is not called empty', (t) async {
    await pumpMaps(t, const NodePage(detail: NodeDetail(key: kEaston, name: 'Easton', role: 'repeater', position: PacketPosition(40.05, -82.91))));
    expect(find.textContaining('did not load'), findsNWidgets(2));
    expect(k('maps-place'), findsOneWidget);
  });

  testWidgets('the advert position is used only when the network simply has none', (t) async {
    await pumpMaps(t, pageOf(data: false, at: null), lat: 40.1, lon: -83.0);
    expect(k('maps-place'), findsOneWidget);
    await pumpMaps(t, pageOf(data: false, at: null, reason: 'off_map'), lat: 40.1, lon: -83.0);
    expect(k('maps-place'), findsNothing);
  });

  for (final (what, code, key) in [('a repeater the network never heard', 404, 'maps-neighbours-none'), ('a server error', 500, 'maps-error')]) {
    testWidgets('$what still shows it on a map with a sentence', (t) async {
      nodesApiFactory = (b) => NodesApi(b, client: MockClient((r) async => http.Response('{"error":{"code":"${code == 404 ? 'not_found' : 'internal'}","message":"No."}}', code, headers: {'content-type': 'application/json'})));
      addTearDown(() => nodesApiFactory = (b) => NodesApi(b));
      await t.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.light),
        home: const Scaffold(body: SingleChildScrollView(child: RepeaterNetworkMaps(nodeKey: kEaston, name: 'Easton', lat: 40.05, lon: -82.91, tiles: false))),
      ));
      expect(k('maps-place'), findsOneWidget);
      expect(k('maps-loading'), findsOneWidget);
      for (var i = 0; i < 40 && k(key).evaluate().isEmpty; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(k(key), findsOneWidget);
      expect(k('maps-place'), findsOneWidget);
    });
  }
}
