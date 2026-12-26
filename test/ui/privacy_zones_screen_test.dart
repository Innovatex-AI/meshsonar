// The privacy-zone editor: select-not-add, add by map tap and by location, limits, radius / name / move / delete+undo,
// the offline queue and lazy key, an unsupported server, and the layout on iPhone / iPad / 2.5x text / dark / 48 px / VoiceOver.
import 'toast_test_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show MapController;
import 'package:latlong2/latlong.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/driver_settings.dart';
import 'package:meshsonar/core/privacy_zones.dart';

import 'package:flutter_map/flutter_map.dart' show CircleLayer, PolygonLayer;
import 'package:meshsonar/core/map_definition.dart';
import 'package:meshsonar/ui/map/active_map_definition.dart';
import 'package:meshsonar/ui/map/tools/zone_layer.dart' show ZonePin;
import 'package:meshsonar/core/basemap.dart' show BasemapLook;
import 'package:meshsonar/core/map_styles.dart' show BaseMapStyle;
import 'package:meshsonar/ui/map/basemap_layer.dart' show BasemapLayer;
import 'package:meshsonar/ui/settings/privacy_zones_screen.dart' show privacyZonesEdgeNote, privacyZonesExplain, zonesBasemap;
import '../support/tool_definition.dart';
import '../support/zones_harness.dart';
import '../support/definition_v1.dart';

Finder k(String key) => find.byKey(Key(key), skipOffstage: false);

/// Brings a widget of the scrolling panel (under the pinned map) into view; the list builds its rows lazily.
Future<void> scrollTo(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
}

/// Back to the top of the panel (the status line lives there).
Future<void> scrollTop(WidgetTester tester) async {
  await tester.drag(k('zones-panel'), const Offset(0, 3000));
  await tester.pumpAndSettle();
}

/// Where the map is centred (it opens on the phone, the first zone, or the region).
LatLng centre(MapController map) => map.camera.center;

Future<void> addByTap(WidgetTester tester, MapController map, double lat, double lon) async {
  await scrollTo(tester, k('zone-add'));
  await tester.tap(k('zone-add'));
  await tester.pumpAndSettle();
  expect(k('zone-add-banner'), findsOneWidget);
  await tapMapAt(tester, map, lat, lon);
}

