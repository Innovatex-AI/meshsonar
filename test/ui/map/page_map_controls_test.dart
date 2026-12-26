// Every full map has the main map's two buttons, in its order and corner (Andy, December 23: the same buttons everywhere).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/map_definition.dart';
import 'package:meshsonar/core/map_prefs.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/map/active_map_definition.dart';
import 'package:meshsonar/ui/map/layers/layers_sheet.dart' show layerSwitchKey;
import 'package:meshsonar/ui/map/look_marker.dart';
import 'package:meshsonar/ui/map/map_preview.dart';
import 'package:meshsonar/ui/map/page_map_controls.dart';
import 'package:meshsonar/ui/repeaters/location_picker.dart';
import 'package:meshsonar/ui/repeaters/neighbour_map.dart';
import 'package:meshsonar/ui/repeaters/own_map.dart';
import 'package:meshsonar/ui/repeaters/paths_map.dart';
import 'package:meshsonar/ui/tools/trace_map_picker.dart';

import '../fakes.dart';
import '../repeaters/data.dart';

Finder k(String s) => find.byKey(Key(s));

RadioContact rep(String first, String name, double lat, double lon) =>
    RadioContact(publicKeyHex: first.padRight(64, '0'), type: AdvType.repeater, outPath: Uint8List(0), name: name, lat: lat, lon: lon);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await (FontLoader('IBMPlexSans')..addFont(rootBundle.load('assets/fonts/IBMPlexSans-SemiBold.ttf'))).load();
  });
  late Harness h;
  setUp(() async {
    ActiveMapDefinition.notifier.value = MapDefinition.parse(File('test/fixtures/map_v2/definition-v2-minor7-cmh.json').readAsStringSync());
    MapPrefs.shared.setLayerPrefs(kPageMapLayerPage, LayerPrefs.empty);
    h = Harness();
    await h.state.init();
  });
  tearDown(() {
    MapPrefs.shared.setLayerPrefs(kPageMapLayerPage, LayerPrefs.empty);
    ActiveMapDefinition.notifier.value = MapDefinition.bundled;
  });

  Future<void> pump(WidgetTester t, Widget page, {Size size = const Size(390, 844), double scale = 1}) async {
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(
      state: h.state,
      child: MaterialApp(
        theme: meshSonarTheme(Brightness.dark),
        builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: x!),
        home: page,
      ),
    ));
    await t.pump(const Duration(milliseconds: 400));
  }

  Widget list(Widget w) => Scaffold(body: ListView(children: [w]));
  final traces = [rep('d0', 'Otterbein Hill', 40.10, -82.95), rep('d1', 'Westerville', 40.1004, -82.95), rep('d2', 'Alum Creek', 40.2, -83.1)];

  /// The full map on screen: the main map's column at the bottom right, over nothing but the map, clear of the credit.
  void expectButtons(WidgetTester t, String where) {
    final map = t.getRect(find.byType(FlutterMap));
    final layers = t.getRect(k('drive-map-layers')), here = t.getRect(k('map-recenter')), credit = t.getRect(k('mini-map-credit'));
    expect(layers.size, const Size(48, 48), reason: where);
    expect((here.left, here.top - layers.bottom), (layers.left, 12.0), reason: '$where: location right under Layers');
    expect(map.right - here.right, 12, reason: where);
    expect(here.bottom, greaterThan(map.center.dy), reason: where);
    expect(here.bottom, lessThanOrEqualTo(credit.top), reason: '$where: the map credit stays readable');
  }

  testWidgets('neighbors, paths, My repeaters, the trace picker and the position picker', (t) async {
    final maps = <(String, Widget, String?)>[
      ('neighbors', list(NeighbourMap(name: 'Easton', lat: 40.0506, lon: -82.9152, neighbours: neighbours(6))), 'neighbour-map-full'),
      ('paths', list(PathsThroughSection(nodeKey: kEaston, name: 'Easton', lat: 40.0506, lon: -82.9152, rows: pathRows())), 'paths-map-full'),
      ('My repeaters', list(OwnRepeatersMap(onOpen: (_) {}, repeaters: const [OwnRepeater(key: 'a', name: 'One', lat: 40, lon: -83), OwnRepeater(key: 'b', name: 'Two', lat: 40.2, lon: -83.1)])), 'own-map-full'),
      ('trace picker', TraceMapPicker(contacts: traces), null),
      ('position', const LocationPicker(name: 'Easton', lat: 40.05, lon: -82.9), null),
    ];
    for (final (where, page, full) in maps) {
      await pump(t, page);
      if (full != null) {
        expect(k('map-control-column'), findsNothing, reason: '$where: the small map in the page has one button, Full screen');
        await t.tap(k(full));
        await t.pumpAndSettle();
      }
      expectButtons(t, where);
      expect(find.bySemanticsLabel('Map layers'), findsOneWidget, reason: '$where: read aloud');
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a layer switched on here is drawn, is remembered for these maps, and leaves the main map alone', (t) async {
    await pump(t, TraceMapPicker(contacts: traces));
    MapPreview map() => t.widget(find.byType(MapPreview));
    expect(map().effectiveCoverage(MapPrefs.shared), isEmpty, reason: 'nothing over the repeaters until asked');
    await t.tap(k('drive-map-layers'));
    await t.pumpAndSettle();
    expect(k('layers-sheet'), findsOneWidget);
    await t.drag(k('layers-sheet'), const Offset(0, -500)); // the sheet to its full height
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(layerSwitchKey('borders')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(layerSwitchKey('borders')));
    await t.pumpAndSettle();
    expect(MapPrefs.shared.layerPrefs(kPageMapLayerPage).toggles, {'borders': true});
    MapPrefs.shared.setLayerPrefs(kPageMapLayerPage, const LayerPrefs(toggles: {'predicted': true}));
    await t.pump();
    expect(map().effectiveCoverage(MapPrefs.shared), {'predicted'});
    expect(MapPrefs.shared.layerPrefs(kDriveLayerPage).toggles, isEmpty);
  });

  testWidgets('the location button brings the map to the phone; moved by hand it stays where it was put', (t) async {
    await pump(t, TraceMapPicker(contacts: traces));
    final f = h.state.phoneFix!.fix;
    LatLng centre() => t.widget<FlutterMap>(find.byType(FlutterMap)).mapController!.camera.center;
    expect(k('page-map-me'), findsOneWidget);
    await t.tap(k('map-recenter'));
    await t.pump();
    expect(centre().latitude, closeTo(f.lat, 1e-6));
    expect(centre().longitude, closeTo(f.lon, 1e-6));
    await t.drag(find.byType(FlutterMap), const Offset(120, 90));
    await t.pump(const Duration(seconds: 1));
    final put = centre();
    expect(put.latitude, isNot(closeTo(f.lat, 1e-6)));
    h.state.notifyListeners();
    await t.pump();
    expect(centre(), put);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 40));
  });

  testWidgets('trace picker: the repeater symbol, a hop number on a picked one, and both names of two close together', (t) async {
    await pump(t, TraceMapPicker(contacts: traces));
    expect(find.descendant(of: k('trace-map-pin-d0000000'), matching: find.byType(LookMarker)), findsOneWidget);
    for (final c in traces) {
      expect(k('map-name-${c.publicKeyHex.substring(0, 8)}'), findsOneWidget, reason: c.name);
    }
    await t.tap(k('trace-map-pin-d2000000'));
    await t.pump();
    expect(t.widget<LookMarker>(find.descendant(of: k('trace-map-pin-d2000000'), matching: find.byType(LookMarker))).badge, 1);
  });

  testWidgets('a pin answers a tap on its head, which stands above its point', (t) async {
    await pump(t, TraceMapPicker(contacts: traces));
    final (spec: _, :set, :k) = lookNow();
    await t.tapAt(t.getCenter(find.byKey(const Key('trace-map-pin-d2000000'))) + lookHeadOffset(set, 'repeater', k));
    await t.pump();
    expect(t.widget<Text>(find.byKey(const Key('trace-map-count'))).data, 'Alum Creek');
  });

  testWidgets('a phone on its side and 2x text: the buttons are whole', (t) async {
    await pump(t, TraceMapPicker(contacts: traces), size: const Size(667, 375), scale: 2);
    expect(t.takeException(), isNull);
    final map = t.getRect(find.byType(FlutterMap));
    for (final id in ['drive-map-layers', 'map-recenter']) {
      expect(map.expandToInclude(t.getRect(k(id))), map, reason: id);
    }
  });
}
