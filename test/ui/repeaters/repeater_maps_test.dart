// The repeater maps: neighbors, paths through, and the location picker.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/map_definition.dart';
import 'package:meshsonar/core/v1/nodes_api.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/map/active_map_definition.dart';
import 'package:meshsonar/ui/repeaters/location_picker.dart';
import 'package:meshsonar/ui/repeaters/neighbour_map.dart';
import 'package:meshsonar/ui/map/still/paths_view.dart';
import 'package:meshsonar/ui/repeaters/paths_map.dart';

import '../fakes.dart';
import 'data.dart';

Future<void> pump(WidgetTester t, Widget w, {double scale = 1, bool dark = true, bool scroll = true}) async {
  t.view.physicalSize = const Size(390 * 3, 844 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: meshSonarTheme(dark ? Brightness.dark : Brightness.light),
    builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: x!),
    home: scroll ? Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [w])) : w,
  ));
  await t.pumpAndSettle();
}

NeighbourMap nb(List<RepeaterNeighbour> l, {bool known = true, void Function(RepeaterNeighbour)? onOpen}) =>
    NeighbourMap(name: 'Easton', lat: known ? 40.0506 : null, lon: known ? -82.9152 : null, neighbours: l, onOpen: onOpen);

PathsThroughSection pa({List<NodePathRow>? rows, int? matched, bool hidden = false, void Function(NodePathRow)? onOpenPacket}) => PathsThroughSection(
    nodeKey: kEaston, name: 'Easton', lat: hidden ? null : 40.0506, lon: hidden ? null : -82.9152, positionHidden: hidden, rows: rows ?? pathRows(), matchedPaths: matched, onOpenPacket: onOpenPacket);

Finder k(String s) => find.byKey(Key(s));
int lines(WidgetTester t, String key) => t.widget<PolylineLayer>(k(key)).polylines.length;

/// The lines the paths map draws: (path, color, dashed).
List<(int, int, bool)> legs(WidgetTester t) => [for (final l in (t.widget<CustomPaint>(k('paths-lines')).painter! as PathsPainter).legs) (l.n, l.slot, !l.sure)];