void main() {
  group('the saved base map in the editor (build 75)', () {
    test('Chart, and no tiles, draw MapPreview\'s own base map as in build 74', () {
      expect(zonesBasemap(style: BaseMapStyle.chart, tiles: true), isNull);
      expect(zonesBasemap(style: BaseMapStyle.satellite, tiles: true), isNull, reason: 'Satellite needs its imagery credits: the editor keeps Chart');
      for (final style in BaseMapStyle.values) {
        expect(zonesBasemap(style: style, tiles: false), isNull, reason: style.id);
      }
    });

    test('Light, Dark and Topo draw their own look', () {
      final light = zonesBasemap(style: BaseMapStyle.street, tiles: true)! as BasemapLayer;
      expect((light.dark, light.look), (false, BasemapLook.road));
      final dark = zonesBasemap(style: BaseMapStyle.dark, tiles: true)! as BasemapLayer;
      expect((dark.dark, dark.look), (true, BasemapLook.road));
      final topo = zonesBasemap(style: BaseMapStyle.topo, tiles: true)! as BasemapLayer;
      expect((topo.dark, topo.look), (null, BasemapLook.topo));
    });
  });


  for (final dark in [false, true]) {
    testWidgetsT('zones from the live definition (${dark ? 'dark' : 'light'}): dashed circle, selected zone active, key and handles', (tester) async {
      ActiveMapDefinition.notifier.value = liveToolDefinition();
      addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
      final (h, _) = await pumpZones(tester, brightness: dark ? Brightness.dark : Brightness.light);
      await h.state.privacyZones.setZones(const [PrivacyZone(lat: 39.9612, lon: -82.9988, radiusM: 300), PrivacyZone(lat: 39.9712, lon: -82.9888, radiusM: 300)]);
      await tester.pumpAndSettle();
      await tester.tap(k('zone-pin-1'));
      await tester.pumpAndSettle();
      final polys = [for (final l in tester.widgetList<PolygonLayer>(find.byType(PolygonLayer))) ...l.polygons.where((p) => p.pattern.segments != null)];
      expect(polys, hasLength(2));
      expect(find.byType(CircleLayer), findsNothing);
      final fill = Color(dark ? 0xFF94A3B8 : 0xFF64748B);
      expect(polys.map((p) => p.color), [fill.withValues(alpha: 0.16), fill.withValues(alpha: 0.28)], reason: 'the selected zone is active');
      expect(polys.map((p) => p.borderStrokeWidth), [1, 2]);
      expect(find.descendant(of: find.byKey(const Key('drive-key-zone')), matching: find.text('Privacy zones')), findsOneWidget);
      expect(find.byType(ZonePin), findsWidgets, reason: 'the handles are the definition\'s');
      expect(h.state.privacyZones.zones, hasLength(2), reason: 'drawing only: the stored zones are untouched');
    });
  }

  testWidgetsT('zones without tool styles in the definition keep the circles of build 73 and show no key', (tester) async {
    ActiveMapDefinition.notifier.value = definitionV1;
    addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
    final (_, map) = await pumpZones(tester);
    await addByTap(tester, map, 39.9612, -82.9988);
    expect(find.byType(PolygonLayer).evaluate().where((e) => (e.widget as PolygonLayer).polygons.any((p) => p.pattern.segments != null)), isEmpty);
    expect(find.byType(CircleLayer), findsOneWidget);
    expect(find.byKey(const Key('drive-key')), findsNothing);
    expect(find.byType(CircleAvatar), findsWidgets);
  });

  testWidgetsT('empty: explains what zones do, offers Add, adds nothing by itself', (tester) async {
    final (h, _) = await pumpZones(tester);
    expect(find.textContaining('never uploaded'), findsOneWidget);
    expect(find.textContaining('start and end of each drive'), findsWidgets);
    // Build 76: one line on top; the two full paragraphs open under "How zones work".
    expect(find.textContaining('trimmed'), findsNothing);
    await scrollTo(tester, k('zones-how'));
    await tester.tap(k('zones-how'));
    await tester.pumpAndSettle();
    expect(find.text(privacyZonesExplain), findsOneWidget);
    expect(find.text(privacyZonesEdgeNote), findsOneWidget);
    expect(find.textContaining('trimmed'), findsOneWidget);
    await scrollTo(tester, k('zones-empty'));
    expect(k('zones-empty'), findsOneWidget);
    expect(h.state.privacyZones.zones, isEmpty);
  });

  testWidgetsT('add by tapping the map: one tap, one zone, 4 decimals, selected, sent to the server', (tester) async {
    final (h, map) = await pumpZones(tester);
    await addByTap(tester, map, 39.961234567, -82.998765432);
    final z = h.state.privacyZones.zones;
    expect(z.length, 1);
    expect(z.single.lat, closeTo(39.9612, 0.0006)); // the tap lands on a pixel, so within a pixel of the request
    final s = '${z.single.lat}';
    expect(s.split('.')[1].length, lessThanOrEqualTo(4));
    expect('${z.single.lon}'.split('.')[1].length, lessThanOrEqualTo(4));
    expect(z.single.radiusM, kZoneDefaultRadiusM);
    expect(k('zone-editor'), findsOneWidget, reason: 'the new zone is selected');
    expect(k('zone-add-banner'), findsNothing, reason: 'back to select mode');
    await tester.pumpAndSettle();
    expect(h.zc.posts.last.single.toJson()['lat'], z.single.lat);
  });

  testWidgetsT('tapping an existing zone SELECTS it and adds nothing; tapping empty map adds nothing', (tester) async {
    final (h, map) = await pumpZones(tester);
    await addByTap(tester, map, 39.9612, -82.9988);
    final zone = h.state.privacyZones.zones.single;
    // Deselect, then tap inside the circle.
    await scrollTo(tester, k('zone-tile-0'));
    await tester.tap(k('zone-tile-0')); // tile toggles selection off
    await tester.pumpAndSettle();
    expect(k('zone-editor'), findsNothing);
    await tapMapAt(tester, map, zone.lat + 0.0006, zone.lon);
    expect(h.state.privacyZones.zones.length, 1, reason: 'a tap on a zone never adds one');
    expect(k('zone-editor'), findsOneWidget, reason: 'it selected the zone');
    // Empty map, in select mode.
    await tapMapAt(tester, map, zone.lat, zone.lon - 0.0049); // 1.4 radii west: on the map, outside the circle, clear of the map's buttons
    expect(h.state.privacyZones.zones.length, 1);
    expect(k('zone-editor'), findsNothing, reason: 'a tap on nothing selects nothing');
  });

  testWidgetsT('"Add where I am" adds a zone at the phone\'s position, rounded', (tester) async {
    final (h, _) = await pumpZones(tester);
    await scrollTo(tester, k('zone-add-here'));
    await tester.tap(k('zone-add-here'));
    await tester.pumpAndSettle();
    final z = h.state.privacyZones.zones.single;
    expect((z.lat, z.lon), (39.9612, -82.9988));
    // Already there: the button still answers.
    await scrollTo(tester, k('zone-here'));
    await tester.tap(k('zone-here'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('The zone is around where you are now.'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgetsT('the website link is on this screen (build 76: Settings lost its own row) and opens <server>/me/privacy', (tester) async {
    final (h, _) = await pumpZones(tester);
    await scrollTo(tester, k('zones-website'));
    expect(find.descendant(of: k('zones-website'), matching: find.text('Also on the website')), findsOneWidget);
    await tester.tap(k('zones-website'));
    await tester.pumpAndSettle();
    expect(h.openedUrls.single.path, '/me/privacy');
  });

  testWidgetsT('a tap on a zone brings its editor into view; Done closes it', (tester) async {
    final (h, _) = await pumpZones(tester);
    await h.state.privacyZones.load();
    await h.state.privacyZones.setZones([for (var i = 0; i < 6; i++) PrivacyZone.normalized(lat: 39.9 + i / 100, lon: -83.0)]);
    await tester.pumpAndSettle();
    await scrollTo(tester, k('zone-tile-0'));
    expect(find.textContaining('tap to edit'), findsWidgets);
    expect(find.textContaining('39.9'), findsNothing, reason: 'no raw coordinates in the list');
    await tester.tap(k('zone-tile-0'));
    await tester.pumpAndSettle();
    final panel = tester.getRect(find.byKey(const Key('zones-panel')));
    final editor = tester.getRect(find.byKey(const Key('zone-editor')));
    expect(editor.top, greaterThanOrEqualTo(panel.top - 1));
    expect(editor.top, lessThan(panel.bottom - 100), reason: 'the editor was below six zone rows, off screen');
    await tester.tap(find.byKey(const Key('zone-done')));
    await tester.pumpAndSettle();
    expect(k('zone-editor'), findsNothing);
    expect(h.state.privacyZones.zones, hasLength(6));
  });

  testWidgetsT('"Add where I am" with no fix says so and adds nothing', (tester) async {
    final (h, _) = await pumpZones(tester, withFix: false);
    await scrollTo(tester, k('zone-add-here'));
    await tester.tap(k('zone-add-here'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No location yet'), findsOneWidget);
    expect(h.state.privacyZones.zones, isEmpty);
  });

  testWidgetsT('limit: 10 zones, then Add is off and the limit is said', (tester) async {
    final (h, _) = await pumpZones(tester);
    await h.state.privacyZones.load();
    await h.state.privacyZones.setZones([for (var i = 0; i < kZoneMax; i++) PrivacyZone.normalized(lat: 39.9 + i / 100, lon: -83.0)]);
    await tester.pumpAndSettle();
    await scrollTo(tester, k('zone-limit'));
    expect(find.textContaining('10 of 10 zones'), findsOneWidget);
    expect(tester.widget<FilledButton>(k('zone-add')).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(k('zone-add-here')).onPressed, isNull);
  });

  testWidgetsT('radius slider: 50 to 5000 m, saved when released; name saved on submit', (tester) async {
    final (h, map) = await pumpZones(tester);
    await addByTap(tester, map, 39.9612, -82.9988);
    await scrollTo(tester, k('zone-radius'));
    expect(find.textContaining('Radius: 300'), findsOneWidget);
    await tester.drag(k('zone-radius'), const Offset(400, 0)); // far right = the largest
    await tester.pumpAndSettle();
    expect(h.state.privacyZones.zones.single.radiusM, 5000);
    await tester.drag(k('zone-radius'), const Offset(-800, 0));
    await tester.pumpAndSettle();
    expect(h.state.privacyZones.zones.single.radiusM, 50);
    await scrollTo(tester, k('zone-name'));
    await tester.enterText(k('zone-name'), 'Home');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(h.state.privacyZones.zones.single.label, 'Home');
    expect(find.text('Home'), findsWidgets);
  });

  testWidgetsT('move on map relocates the selected zone; delete removes it and Undo brings it back', (tester) async {
    final (h, map) = await pumpZones(tester);
    await addByTap(tester, map, 39.9612, -82.9988);
    await scrollTo(tester, k('zone-move'));
    await tester.tap(k('zone-move'));
    await tester.pumpAndSettle();
    expect(find.textContaining('where the zone should move'), findsOneWidget);
    await tapMapAt(tester, map, 39.9597, -82.9983); // 220 m south: clear of the pin (24 px) and the banner
    expect(h.state.privacyZones.zones.length, 1);
    expect(h.state.privacyZones.zones.single.lat, closeTo(39.9597, 0.0002));
    await scrollTo(tester, k('zone-delete'));
    await tester.tap(k('zone-delete'));
    await tester.pumpAndSettle();
    expect(h.state.privacyZones.zones, isEmpty);
    expect(find.textContaining('Deleted'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(h.state.privacyZones.zones.length, 1);
  });

  testWidgetsT('trim distance is a setting and is sent', (tester) async {
    final (h, _) = await pumpZones(tester);
    await scrollTo(tester, k('zone-trim'));
    await tester.drag(k('zone-trim'), const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(h.state.privacyZones.trimM, kTrimMaxM);
    expect(h.zc.trim, kTrimMaxM);
  });

  group('purge of earlier uploads (zonePurge)', () {
    testWidgetsT('a new zone: the confirm sheet counts what the server holds, Remove purges and says how many', (tester) async {
      final (h, map) = await pumpZones(tester, purge: true);
      await addByTap(tester, map, 39.9612, -82.9988);
      await tester.pumpAndSettle();
      expect(k('zone-purge-sheet'), findsOneWidget);
      expect(find.textContaining('7 earlier pings'), findsOneWidget);
      expect(h.zc.purgeCalls, [true], reason: 'a dry run only until the person confirms');
      await tester.tap(k('zone-purge-confirm'));
      await tester.pumpAndSettle();
      expect(h.zc.purgeCalls, [true, false]);
      // Build 76: everything that was removed is said (the 2 observer positions used to go unmentioned).
      expect(find.textContaining('7 earlier pings, 2 observer positions inside this zone were removed'), findsOneWidget);
      expect(h.state.privacyZones.purgeQueue, isEmpty);
    });

    testWidgetsT('Keep them hidden: nothing is removed and the offer is gone', (tester) async {
      final (h, map) = await pumpZones(tester, purge: true);
      await addByTap(tester, map, 39.9612, -82.9988);
      await tester.pumpAndSettle();
      await tester.tap(k('zone-purge-keep'));
      await tester.pumpAndSettle();
      expect(h.zc.purgeCalls, [true]);
      expect(h.state.privacyZones.purgeQueue, isEmpty);
    });

    testWidgetsT('nothing stored inside the zone: no sheet at all', (tester) async {
      final (h, map) = await pumpZones(tester, purge: true, setup: (h) => h.zc.purgeAnswer = const ZonePurgeResult());
      await addByTap(tester, map, 39.9612, -82.9988);
      await tester.pumpAndSettle();
      expect(k('zone-purge-sheet'), findsNothing);
      expect(h.zc.purgeCalls, [true]);
    });

    testWidgetsT('an older server (no zonePurge): never offered, never called', (tester) async {
      final (h, map) = await pumpZones(tester);
      await addByTap(tester, map, 39.9612, -82.9988);
      await tester.pumpAndSettle();
      expect(k('zone-purge-sheet'), findsNothing);
      expect(h.zc.purgeCalls, isEmpty);
    });
  });

  group('offline and lazy key', () {
    testWidgetsT('offline: the zone is kept, the screen says it waits, and it goes out when the server answers', (tester) async {
      final (h, map) = await pumpZones(tester);
      h.zc.error = const CmatException('network error: down');
      await addByTap(tester, map, 39.9612, -82.9988);
      await tester.pumpAndSettle();
      expect(h.state.privacyZones.pending, isTrue);
      await scrollTop(tester);
      expect(find.textContaining('sent when the server can be reached'), findsOneWidget);
      // Build 76: "Try again" is on the message. Still down: it says so; back up: the zone goes out.
      await tester.tap(k('zone-retry'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Still not sent'), findsOneWidget);
      expect(h.zc.server, isEmpty);
      h.zc.error = null;
      await scrollTop(tester);
      await tester.tap(k('zone-retry'));
      await tester.pumpAndSettle();
      expect(k('zone-retry'), findsNothing);
      expect(h.zc.server.length, 1);
      await scrollTop(tester);
      expect(find.textContaining('Saved.'), findsOneWidget);
    });

    testWidgetsT('no driver key yet: usable, says it waits for a key, and sends once a key exists', (tester) async {
      final (h, map) = await pumpZones(tester, withKey: false);
      await addByTap(tester, map, 39.9612, -82.9988);
      expect(h.state.privacyZones.zones.length, 1);
      await scrollTop(tester);
      expect(find.textContaining('once this phone is set up'), findsOneWidget);
      expect(h.zc.posts, isEmpty);
      // The key arrives the way it does in the app (sign-up), not by a settings copy: those may not add or swap the key.
      expect(await h.state.requestKey(name: 'Phone'), isTrue);
      await tester.pumpAndSettle();
      expect(h.zc.server.length, 1, reason: 'the lazy key arrived, the waiting zone was sent');
    });
  });

  testWidgetsT('a server without driverPrivacy: a plain message, no editing, nothing sent', (tester) async {
    final (h, _) = await pumpZones(tester, capable: false);
    expect(k('zones-unsupported'), findsOneWidget);
    expect(find.textContaining('does not support privacy zones'), findsOneWidget);
    expect(k('zone-add'), findsNothing);
    expect(h.zc.posts, isEmpty);
  });

  group('layout', () {
    Future<void> checkTargets(WidgetTester tester) async {
      for (final id in ['zone-add', 'zone-add-here', 'zones-website']) {
        final f = k(id);
        if (f.evaluate().isEmpty) continue;
        await scrollTo(tester, f);
        final r = tester.getRect(f);
        expect(r.height, greaterThanOrEqualTo(47.9), reason: '$id is ${r.height} tall');
        expect(r.width, greaterThanOrEqualTo(47.9), reason: '$id is ${r.width} wide');
      }
    }

    for (final (name, size, scale, dark) in [
      ('iPhone', const Size(393, 852), 1.0, false),
      ('iPhone dark', const Size(393, 852), 1.0, true),
      ('iPhone 2.5x text', const Size(393, 852), 2.5, false),
      ('iPhone 2.5x text dark', const Size(393, 852), 2.5, true),
      ('iPad', const Size(1024, 1366), 1.0, false),
      ('iPad landscape dark', const Size(1366, 1024), 1.0, true),
      ('iPad 2.5x text', const Size(834, 1194), 2.5, false),
    ]) {
      testWidgetsT('$name: no overflow, targets at least 48 px, with a zone selected', (tester) async {
        final (h, map) = await pumpZones(tester, size: size, textScale: scale, brightness: dark ? Brightness.dark : Brightness.light);
        await h.state.privacyZones.load();
        await h.state.privacyZones.setZones([
          PrivacyZone.normalized(lat: 39.9612, lon: -82.9988, label: 'Home'),
          PrivacyZone.normalized(lat: 39.99, lon: -83.01, radiusM: 800),
        ]);
        await tester.pumpAndSettle();
        await scrollTo(tester, k('zone-tile-0'));
        await tester.tap(k('zone-tile-0'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await checkTargets(tester);
        for (final id in ['zone-move', 'zone-here', 'zone-delete']) {
          await scrollTo(tester, k(id));
          expect(tester.getSize(k(id)).height, greaterThanOrEqualTo(47.9), reason: id);
        }
        expect(tester.takeException(), isNull);
        // Tap the map in add mode at this size, too: nothing breaks.
        await scrollTo(tester, k('zone-add'));
        await tester.tap(k('zone-add'));
        await tester.pumpAndSettle();
        expect(tester.getRect(k('zone-add-banner')).height, lessThan(tester.getRect(k('zones-map')).height), reason: 'the banner never fills the map');
        await tapMapAt(tester, map, 39.9597, -82.9979);
        expect(h.state.privacyZones.zones.length, 3);
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgetsT('VoiceOver: the map, every zone and the sliders have spoken labels; the list edits without the map', (tester) async {
    final handle = tester.ensureSemantics();
    final (h, _) = await pumpZones(tester);
    await h.state.privacyZones.load();
    await h.state.privacyZones.setZones([PrivacyZone.normalized(lat: 39.9612, lon: -82.9988, label: 'Home', radiusM: 400)]);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'Map of your privacy zones\. 1 zone\.')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'Home, radius 400')), findsWidgets);
    await scrollTo(tester, k('zone-tile-0'));
    await tester.tap(k('zone-tile-0'));
    await tester.pumpAndSettle();
    await scrollTo(tester, k('zone-radius'));
    final tree = tester.getSemantics(find.byType(Scaffold).first).toStringDeep();
    expect(tree, contains('isSlider'));
    expect(tree, contains('value: "400 m"'), reason: 'the radius slider speaks its value');
    expect(tree, contains('increasedValue: "420 m"'));
    expect(find.bySemanticsLabel('Radius'), findsOneWidget);
    await scrollTo(tester, k('zone-trim'));
    expect(find.bySemanticsLabel('Trim distance'), findsOneWidget);
    expect(find.bySemanticsLabel('Cancel'), findsNothing, reason: 'the banner only exists in add / move mode');
    // The selected state is announced.
    final tile = tester.getSemantics(k('zone-tile-0'));
    expect(tile.flagsCollection.isSelected.name, 'isTrue');
    handle.dispose();
  });
}
