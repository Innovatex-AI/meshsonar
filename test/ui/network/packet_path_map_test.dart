// MAP slice 5 (app half): the packet detail's small route map (page `path`): the numbered, named hops from the packet's resolved
// path, solid for a unique hop and dashed for a likely one; a hop nobody can place is listed and breaks the line; no map without
// the definition's `symbols.path` (build 73).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/map_definition.dart';
import 'package:meshsonar/core/v1/packet_paths.dart';
import 'package:meshsonar/core/v1/packets_api.dart';
import 'package:meshsonar/ui/map/active_map_definition.dart';
import 'package:meshsonar/ui/map/still/paths_view.dart';
import 'package:meshsonar/ui/network/packets/packet_detail_body.dart';
import 'package:meshsonar/ui/theme.dart';
import '../../support/definition_v1.dart';

Map<String, dynamic> _node(String key, String name) => {'key': key, 'name': name, 'role': 'repeater'};

PacketDetail _detail() {
  final j = jsonDecode(File('test/fixtures/analyzer/packet-detail.advert-first-party.json').readAsStringSync()) as Map<String, dynamic>;
  final d = (j['data'] as Map).cast<String, dynamic>();
  Map<String, dynamic> hop(int i, String prefix, String conf, {double? lat}) {
    final key = '$prefix${'0' * 62}';
    return {
      'index': i,
      'prefix': prefix,
      'confidence': conf,
      if (conf == 'unique' || conf == 'likely') 'node': _node(key, 'Node $prefix'),
      if (lat != null)
        'candidates': [
          {'node': _node(key, 'Node $prefix'), 'position': {'lat': lat, 'lon': -83.0 + i * 0.05}, 'score': 0.9}
        ],
      'candidatesTotal': 1,
      'evidence': <String>[],
    };
  }

  d['paths'] = [
    {
      'id': 'p1',
      'hops': [hop(0, '4f', 'unique', lat: 40.0), hop(1, 'a1', 'likely', lat: 40.05), hop(2, 'b2', 'unknown'), hop(3, 'c3', 'unique', lat: 40.1)],
      'observationIds': ['o1'],
    },
  ];
  return PacketDetail.fromV1(d);
}

Widget _app(PacketDetail d) => MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: Scaffold(body: PacketDetailBody(d: d, expandSections: true)),
    );

void main() {
  void useLive() {
    ActiveMapDefinition.notifier.value = MapDefinition.parse(File('test/fixtures/map_v2/definition-v2-minor7-cmh.json').readAsStringSync());
    addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
  }

  test('unique is sure, likely is likely, and a hop nobody can place keeps its number and has no position', () {
    final p = packetPathItems(_detail().paths, const []).single;
    expect([for (final h in p.hops) (h.n, h.sure, h.placed)], [(1, true, true), (2, false, true), (3, false, false), (4, true, true)]);
    expect(p.hops.first.name, 'Node 4f');
    // 1-2 is likely (one end likely); 2-3 and 3-4 are broken by the hop with no position
    expect([for (final l in p.legs()) l.sure], [false]);
  });

  testWidgets('with symbols.path the packet page draws the route map, its discs and its key', (t) async {
    useLive();
    t.view.physicalSize = const Size(1170, 6000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(_detail()));
    await t.pump();
    expect(find.byKey(const Key('packet-path-map')), findsOneWidget);
    final legs = (t.widget<CustomPaint>(find.byKey(const Key('paths-lines'))).painter! as PathsPainter).legs;
    expect([for (final l in legs) l.sure], [true, false], reason: 'from the place in the advert to the first repeater, then a likely one');
    expect(find.byKey(const Key('paths-pick')), findsNothing, reason: 'one path: nothing to pick');
    expect(find.text('1 of 4 hops has no position: listed, not drawn.'), findsOneWidget);
    expect(find.text('3 · Node 4f'), findsNothing);
    expect(find.text('1 · Node 4f'), findsOneWidget);
  });

  testWidgets('without symbols.path the packet page has no route map (build 73)', (t) async {
    ActiveMapDefinition.notifier.value = definitionV1;
    addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
    t.view.physicalSize = const Size(1170, 6000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(_detail()));
    await t.pump();
    expect(find.byKey(const Key('packet-path-map')), findsNothing);
    expect(find.byKey(const Key('path-key')), findsNothing);
  });

  group('no repeater on the path', () {
    PacketDetail none({required bool direct}) {
      final j = jsonDecode(File('test/fixtures/analyzer/packet-detail.advert-first-party.json').readAsStringSync()) as Map<String, dynamic>;
      final d = (j['data'] as Map).cast<String, dynamic>();
      (d['decoded'] as Map).remove('advert');
      d['paths'] = [
        {'id': 'p1', 'hops': <Object>[], 'observationIds': <String>[], if (direct) 'direction': 'remaining'},
      ];
      return PacketDetail.fromV1(d);
    }

    for (final (direct, says, not) in [
      (false, 'Straight from the sender: no repeater carried it', 'Direct packet: no repeater left ahead'),
      // A direct packet drops each repeater as it passes: that none is left does not say none carried it.
      (true, 'Direct packet: no repeater left ahead', 'Straight from the sender: no repeater carried it'),
    ]) {
      testWidgets(direct ? 'a direct packet' : 'heard straight from its sender', (t) async {
        useLive();
        t.view.physicalSize = const Size(1170, 6000);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        await t.pumpWidget(_app(none(direct: direct)));
        await t.pump();
        expect(find.text(says), findsWidgets);
        expect(find.text(not), findsNothing);
        expect(find.byKey(const Key('packet-paths-none')), findsNothing);
        expect(find.text('Every hop'), findsNothing);
        expect(find.byKey(const Key('packet-show-on-map')), findsNothing);
      });
    }

    for (final paths in [<Object>[], <Object>[{'id': 'p1', 'hops': <Object>[], 'observationIds': <String>[]}]]) {
      testWidgets('a trace heard before its first repeater offers no path to draw (${paths.length} paths)', (t) async {
      useLive();
      t.view.physicalSize = const Size(1170, 6000);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final j = jsonDecode(File('test/fixtures/analyzer/packet-detail.advert-first-party.json').readAsStringSync()) as Map<String, dynamic>;
      final d = (j['data'] as Map).cast<String, dynamic>();
      (d['decoded'] as Map).remove('advert');
      d['type'] = 9;
      d['paths'] = paths;
      await t.pumpWidget(_app(PacketDetail.fromV1(d)));
      await t.pump();
      expect(find.text('Heard before a repeater passed it on.'), findsOneWidget);
      expect(find.text('Trace hops'), findsNothing, reason: 'nothing to open');
      expect(find.text('Straight from the sender: no repeater carried it'), findsNothing, reason: 'said once');
      expect(find.byKey(const Key('packet-show-on-map')), findsNothing);
      expect(find.byKey(const Key('packet-map-note')), findsNothing);
    });
    }
  });
}