void main() {
  // The map's name font, so names have their real width.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await (FontLoader('IBMPlexSans')..addFont(rootBundle.load('assets/fonts/IBMPlexSans-SemiBold.ttf'))).load();
  });
  setUp(() => ActiveMapDefinition.notifier.value = MapDefinition.parse(File('test/fixtures/map_v2/definition-v2-minor7-cmh.json').readAsStringSync()));
  tearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);

  group('neighbor map', () {
    testWidgets('no neighbor, or none with a position: nothing is drawn', (t) async {
      for (final l in [neighbours(0), neighbours(0, unplaced: 2), const [RepeaterNeighbour(name: 'Zero', lat: 0, lon: 0)], const [RepeaterNeighbour(name: 'Hidden \u{1F6AB}', lat: 40, lon: -83)]]) {
        await pump(t, nb(l));
        expect(find.byType(FlutterMap), findsNothing);
        expect(find.byType(Text), findsNothing);
      }
    });

    testWidgets('one line for each placed neighbor; the rest are counted', (t) async {
      await pump(t, nb(neighbours(1)));
      expect(lines(t, 'link-lines'), 1);
      expect(k('neighbour-map-unplaced'), findsNothing);
      expect(find.text('Worthington Park Repeater'), findsWidgets);
      expect(find.text('10 km'), findsWidgets);
      await pump(t, nb(neighbours(10, unplaced: 3)));
      expect(lines(t, 'link-lines'), 10);
      expect(find.text('3 more have no known position'), findsOneWidget);
      await pump(t, nb(neighbours(2, unplaced: 1)));
      expect(find.text('1 more has no known position'), findsOneWidget);
    });

    testWidgets('its own position unknown or hidden: the neighbors, no lines, no distance', (t) async {
      for (final w in [nb(neighbours(4), known: false), NeighbourMap(name: 'Easton \u{1F6AB}', lat: 40.05, lon: -82.9, neighbours: neighbours(4))]) {
        await pump(t, w);
        expect(k('neighbour-pin-3'), findsOneWidget);
        expect(k('link-lines'), findsNothing);
        expect(k('neighbour-map-self'), findsNothing);
        expect(find.textContaining(' km'), findsNothing);
      }
    });

    testWidgets('every pin is in view; names are whole, inside the map and apart, light and dark, up to 2x text', (t) async {
      for (final dark in [true, false]) {
        for (final scale in [1.0, 2.0]) {
          await pump(t, nb(neighbours(10, unplaced: 1)), scale: scale, dark: dark);
          expect(t.takeException(), isNull);
          final map = t.getRect(find.byType(FlutterMap));
          for (var i = 0; i < 10; i++) {
            expect(map.contains(t.getCenter(k('neighbour-pin-$i'))), isTrue);
            expect(t.getSize(k('neighbour-pin-$i')).shortestSide, greaterThanOrEqualTo(48));
          }
          final boxes = [
            for (final e in find.byWidgetPredicate((w) => w is Positioned && '${w.key}'.contains(RegExp('map-(name|detail)-'))).evaluate())
              () {
                final b = e.renderObject! as RenderBox;
                return b.localToGlobal(Offset.zero) & b.size;
              }()
          ];
          expect(boxes, isNotEmpty);
          for (final (i, a) in boxes.indexed) {
            expect(map.contains(a.topLeft) && map.contains(a.bottomRight), isTrue);
            for (final b in boxes.skip(i + 1)) {
              expect(a.deflate(0.1).overlaps(b.deflate(0.1)), isFalse);
            }
          }
          for (final p in t.renderObjectList<RenderBox>(find.descendant(of: find.byType(FlutterMap), matching: find.byType(RichText)))) {
            expect((p as dynamic).didExceedMaxLines, isFalse, reason: 'a name is cut');
          }
        }
      }
    });

    testWidgets('a tap says how good the link is and opens the neighbor', (t) async {
      RepeaterNeighbour? opened;
      await pump(t, nb(neighbours(3), onOpen: (n) => opened = n));
      final handle = t.ensureSemantics();
      expect(find.bySemanticsLabel(RegExp(r'^New Albany Water Tower, signal Fair, -2\.\d dB, 9\.7 km away, heard 21 min ago$')), findsOneWidget);
      handle.dispose();
      await t.tap(k('neighbour-pin-2'));
      await t.pumpAndSettle();
      expect(find.descendant(of: k('neighbour-sheet'), matching: find.text('9.7 km')), findsOneWidget);
      expect(find.text('21 min ago'), findsOneWidget);
      await t.tap(k('neighbour-open'));
      await t.pumpAndSettle();
      expect(opened?.name, 'New Albany Water Tower');
      expect(k('neighbour-sheet'), findsNothing);
    });

    testWidgets('full screen', (t) async {
      await pump(t, nb(neighbours(3, unplaced: 2)));
      expect(t.getSize(k('neighbour-map-full')).shortestSide, greaterThanOrEqualTo(48));
      await t.tap(k('neighbour-map-full'));
      await t.pumpAndSettle();
      expect(k('neighbour-map-screen'), findsOneWidget);
      expect(find.text('2 more have no known position'), findsOneWidget);
    });
  });

  group('paths through', () {
    test('one path in two ID sizes is one row, counted once', () {
      PacketHop at(String key, String prefix, {bool likely = false}) =>
          PacketHop(index: 0, prefix: prefix, confidence: likely ? HopConfidence.likely : HopConfidence.unique, node: PacketNode(key: key, name: key));
      final old = DateTime.utc(2026, 12, 26, 3), late = DateTime.utc(2026, 12, 26, 5);
      final rows = [
        NodePathRow(hops: [at(kEaston, 'aabb')], count: 28, lastAt: late, sampleHash: 'new'),
        NodePathRow(hops: [at('cc01', 'cc01'), at(kEaston, 'aabb')], count: 34, lastAt: old),
        NodePathRow(hops: [at(kEaston, 'aabbcc')], count: 131, lastAt: old, sampleHash: 'old'),
        NodePathRow(hops: [at(kEaston, 'aa', likely: true)], count: 2, lastAt: old), // not certain: stays its own row
      ];
      final got = pathsThrough(rows, kEaston);
      expect([for (final r in got) r.count], [159, 34, 2]);
      expect((got.first.lastAt, got.first.sampleHash), (late, 'new'));
      expect(pathsThroughCount(rows, kEaston, matchedPaths: 188), 187);
      expect(pathsThroughCount(rows, kEaston), 3);
    });
    testWidgets('counts only the paths that really go through it', (t) async {
      await pump(t, pa());
      expect(find.text('Paths through (4)'), findsOneWidget);
      expect(find.textContaining('Riverside'), findsNothing);
      await pump(t, pa(matched: 87));
      expect(find.text('Paths through (87)'), findsOneWidget);
      expect(find.text('4 of 87 paths listed.'), findsOneWidget);
      await pump(t, pa(rows: const []));
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('likely is dashed, a hop that could be two repeaters breaks the line, and a tap shows one path', (t) async {
      NodePathRow? packet;
      await pump(t, pa(onOpenPacket: (r) => packet = r));
      expect(find.textContaining('Quarry Hill RPT › Easton › Gahanna'), findsOneWidget);
      expect(find.textContaining('Old Mill RPT › Ridge or Scooter › Easton'), findsOneWidget);
      // Most used first: 1 = Worthington-Quarry-Easton, 2 = Crossgate-Clintonville-Easton-New Albany, 3 = Quarry-Easton-Gahanna. Path 4 stops
      // at the hop that could be two repeaters, so it has no line.
      final all = legs(t);
      expect({for (final l in all) l.$1: l.$2}, {1: 0, 2: 1, 3: 2}, reason: 'each path in its own color');
      expect([for (final l in all) if (l.$3) l.$1], [2, 2], reason: 'Clintonville is only likely');
      expect(k('path-key-unplaced'), findsOneWidget);
      expect(find.text('Easton, this repeater'), findsOneWidget);

      await t.ensureVisible(k('path-row-0'));
      await t.pumpAndSettle();
      await t.tap(k('path-row-0'));
      await t.pumpAndSettle();
      expect({for (final l in legs(t)) l.$1}, {1});
      expect(k('path-key-unplaced'), findsNothing);
      await t.ensureVisible(k('paths-packet'));
      await t.pumpAndSettle();
      await t.tap(k('paths-packet'));
      expect(packet?.sampleHash, 'a03a');
      await t.ensureVisible(k('path-row-0'));
      await t.pumpAndSettle();
      await t.tap(k('path-row-0'));
      await t.pumpAndSettle();
      expect(legs(t), all, reason: 'a second tap brings all of them back');
    });

    testWidgets('straight to this repeater: the most used path is first, in color, with its number at the repeater', (t) async {
      List<(String, bool)> numbers() => [for (final c in (t.widget<CustomPaint>(k('paths-numbers')).painter! as PathChipsPainter).chips) (c.text, c.stop)];
      const own = PacketHop(index: 0, prefix: 'aa', confidence: HopConfidence.unique, node: PacketNode(key: kEaston, name: 'Easton'));
      final straight = NodePathRow(hops: const [own], count: 900);
      await pump(t, pa(rows: [straight, ...pathRows()]));
      expect({for (final l in legs(t)) l.$1: l.$2}, {2: 1, 3: 2, 4: 3});
      expect(numbers().toSet(), {('1', false), ('2', false), ('3', false), ('4', false)});
      expect(find.text('Straight to this repeater'), findsNWidgets(2), reason: 'its button and its row');
      expect(find.textContaining('Path 1, '), findsOneWidget);
      await t.ensureVisible(k('path-row-1'));
      await t.pumpAndSettle();
      await t.tap(k('path-row-1'));
      await t.pumpAndSettle();
      expect(numbers().toSet(), {('1', true), ('2', true), ('3', true)}, reason: 'the stops of path 2, in rings');
      await pump(t, pa(rows: [straight]));
      expect(find.byType(FlutterMap), findsNothing, reason: 'the repeater by itself is no map');
    });

    testWidgets('a hidden position is not drawn, even when a hop carries it', (t) async {
      final own = PacketHop(index: 1, prefix: 'aa', confidence: HopConfidence.unique, node: const PacketNode(key: kEaston, name: 'Easton'), ownPosition: const PacketPosition(40.05, -82.9));
      final rows = [NodePathRow(hops: [hop(0), hop(1), own, hop(2)], count: 3)];
      await pump(t, pa(rows: rows, hidden: true));
      expect(legs(t), hasLength(1));
      expect(k('map-name-$kEaston'), findsNothing);
      await pump(t, pa(rows: rows));
      expect(legs(t), hasLength(3));
    });

    testWidgets('no hop with a position: the list alone; a node with no name is never its ID', (t) async {
      await pump(t, pa(rows: [
        NodePathRow(from: 'Kestrel', hops: [hop(0, placed: false), const PacketHop(index: 1, prefix: 'bb', confidence: HopConfidence.unique, node: PacketNode(key: 'bbccddeeff')), const PacketHop(index: 2, prefix: 'aa', confidence: HopConfidence.unique, node: PacketNode(key: kEaston, name: 'Easton'))], count: 1),
      ]));
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text('Worthington Park Repeater › Unnamed repeater › Easton'), findsOneWidget);
      expect(find.textContaining('from Kestrel · 1 packet'), findsOneWidget);
    });

    testWidgets('2x text, light and dark: no overflow', (t) async {
      for (final dark in [true, false]) {
        await pump(t, pa(matched: 87), scale: 2, dark: dark);
        expect(t.takeException(), isNull);
      }
    });

    test('the server fields', () {
      final r = NodePathRow.tryParse({'hops': [], 'count': 2, 'from': {'name': 'Kestrel'}, 'to': {'node': {'name': 'Owl'}}})!;
      expect((r.from, r.to), ('Kestrel', 'Owl'));
      final w = NodePathRow.tryParse({'hops': [], 'from': '2026-12-20T00:00:00Z'})!;
      expect((w.from, w.to), (null, null));
    });
  });

  group('location picker', () {
    late Object? result;
    Future<void> open(WidgetTester t, {double? lat, double? lon, double scale = 1, bool dark = true}) async {
      result = 'open';
      await pump(
        t,
        Builder(builder: (c) => TextButton(onPressed: () async => result = await pickLocation(c, lat: lat, lon: lon, name: 'Easton'), child: const Text('go'))),
        scale: scale,
        dark: dark,
      );
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
    }

    LatLng centre(WidgetTester t) => t.widget<FlutterMap>(find.byType(FlutterMap)).mapController!.camera.center;
    String text(WidgetTester t, String key) => t.widget<TextField>(k(key)).controller!.text;

    testWidgets('starts at the given position and returns it; Cancel returns null', (t) async {
      await open(t, lat: 40.050612, lon: -82.915233);
      expect(text(t, 'location-lat'), '40.05061');
      expect(t.getCenter(k('location-pin')), t.getCenter(find.byType(FlutterMap)));
      await t.tap(k('location-use'));
      await t.pumpAndSettle();
      expect(result, const LatLng(40.050612, -82.915233));
      await open(t, lat: 40.05, lon: -82.9);
      await t.tap(k('location-cancel'));
      await t.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('moving the map moves the point; the shown numbers are the answer', (t) async {
      await open(t, lat: 40.05, lon: -82.9);
      await t.drag(find.byType(FlutterMap), const Offset(-80, 60));
      await t.pumpAndSettle();
      final la = double.parse(text(t, 'location-lat')), lo = double.parse(text(t, 'location-lon'));
      expect(la, greaterThan(40.05));
      expect(lo, greaterThan(-82.9));
      expect(centre(t).latitude, closeTo(la, 0.00001));
      await t.tap(k('location-zoom-in'));
      await t.pumpAndSettle();
      expect(text(t, 'location-lat'), '$la'.padRight(8, '0'));
      await t.tap(k('location-use'));
      await t.pumpAndSettle();
      expect(result, LatLng(la, lo));
    });

    testWidgets('typed coordinates move the map; a bad one cannot be used; a pasted pair fills both', (t) async {
      await open(t, lat: 40.05, lon: -82.9);
      await t.enterText(k('location-lat'), '95');
      await t.pump();
      expect(find.text('-90 to 90'), findsOneWidget);
      expect(t.widget<FilledButton>(k('location-use')).onPressed, isNull);
      await t.enterText(k('location-lat'), '40,1');
      await t.pump();
      expect(centre(t).latitude, closeTo(40.1, 1e-6));
      await t.enterText(k('location-lat'), '39.9612, -83.0041');
      await t.pump();
      expect(text(t, 'location-lon'), '-83.0041');
      expect(centre(t).longitude, closeTo(-83.0041, 1e-6));
      await t.tap(k('location-use'));
      await t.pumpAndSettle();
      expect(result, const LatLng(39.9612, -83.0041));
    });

    testWidgets('2x text, light and dark, and on its side: no overflow, targets of 48', (t) async {
      for (final dark in [true, false]) {
        await open(t, lat: 40.05, lon: -82.9, scale: 2, dark: dark);
        expect(t.takeException(), isNull);
        for (final id in ['zoom-in', 'zoom-out', 'use', 'cancel']) {
          expect(t.getSize(k('location-$id')).height, greaterThanOrEqualTo(48), reason: id);
        }
        t.view.physicalSize = const Size(844 * 3, 390 * 3);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        t.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        t.view.reset();
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('with no position it starts at the phone; the location button goes back there and says how old it is', (t) async {
      final h = Harness();
      await h.state.init();
      await t.pumpWidget(AppScope(state: h.state, child: MaterialApp(theme: meshSonarTheme(Brightness.dark), home: const LocationPicker(name: 'Easton'))));
      await t.pump();
      final phone = h.state.phoneFix!.fix.lat.toStringAsFixed(5);
      expect(text(t, 'location-lat'), phone);
      expect(k('drive-map-layers'), findsOneWidget);
      h.clockNow = h.clockNow.add(const Duration(hours: 1));
      await t.enterText(k('location-lat'), '41');
      await t.pump();
      await t.tap(k('map-recenter'));
      await t.pump();
      expect(text(t, 'location-lat'), phone);
      expect(find.textContaining('Last known location'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 40));
    });
  });
}
