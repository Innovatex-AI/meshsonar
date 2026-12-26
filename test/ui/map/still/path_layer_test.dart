// MAP slice 5 (app half): the ONE path layer. Solid for certain links, dashed for likely ones, numbered discs, "N · Name" labels,
// a hop with no position is never drawn and the line stops there, light and dark colours from the definition, and with no
// `symbols.path` / `pages` in the definition every map draws what build 73 drew.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/map_definition.dart';
import 'package:meshsonar/core/map_prefs.dart';
import 'package:meshsonar/core/path_model.dart';
import 'package:meshsonar/ui/map/active_map_definition.dart';
import 'package:meshsonar/ui/map/look_marker.dart';
import 'package:meshsonar/ui/map/map_preview.dart';
import 'package:meshsonar/ui/map/node_symbol.dart' show LookSymbolPainter;
import 'package:meshsonar/ui/map/still/path_layer.dart';
import 'package:meshsonar/ui/map/still/paths_layer.dart';
import 'package:meshsonar/ui/theme.dart';
import 'package:meshsonar/ui/tools/tool_kit.dart';
import '../../../support/definition_v1.dart';

MapDefinition _live() => MapDefinition.parse(File('test/fixtures/map_v2/definition-v2-minor7-cmh.json').readAsStringSync());

void _useLive(WidgetTester? t) {
  ActiveMapDefinition.notifier.value = _live();
  addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
}

PathHop _h(int n, String name, {double? lat = 40.0, double? lon = -83.0, PathCertainty c = PathCertainty.certain}) =>
    PathHop(n: n, name: name, lat: lat == null ? null : lat + n * 0.01, lon: lon == null ? null : lon + n * 0.01, certainty: c);

Future<void> _pump(WidgetTester tester, PathSpec spec, {double zoom = 11}) async {
  final style = MapPathStyle.of(_live())!;
  await tester.pumpWidget(MaterialApp(
    theme: meshSonarTheme(Brightness.light),
    home: SizedBox(
      width: 400,
      height: 400,
      child: MapPreview(
        center: const LatLng(40.02, -82.98),
        zoom: zoom,
        tiles: false,
        overlays: [PathLayer(spec: spec, style: style)],
      ),
    ),
  ));
  await tester.pump();
}

