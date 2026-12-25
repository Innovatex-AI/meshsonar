// The map's location button between drives (Dec 13 2026, Andy: "It likes to hang up even when hitting locate. Then it will work").
// Before: with the map already following, a tap only flipped heading-up (nothing to turn by without a drive), and before any fix
// the button was hidden. Now, with no live puck, every tap recentres, asks for a fresh fix, and shows a spinner while it waits.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/map_prefs.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/map/core/map_view_controller.dart';
import 'package:meshsonar/ui/map/coverage_map.dart';
import 'package:meshsonar/ui/map/live_puck.dart';

void main() {
  late int asked;
  late MapPrefs prefs;
  late MapViewController view;

  setUp(() {
    asked = 0;
    prefs = MapPrefs();
    view = MapViewController();
  });

  Widget app({LatLng? position, bool locating = false, bool driving = false, PuckController? puck}) => MaterialApp(
        theme: meshSonarTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 800,
            child: CoverageMap(
              key: const Key('map'),
              viewController: view,
              pings: const [],
              puck: puck,
              prefs: prefs,
              position: position,
              showTiles: false,
              fallbackCenter: const LatLng(39.96, -83.0),
              onLayers: () {},
              onLocate: () => asked++,
              locating: locating,
              driving: driving,
            ),
          ),
        ),
      );

  Finder button() => find.byKey(const Key('map-recenter'));
  bool shown(WidgetTester t) => t.widget<AnimatedOpacity>(find.descendant(of: button(), matching: find.byType(AnimatedOpacity)).first).opacity == 1;

  testWidgets('never located yet: the button is there, and a tap asks for a fix', (t) async {
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(button(), findsOneWidget);
    expect(shown(t), isTrue);
    expect(find.bySemanticsLabel('Show my location'), findsOneWidget);
    await t.tap(button());
    await t.pump();
    expect(asked, 1);
  });

  testWidgets('already following: a tap still asks for a fresh fix (it used to flip heading-up and nothing happened)', (t) async {
    await t.pumpWidget(app(position: const LatLng(40, -83)));
    await t.pumpAndSettle();
    expect(prefs.headingUp, isFalse);
    await t.tap(button());
    await t.pump();
    expect(asked, 1);
    expect(prefs.headingUp, isFalse);
    await t.tap(button());
    await t.pump();
    expect(asked, 2, reason: 'every tap locates');
    expect(prefs.headingUp, isFalse);
  });

  testWidgets('a drive that starts brings the map to the driver, wherever it was looking; a drag during the drive is left alone', (t) async {
    const me = LatLng(40, -83);
    await t.pumpWidget(app(position: me));
    await t.pumpAndSettle();
    await t.drag(find.byKey(const Key('map')), const Offset(0, -300));
    await t.pumpAndSettle();
    view.map.move(const LatLng(22, -82.6), 7);
    await t.pumpAndSettle();
    await t.pumpWidget(app(position: me, driving: true));
    await t.pumpAndSettle();
    expect(view.map.camera.visibleBounds.contains(me), isTrue);
    expect(view.map.camera.zoom, greaterThan(11));
    await t.drag(find.byKey(const Key('map')), const Offset(0, -300));
    await t.pumpAndSettle();
    final there = view.map.camera.center;
    await t.pumpWidget(app(position: const LatLng(40.001, -83), driving: true));
    await t.pumpAndSettle();
    expect(view.map.camera.center.latitude, closeTo(there.latitude, 1e-6));
  });

  testWidgets('a spinner rings the button while a fix is awaited; the fix moves the camera, zooming in from an overview', (t) async {
    await t.pumpWidget(app(locating: false));
    await t.pumpAndSettle();
    final map = view.map;
    map.move(const LatLng(39.0, -84.0), 6); // looking at the whole state
    await t.pump();
    await t.tap(button());
    await t.pumpWidget(app(locating: true));
    await t.pump();
    expect(find.byKey(const Key('map-locating')), findsOneWidget);
    expect(find.bySemanticsLabel('Finding your location'), findsOneWidget);
    await t.pumpWidget(app(position: const LatLng(40.0, -83.0)));
    await t.pump();
    expect(find.byKey(const Key('map-locating')), findsNothing);
    expect(map.camera.center.latitude, closeTo(40.0, 0.05));
    expect(map.camera.zoom, greaterThan(13));
  });

  testWidgets('a moved map: the fix waits for the tap; then the camera goes to the phone', (t) async {
    await t.pumpWidget(app(position: const LatLng(40, -83)));
    await t.pumpAndSettle();
    await t.drag(find.byKey(const Key('map')), const Offset(0, 300));
    await t.pumpAndSettle();
    final map = view.map;
    final moved = map.camera.center;
    await t.pumpWidget(app(position: const LatLng(40.001, -83)));
    await t.pump();
    expect(map.camera.center, moved, reason: 'a map the person moved is never moved by code');
    await t.tap(button());
    await t.pump();
    expect(asked, 1);
    expect(map.camera.center.latitude, closeTo(40.001, 0.01));
  });

  testWidgets('a drive that has no position yet: still the plain location button (the drive itself does not start a second GPS)', (t) async {
    final puck = PuckController(clock: () => DateTime.utc(2026, 12, 13));
    await t.pumpWidget(app(position: const LatLng(40, -83), puck: puck));
    await t.pumpAndSettle();
    // No pose yet: still the locate button.
    expect(find.bySemanticsLabel('Show my location'), findsOneWidget);
  });
}
