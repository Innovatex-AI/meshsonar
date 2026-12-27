// A search inside one region also names the nodes of the other regions, each with its region.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/region_lookup.dart';
import 'package:meshsonar/core/v1/nodes_api.dart';
import 'package:meshsonar/core/v1/search_api.dart';
import 'package:meshsonar/ui/network/network_search.dart';
import 'package:meshsonar/ui/network/nodes/nodes_section.dart';
import 'package:meshsonar/ui/network/other_regions.dart';
import 'package:meshsonar/ui/theme.dart';

final key = 'fe' * 32;
Map<String, Object?> node(String k, String name, String? region) => {
      'kind': 'node',
      'match': 'name',
      'url': 'https://${region ?? 'www'}.meshsonar.com/nodes/$k',
      'region': region,
      'node': {'key': k, 'name': name, 'role': 'repeater'},
    };

void main() {
  final asked = <Uri>[];
  var hub = <Map<String, Object?>>[];
  var hubStatus = 200;

  setUp(() {
    asked.clear();
    hub = [node(key, 'StillMesh', 'day'), node('ab' * 32, 'Still Creek', 'cmh'), node('cd' * 32, 'Stillwater', null)];
    hubStatus = 200;
    searchApiFactory = (b) => SearchApi(b, client: MockClient((r) async {
          asked.add(r.url);
          final onHub = r.url.host == 'meshsonar.com';
          if (onHub && hubStatus != 200) return http.Response(jsonEncode({'error': {'code': 'unavailable', 'message': 'x', 'requestId': 'r'}}), hubStatus, headers: {'content-type': 'application/json'});
          return http.Response(
              jsonEncode({
                'data': {'query': 'x', 'results': onHub ? hub : const [], 'truncated': const {}},
                'meta': {'apiVersion': '1.0', 'generatedAt': '2026-12-27T00:00:00Z'},
              }),
              200,
              headers: {'content-type': 'application/json'});
        }));
  });
  tearDown(() => searchApiFactory = (b) => SearchApi(b));

  test('the address of every region', () {
    expect(everyRegionUrl('https://cmh.meshsonar.com'), 'https://meshsonar.com');
    expect(everyRegionUrl('https://meshsonar.com'), isNull);
    expect(everyRegionUrl('http://127.0.0.1:5361'), isNull);
  });

  test('only nodes of other regions, asked of the main site', () async {
    final hits = await searchOtherRegions('https://cmh.meshsonar.com', 'still', region: 'cmh');
    expect(hits!.map((h) => h.title), ['StillMesh']);
    expect(hits.single.request!.nodeKey, key);
    expect(asked.single.host, 'meshsonar.com');
    expect(asked.single.queryParameters['kinds'], 'node');
    hubStatus = 503;
    expect(await searchOtherRegions('https://cmh.meshsonar.com', 'still', region: 'cmh'), isNull);
  });

  Future<void> sheet(WidgetTester t, {double scale = 1}) async {
    t.view.physicalSize = const Size(375, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final sc = ScrollController();
    addTearDown(sc.dispose);
    await t.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.dark),
      home: MediaQuery(
        data: MediaQueryData(size: const Size(375, 800), textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: NetworkSearchSheet(
              controller: sc, region: const RegionIndexEntry(code: 'CMH', slug: 'cmh', name: 'Columbus, OH', url: 'https://cmh.meshsonar.com'), local: const LocalSearchIndex(nodes: [], regions: [], region: 'cmh')),
        ),
      ),
    ));
    await t.enterText(find.byKey(const Key('network-search-input')), 'stillmesh');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  testWidgets('the search of a region says that another region has the node', (t) async {
    await sheet(t);
    expect(find.text('Nothing in Columbus, OH matches "stillmesh".'), findsOneWidget);
    expect(find.text('In other regions'), findsOneWidget);
    expect(find.text('StillMesh'), findsOneWidget);
    expect(find.textContaining('DAY'), findsOneWidget);
  });

  testWidgets('no region has it: that is said too; a failed read says nothing', (t) async {
    hub = [];
    await sheet(t);
    expect(find.text('No node in another region matches either.'), findsOneWidget);
    hubStatus = 503;
    await t.enterText(find.byKey(const Key('network-search-input')), 'stillm');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('other-regions-note')), findsNothing);
  });

  testWidgets('large text fits', (t) async {
    await sheet(t, scale: 2.5);
    expect(t.takeException(), isNull);
    expect(find.byType(OtherRegionHits), findsOneWidget);
  });

  testWidgets('the node list of a region names the match in another region, and only for a search', (t) async {
    nodesApiFactory = (b) => NodesApi(b,
        client: MockClient((r) async => http.Response(
            jsonEncode({
              'data': const [],
              'page': {'limit': 100, 'next': null, 'approxTotal': 0},
              'meta': {'apiVersion': '1.0', 'generatedAt': '2026-12-27T00:00:00Z'},
            }),
            200,
            headers: {'content-type': 'application/json'})));
    addTearDown(() => nodesApiFactory = (b) => NodesApi(b));
    await t.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: const Scaffold(body: NodeDirectoryView(baseUrl: 'https://cmh.meshsonar.com', regionSlug: 'cmh'))));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(asked, isEmpty);
    await t.enterText(find.byKey(const Key('nodes-search')), 'stillmesh');
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('No node here matches "stillmesh".'), findsOneWidget);
    expect(find.text('In other regions'), findsOneWidget);
    expect(find.text('StillMesh'), findsOneWidget);
    expect(asked.every((u) => u.host == 'meshsonar.com'), isTrue);
  });
}