void main() {
  List<PathLeg> legs(PathSpec s) => PathLayer.itemOf(s).legs();
  PathsPainter lines(WidgetTester t) => t.widget<CustomPaint>(find.byKey(const Key('paths-lines'))).painter! as PathsPainter;
  List<String> numbers(WidgetTester t) => [for (final c in (t.widget<CustomPaint>(find.byKey(const Key('paths-numbers'))).painter! as PathChipsPainter).chips) c.text]..sort();

  group('PathSpec', () {
    test('links join consecutive placed hops; certain only when both ends are', () {
      expect(legs(PathSpec(hops: [_h(1, 'A'), _h(2, 'B'), _h(3, 'C', c: PathCertainty.likely)])).map((l) => l.sure), [true, false]);
    });

    test('a hop with no position is not drawn and the line stops there', () {
      final s = PathSpec(hops: [_h(1, 'A'), _h(2, 'B', lat: null), _h(3, 'C'), _h(4, 'D')]);
      expect(s.placed.map((h) => h.n), [1, 3, 4]);
      expect(s.unplaced.map((h) => h.n), [2]);
      // 1-2 and 2-3 are broken by the unplaced hop; only 3-4 is drawn
      expect((legs(s).single.aLat, legs(s).single.aLon), (40.03, -82.97));
    });

    test('the points include the observers', () {
      expect(PathSpec(hops: [_h(1, 'A'), _h(2, 'B')], observers: const [PathObserverPoint(lat: 41, lon: -82)]).points, hasLength(3));
    });
  });

  group('PathLayer', () {
    testWidgets('certain links are solid, likely ones dashed; repeaters are numbered and named "N · Name"', (tester) async {
      _useLive(tester);
      await _pump(tester, PathSpec(hops: [_h(1, 'Alpha'), _h(2, 'Bravo'), _h(3, 'Charlie', c: PathCertainty.likely)]), zoom: 13);
      expect([for (final l in lines(tester).legs) l.dashed], [false, true]);
      expect(numbers(tester), ['1', '2', '3?']);
      expect(find.text('1 · Alpha'), findsOneWidget);
      expect(find.text('2 · Bravo'), findsOneWidget);
      expect(find.text('3? · Charlie'), findsOneWidget);
    });

    testWidgets('out and back over the same repeaters: each is named once with its numbers together, and no name covers another', (tester) async {
      _useLive(tester);
      const there = ['Hill repeater', 'Water tower repeater', 'Church repeater', 'Farm repeater', 'School repeater', 'Mast'];
      PathHop hop(int n, int at) => PathHop(n: n, name: there[at], lat: 39.96 + at * .025, lon: -83.03 + at * .02);
      await _pump(tester, PathSpec(hops: [for (var i = 0; i < 6; i++) hop(i + 1, i), for (var i = 4; i >= 0; i--) hop(11 - i, i)]));
      expect(numbers(tester), ['1, 11', '2, 10', '3, 9', '4, 8', '5, 7', '6']);
      final names = [
        for (final (i, s) in there.indexed)
          for (final e in find.text(i == 5 ? '6 · $s' : '${i + 1}, ${11 - i} · $s').evaluate()) tester.getRect(find.byElementPredicate((x) => x == e)),
      ];
      expect(names.length, greaterThanOrEqualTo(4), reason: 'a name with no room is left out, its number stays');
      for (var a = 0; a < names.length; a++) {
        for (var b = a + 1; b < names.length; b++) {
          expect(names[a].overlaps(names[b]), isFalse);
        }
      }
    });

    testWidgets('two repeaters on nearly one spot share the number mark, and a name has only its own numbers', (tester) async {
      _useLive(tester);
      await _pump(tester, const PathSpec(hops: [
        PathHop(n: 1, name: 'Alpha', lat: 40.02, lon: -82.98),
        PathHop(n: 2, name: 'Bravo', lat: 40.021, lon: -82.98),
        PathHop(n: 3, name: 'Far', lat: 40.08, lon: -82.9),
        PathHop(n: 4, name: 'Bravo', lat: 40.021, lon: -82.98),
        PathHop(n: 5, name: 'Alpha', lat: 40.02, lon: -82.98),
      ]));
      expect(numbers(tester), ['1, 2, 4, 5', '3']);
      expect(find.text('1, 5 · Alpha'), findsOneWidget);
      final mark = PathChipsPainter.boxOf((at: Offset.zero, text: '1, 2, 4, 5', slot: 0, stop: true));
      expect(mark.width, greaterThan(40), reason: 'names keep off all of it');
    });

    testWidgets('an unplaced hop gets no number and no name; the line stops there', (tester) async {
      _useLive(tester);
      await _pump(tester, PathSpec(hops: [_h(1, 'Alpha'), _h(2, 'Bravo', lat: null), _h(3, 'Charlie')]));
      expect(numbers(tester), ['1', '3']);
      expect(find.text('2 · Bravo'), findsNothing);
      expect(lines(tester).legs, isEmpty);
    });

    testWidgets('a set of repeaters: no lines; the observer is drawn with the observer symbol', (tester) async {
      _useLive(tester);
      await _pump(tester, PathSpec(chain: false, hops: [_h(1, 'Alpha'), _h(2, 'Bravo')], observers: const [PathObserverPoint(lat: 40.0, lon: -82.99)]), zoom: 13);
      expect(find.byKey(const Key('paths-lines')), findsNothing);
      expect(tester.widget<LookMarker>(find.byKey(const Key('path-disc-1'))).badge, 1);
      expect(find.text('2 · Bravo'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('path-observers')), matching: find.byWidgetPredicate((w) => w is LookMarker && w.role == 'observer')), findsOneWidget);
    });

    testWidgets('the repeaters follow the Icon size', (tester) async {
      _useLive(tester);
      addTearDown(MapPrefs.shared.resetLook);
      await _pump(tester, PathSpec(hops: [_h(1, 'Alpha')]));
      LookSymbolPainter pin() => tester.widget<CustomPaint>(find.descendant(of: find.byKey(const Key('path-pin-1')), matching: find.byType(CustomPaint)).first).painter! as LookSymbolPainter;
      final normal = pin().markerScale!;
      MapPrefs.shared.iconSize = MapSizeChoice.extraLarge;
      await tester.pump();
      expect(pin().markerScale!, closeTo(normal * 1.5, 1e-9));
    });

    testWidgets('unnumbered (a set of repeaters): no number on the disc, the label is the name', (tester) async {
      _useLive(tester);
      await _pump(tester, PathSpec(chain: false, numbered: false, hops: [_h(1, 'Alpha'), _h(2, 'Bravo')]));
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('1'), findsNothing);
      expect(tester.widget<LookMarker>(find.byKey(const Key('path-disc-1'))).badge, isNull);
    });
  });

  group('PathKey', () {
    testWidgets('says certain, likely, the numbered hop, the observer and the unplaced rule', (tester) async {
      final style = MapPathStyle.of(_live())!;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: PathKey(style: style, observers: true))));
      expect(find.text('Repeaters, numbered in order'), findsOneWidget);
      expect(find.text('Certain: a solid line'), findsOneWidget);
      expect(find.text('Likely: a dashed line'), findsOneWidget);
      expect(find.text('Observer that heard it'), findsOneWidget);
      expect(find.text(style.unplacedNote), findsOneWidget);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: PathKey(style: style, unplaced: 2, total: 5))));
      expect(find.text('2 of 5 hops have no position: listed, not drawn.'), findsOneWidget);
      expect(find.text('Observer that heard it'), findsNothing);
    });
  });

  group('MapPreview page presets', () {
    final prefs = MapPrefs();
    tearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);

    test('without a page, or with a definition lacking pages, the caller\'s coverage set decides (build 73)', () {
      ActiveMapDefinition.notifier.value = definitionV1;
      const caller = MapPreview(coverage: {'measured', 'predicted'});
      expect(caller.effectiveCoverage(prefs), {'measured', 'predicted'});
      const withPage = MapPreview(page: 'path', coverage: {'measured', 'predicted'});
      expect(ActiveMapDefinition.current.json['pages'], isNull);
      expect(withPage.preset, isNull);
      expect(withPage.effectiveCoverage(prefs), {'measured', 'predicted'});
    });

    test('with the live definition the preset decides: path has no coverage, node has measured', () {
      ActiveMapDefinition.notifier.value = _live();
      expect(const MapPreview(page: 'path', coverage: {'measured', 'predicted'}).effectiveCoverage(prefs), isEmpty);
      expect(const MapPreview(page: 'node', coverage: {'predicted'}).effectiveCoverage(prefs), {'measured'});
      // a page the definition does not preset keeps the caller's set
      expect(const MapPreview(page: 'nope', coverage: {'predicted'}).effectiveCoverage(prefs), {'predicted'});
      // no page: unchanged
      expect(const MapPreview(coverage: {'predicted'}).effectiveCoverage(prefs), {'predicted'});
      expect(MapPreview.presetNames('path'), isTrue);
    });

    testWidgets('the still height comes from the preset word, else the caller\'s snapped to one of the two standard heights (N6)', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      expect(MapPreview.stillHeight(ctx, 'path', fallback: 123), MapPreview.compactHeight);
      ActiveMapDefinition.notifier.value = _live();
      // the path preset says no height word: still the caller's, snapped
      expect(MapPreview.stillHeight(ctx, 'path', fallback: 123), MapPreview.compactHeight);
      expect(MapPreview.stillHeight(ctx, null, fallback: 300), MapPreview.tallHeight);
    });
  });

  group('ToolMap', () {
    testWidgets('without symbols.path it draws its pins and lines exactly as build 73 (no path key)', (tester) async {
      ActiveMapDefinition.notifier.value = definitionV1;
      addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
      ToolMap.tilesEnabled = false;
      addTearDown(() => ToolMap.tilesEnabled = true);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ToolMap(
            pins: const [MapPin(point: LatLng(40.1, -82.9), label: 'A'), MapPin(point: LatLng(40.2, -82.8), label: 'B')],
            lines: const [MapLine([LatLng(40.1, -82.9), LatLng(40.2, -82.8)], Colors.orange)],
            path: PathSpec(hops: [_h(1, 'A'), _h(2, 'B')]),
            semanticLabel: 'Two repeaters.',
          ),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const Key('tool-map')), findsOneWidget);
      expect(find.byKey(const Key('path-key')), findsNothing);
      expect(find.byKey(const Key('path-disc-1')), findsNothing);
    });

    testWidgets('with symbols.path it draws the numbered path and its key', (tester) async {
      _useLive(tester);
      ToolMap.tilesEnabled = false;
      addTearDown(() => ToolMap.tilesEnabled = true);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ToolMap(
            pins: const [],
            path: PathSpec(hops: [_h(1, 'A'), _h(2, 'B', lat: null)]),
            semanticLabel: 'Two repeaters.',
          ),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const Key('path-pin-1')), findsOneWidget);
      expect(find.byKey(const Key('path-pin-2')), findsNothing);
      expect(find.text('1 of 2 hops have no position: listed, not drawn.'), findsOneWidget);
    });
  });
}
