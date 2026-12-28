// The names of the regions around the viewed one, on the map, when it also shows their repeaters.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/ui/design/map_panel.dart';
import 'package:meshsonar/core/repeater_points.dart';
import 'package:meshsonar/ui/map/coverage_map.dart';
import 'package:meshsonar/ui/map/layers/region_borders_layer.dart';
import 'package:meshsonar/ui/map/layers/repeater_map_source.dart';
import 'package:meshsonar/ui/map/layers/repeater_painter_layer.dart' show repeaterMarkRects;
import 'package:meshsonar/ui/map/layers/repeater_name_labels.dart' show labelBoundsFor, rectInside;
import 'package:meshsonar/ui/theme.dart';

void main() {
  testWidgets('each region with a border has its name in the middle of it; one without a border has none', (t) async {
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    await t.pumpWidget(MaterialApp(
      home: FlutterMap(
        options: const MapOptions(initialCenter: LatLng(40, -84), initialZoom: 7),
        children: const [
          NeighborNamesLayer(neighbors: [(name: 'Dayton, OH', rings: [square]), (name: 'Nowhere', rings: [])]),
        ],
      ),
    ));
    await t.pump();
    expect(find.text('Dayton, OH'), findsOneWidget);
    expect(find.text('Nowhere'), findsNothing);
    final at = t.getCenter(find.text('Dayton, OH')), mid = t.getCenter(find.byType(FlutterMap));
    expect((at - mid).distance, lessThan(4));
  });

  testWidgets('on the phone\'s own map, with nothing to say above the panel, the names are drawn', (t) async {
    t.view.physicalSize = const Size(440, 956);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    Widget map(double clearance) => MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: Scaffold(
        body: CoverageMap(
          pings: const [],
          showTiles: false,
          fallbackCenter: const LatLng(40, -84),
          onLayers: () {},
          bottomClearance: clearance,
          creditClearance: 150,
          topLeading: const Text('Region'),
          topTrailing: const Text('Radio'),
          bottom: const Align(alignment: Alignment.bottomLeft, child: SizedBox.shrink()),
          neighborBorders: const [(name: 'Dayton, OH', rings: [square])],
        ),
      ),
    );
    await t.pumpWidget(map(150));
    await t.pump();
    await t.pumpWidget(map(160)); // the slots have been laid out once: their boxes are read now
    await t.pump();
    final rects = (t.state(find.byType(CoverageMap)) as dynamic).debugOverlayRects() as List<Rect>;
    expect(rects, isNotEmpty);
    expect(rects.every((r) => r.isFinite), isTrue);
    expect(find.text('Dayton, OH'), findsOneWidget);
  });

  testWidgets('a name the host\'s floating card would cover is not drawn half', (t) async {
    t.view.physicalSize = const Size(1000, 1300);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    Widget map(Rect? card) => MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: Scaffold(
        body: CoverageMap(
          pings: const [],
          showTiles: false,
          fallbackCenter: const LatLng(40, -84),
          hostCard: card,
          neighborBorders: const [(name: 'Dayton, OH', rings: [square])],
        ),
      ),
    );
    await t.pumpWidget(map(null));
    await t.pump();
    final name = t.getRect(find.text('Dayton, OH'));
    await t.pumpWidget(map(Rect.fromLTRB(0, name.top, name.center.dx, name.bottom))); // over its left half
    await t.pump();
    expect(find.text('Dayton, OH'), findsNothing);
    await t.pumpWidget(map(Rect.fromLTRB(0, name.bottom + 40, name.center.dx, name.bottom + 200))); // clear of it
    await t.pump();
    expect(find.text('Dayton, OH'), findsOneWidget);
  });

  testWidgets('a panel over the map: no name is half under it, open or folded, and the name is back when there is room', (t) async {
    t.view.physicalSize = const Size(1000, 1300);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    MapPanelStore.clear();
    addTearDown(MapPanelStore.clear);
    final group = MapPanelGroup();
    addTearDown(group.dispose);
    // a region whose middle is just right of the open card and whose name would start under it
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    Widget map({bool hidden = false}) => MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: Scaffold(
        body: MapPanelScope(
          group: group,
          child: Stack(children: [
            const Positioned.fill(
              child: CoverageMap(pings: [], showTiles: false, fallbackCenter: LatLng(40, -84), neighborBorders: [(name: 'Dayton, OH', rings: [square])]),
            ),
            Positioned.fill(
              child: Offstage(
                offstage: hidden,
                child: const MapPanel(id: 'names-test', title: 'Live', child: SizedBox(height: 5000)),
              ),
            ),
          ]),
        ),
      ),
    );
    await t.pumpWidget(map());
    await t.pumpAndSettle();
    final card = t.getRect(find.byKey(const Key('map-panel-names-test')));
    final cam = MapController.of(t.element(find.byType(NeighborNamesLayer)));
    final mid = cam.camera.center;
    // the name's middle 20 points right of the card's right edge, in the card's upper half
    cam.move(cam.camera.screenOffsetToLatLng(cam.camera.latLngToScreenOffset(mid) - (Offset(card.right + 20, card.top + 60) - const Offset(500, 650))), cam.camera.zoom);
    await t.pumpAndSettle();
    expect(card.height, greaterThan(400));
    if (find.text('Dayton, OH').evaluate().isNotEmpty) {
      expect(t.getRect(find.text('Dayton, OH')).overlaps(card), isFalse);
    }
    // folded to its header: the name stands where it belongs, without another move of the map
    await t.tap(find.text('Live'));
    await t.pumpAndSettle();
    expect(find.text('Dayton, OH'), findsOneWidget);
    expect(t.getRect(find.text('Dayton, OH')).left, lessThan(card.right));
    // open again: gone from under it
    await t.tap(find.text('Live'));
    await t.pumpAndSettle();
    if (find.text('Dayton, OH').evaluate().isNotEmpty) {
      expect(t.getRect(find.text('Dayton, OH')).overlaps(card), isFalse);
    }
    // a panel that is kept but not drawn covers nothing
    await t.pumpWidget(map(hidden: true));
    await t.pumpAndSettle();
    expect(t.getRect(find.text('Dayton, OH')).left, lessThan(card.right));
  });

  testWidgets('zoomed out until a region is a speck, its name is not drawn over the ones around it', (t) async {
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    await t.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: const Scaffold(
        body: CoverageMap(pings: [], showTiles: false, fallbackCenter: LatLng(40, -84), neighborBorders: [(name: 'Dayton, OH', rings: [square])]),
      ),
    ));
    await t.pump();
    final map = MapController.of(t.element(find.byType(NeighborNamesLayer)));
    map.move(const LatLng(40, -84), 8);
    await t.pump();
    expect(find.text('Dayton, OH'), findsOneWidget);
    map.move(const LatLng(40, -84), 3);
    await t.pump();
    expect(find.text('Dayton, OH'), findsNothing);
  });

  testWidgets('no name stands under the clock on a map that runs under the status bar', (t) async {
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    await t.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800), padding: EdgeInsets.only(top: 60)),
        child: Material(
          child: CoverageMap(pings: const [], showTiles: false, fallbackCenter: const LatLng(40, -84), neighborBorders: const [(name: 'Dayton, OH', rings: [square])]),
        ),
      ),
    ));
    await t.pump();
    final map = MapController.of(t.element(find.byType(NeighborNamesLayer)));
    final mid = map.camera.center;
    // the middle of the region goes to 20 points under the screen's top edge
    map.move(map.camera.screenOffsetToLatLng(map.camera.latLngToScreenOffset(mid) + const Offset(0, 380)), map.camera.zoom);
    await t.pump();
    expect(t.getRect(find.text('Dayton, OH')).top, greaterThanOrEqualTo(60));
  });

  testWidgets('a name keeps off a numbered group in the middle of its region, also on a turned map', (t) async {
    final now = DateTime.utc(2026, 12, 28);
    const square = [LatLng(39.5, -84.5), LatLng(39.5, -83.5), LatLng(40.5, -83.5), LatLng(40.5, -84.5)];
    final src = RepeaterMapSource(
      StaticRepeaterMapFeed(
        global: MapRepeaterSet(
          rows: [
            for (var i = 0; i < 12; i++)
              MapRepeaterRow(key: (i + 1).toRadixString(16).padLeft(64, '0'), lat: 40 + i * 0.0004, lon: -84 + i * 0.0004, lastSeen: now),
          ],
          state: MapFeedState.ready,
        ),
      ),
      clock: () => now,
    );
    addTearDown(src.dispose);
    await t.pump();
    await src.settled;
    for (final turn in [0.0, 40.0]) {
      late ({List<Rect> groups, List<Rect> singles}) marks;
      List<Rect>? told;
      await t.pumpWidget(MaterialApp(
        home: FlutterMap(
          key: ValueKey(turn),
          options: MapOptions(initialCenter: const LatLng(40.05, -84.1), initialZoom: 9, initialRotation: turn),
          children: [
            NeighborNamesLayer(
              neighbors: const [(name: 'Dayton, OH', rings: [square])],
              repeaters: (c) => marks = repeaterMarkRects(c, [(src, kNetworkLayerId)]),
              onPlaced: (r) => told = r,
            ),
          ],
        ),
      ));
      await t.pump();
      expect(marks.groups, hasLength(1), reason: 'one group in the middle');
      final camera = MapCamera.of(t.element(find.byType(NeighborNamesLayer)));
      expect((marks.groups.single.center - camera.latLngToScreenOffset(const LatLng(40.0022, -83.9978))).distance, lessThan(6), reason: 'the box is where the group is drawn');
      final name = t.getRect(find.ancestor(of: find.text('Dayton, OH'), matching: find.byType(DecoratedBox)).first);
      expect(name.overlaps(marks.groups.single), isFalse, reason: 'turned by $turn');
      expect((name.center - marks.groups.single.center).distance, lessThan(80), reason: 'and stays beside it');
      expect(told, [name]);
    }
  });

  test('the clear spot: the middle when it is free, off single repeaters too when there is room, none when the region is full', () {
    const at = Offset(300, 300), size = Size(90, 24);
    final box = [const [Offset(200, 200), Offset(400, 200), Offset(400, 400), Offset(200, 400)]];
    Offset? spot(List<Rect> groups, [List<Rect> singles = const []]) => clearNameSpot(at: at, size: size, rings: box, groups: groups, singles: singles);
    Rect on(Offset p) => Rect.fromCenter(center: p, width: size.width, height: size.height);
    final group = Rect.fromCircle(center: at, radius: 24), single = Rect.fromCircle(center: const Offset(300, 250), radius: 12);
    expect(spot(const []), at);
    final beside = spot([group], [single])!;
    expect(on(beside).overlaps(group), isFalse);
    expect(on(beside).overlaps(single), isFalse);
    expect(spot([group], const [Rect.fromLTRB(0, 0, 600, 600)]), isNotNull, reason: 'over single repeaters rather than nowhere');
    expect(spot(const [Rect.fromLTRB(150, 150, 450, 450)]), isNull);
  });

  test('a name an edge would cut moves inside; one whose spot is taken or off the screen is not there', () {
    const screen = Size(400, 800), size = Size(100, 24);
    final bounds = labelBoundsFor(screen, const EdgeInsets.only(top: 100, bottom: 200));
    Rect? at(Offset o, [List<Rect> taken = const []]) => neighborNameRect(at: o, size: size, screen: screen, bounds: bounds, taken: taken);
    expect(at(const Offset(200, 400)), const Rect.fromLTWH(150, 388, 100, 24));
    for (final o in const [Offset(5, 400), Offset(395, 400), Offset(200, 20), Offset(200, 700)]) {
      expect(rectInside(bounds, at(o)!), isTrue, reason: '$o');
    }
    expect(at(const Offset(-5, 400)), isNull);
    expect(at(const Offset(200, 400), const [Rect.fromLTWH(240, 390, 40, 40)]), isNull);
    expect(neighborNameRect(at: const Offset(200, 400), size: const Size(500, 24), screen: screen, bounds: bounds, taken: const []), isNull);
  });
}
