// The "New and quiet repeaters" layer on the Drive map (website: /map?nq=): what it draws, the names' rules, a tap, the Layers
// sheet's controls and list, the chip that says it is on, an older server and a failed read.
//
// Pictures: NQ_SHOTS=<folder> flutter test test/ui/map/new_quiet_layer_test.dart (NQ_BOARD=<a /v1/board answer> for real repeaters).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/map_prefs.dart';
import 'package:meshsonar/core/region_lookup.dart' show RegionIndexEntry;
import 'package:meshsonar/core/v1/region_board_api.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/design/map_panel.dart';
import 'package:meshsonar/ui/drive_screen.dart';
import 'package:meshsonar/ui/map/coverage_map.dart';
import 'package:meshsonar/ui/map/layers/map_layer.dart';
import 'package:meshsonar/ui/map/layers/new_quiet_layer.dart';
import 'package:meshsonar/ui/map/layers/new_quiet_model.dart';
import 'package:meshsonar/ui/map/layers/repeater_map_source.dart';
import 'package:meshsonar/ui/map/layers/repeater_name_labels.dart' show LabelPainter, labelBoundsFor;
import 'package:meshsonar/ui/map/legend_card.dart';

import '../fakes.dart';

const _cmh = RegionIndexEntry(code: 'CMH', slug: 'cmh', name: 'Columbus, US', url: 'https://cmh.meshsonar.com', bbox: [-83.5, 39.75, -82.45, 40.65]);
final _now = DateTime.utc(2026, 10, 16, 18);
String _k(int n) => n.toRadixString(16).padLeft(4, '0').padRight(64, '0');
DateTime _ago(int hours) => _now.subtract(Duration(hours: hours));

BoardRow _r(int n, String name, {int? first, int? quiet, bool room = false, (double, double)? at, bool placed = true}) => BoardRow(
      key: _k(n),
      name: name,
      isRoom: room,
      position: placed ? (lat: at?.$1 ?? 39.9 + n % 7 * 0.08, lon: at?.$2 ?? -83.3 + n % 11 * 0.07) : null,
      firstHeardAt: _ago(first ?? 5000),
      firstHeardSure: true,
      lastHeardAt: quiet == null ? _ago(1) : _ago(quiet + 72),
      lastHeardHow: HeardHow.path,
      wentQuietAt: quiet == null ? null : _ago(quiet),
    );

final _rows = [
  _r(0xA101, 'Hilltop', first: 5),
  _r(0xA202, 'Westerville Water Tower', first: 60),
  _r(0xA303, 'Grove City', first: 150),
  _r(0xB104, 'Old Barn', quiet: 10),
  _r(0xB205, 'Ridge', quiet: 100),
  _r(0xB306, 'Away', quiet: 20, placed: false),
  for (var i = 0; i < 40; i++) _r(0xC000 + i, 'Other $i'),
];

Future<Harness> _pump(WidgetTester t, {Size size = const Size(402, 874), Brightness theme = Brightness.dark, bool on = true, String mode = '7d', double dpr = 1, double text = 1, LatLng? center}) async {
  t.view.physicalSize = size * dpr;
  t.view.devicePixelRatio = dpr;
  addTearDown(t.view.reset);
  MapPanelStore.clear();
  MapPrefs.shared.setLayerPrefs(kDriveLayerPage, LayerPrefs(toggles: {kNewQuietLayerId: on}, modes: {kNewQuietLayerId: mode}));
  addTearDown(() => MapPrefs.shared.setLayerPrefs(kDriveLayerPage, LayerPrefs.empty));
  final h = Harness();
  h.clockNow = _now;
  h.client.regionsIndexResult = const [_cmh];
  await h.state.init();
  await h.state.updateSettings(h.state.settings.copyWith(regionManual: 'CMH'));
  await t.pumpWidget(AppScope(
    state: h.state,
    child: RepaintBoundary(
      key: const Key('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: meshSonarTheme(theme),
        home: MediaQuery(
          data: MediaQueryData(size: size, devicePixelRatio: dpr, textScaler: TextScaler.linear(text), padding: const EdgeInsets.only(top: 47, bottom: 106), viewPadding: const EdgeInsets.only(top: 47, bottom: 34)),
          child: const DriveScreen(),
        ),
      ),
    ),
  ));
  await _settle(t);
  _map(t).viewController!.map.move(center ?? const LatLng(40.2, -82.95), 9.2);
  await _settle(t);
  return h;
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 30));
  }
}

NewQuietPainter _painter(WidgetTester t) => t.widget<CustomPaint>(find.byKey(NewQuietLayer.paintKey)).painter! as NewQuietPainter;
CoverageMap _map(WidgetTester t) => t.widget<CoverageMap>(find.byKey(const Key('drive-map')));
Iterable<String> _of(NewQuietPainter p, BoardKind k) => p.dots.where((d) => d.kind == k).map((d) => d.row.label);

void main() {
  final was = NewQuietFeed.fetcher;
  late int reads;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final (family, file) in [
      ('Barlow', 'Barlow-Regular'), ('Barlow', 'Barlow-Medium'), ('Barlow', 'Barlow-SemiBold'), ('Barlow', 'Barlow-Bold'),
      ('IBMPlexSans', 'IBMPlexSans-SemiBold'), ('IBMPlexMono', 'IBMPlexMono-Medium'),
    ]) {
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File('assets/fonts/$file.ttf').readAsBytesSync())))).load();
    }
    final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    final roboto = File('${icons.parent.path}/Roboto-Regular.ttf');
    if (roboto.existsSync()) await (FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(roboto.readAsBytesSync())))).load();
    if (icons.existsSync()) await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
  });
  setUp(() {
    reads = 0;
    NewQuietFeed.fetcher = (u) async {
      expect(u, 'https://cmh.meshsonar.com');
      reads++;
      return RegionBoard(rows: _rows);
    };
  });
  tearDown(() => NewQuietFeed.fetcher = was);

  test('the choices in the website\'s words, both ways; anything else is 7 days of both; the last kind stays on', () {
    for (final m in ['24h', '72h', '7d', '24h-new', '72h-quiet', '7d-new']) {
      expect(NewQuietChoice.parse(m).mode, m);
    }
    expect(NewQuietChoice.parse('9d').mode, '7d');
    expect(NewQuietChoice.parse(null).mode, '7d');
    expect(NewQuietChoice.parse('24h-new').toggleFresh().mode, '24h-new');
    expect(NewQuietChoice.parse('24h-new').toggleQuiet().mode, '24h');
    expect(NewQuietChoice.parse('24h').toggleFresh().mode, '24h-quiet');
  });

  testWidgets('off: nothing is asked, the map is as it was', (t) async {
    await _pump(t, on: false);
    expect(reads, 0);
    expect(find.byKey(NewQuietLayer.paintKey), findsNothing);
    expect(_map(t).layerState!.isOn(kRosterLayerId), isTrue);
    expect(find.byKey(const Key('map-new-quiet-on')), findsNothing);
  });

  testWidgets('on: new, quiet and the other repeaters of the region; the usual repeaters make room; the chip takes it off', (t) async {
    await _pump(t);
    expect(reads, 1);
    final p = _painter(t);
    expect(_of(p, BoardKind.fresh), unorderedEquals(['Hilltop', 'Westerville Water Tower', 'Grove City']));
    expect(_of(p, BoardKind.quiet), unorderedEquals(['Old Barn', 'Ridge']));
    expect(_of(p, BoardKind.other), hasLength(40));
    final s = _map(t).layerState!;
    expect([for (final id in [kRosterLayerId, kNetworkLayerId, kLabelsLayerId, 'estimated']) s.isOn(id)], everyElement(isFalse));
    expect(find.text('New and quiet, 7 days'), findsOneWidget);
    await t.tap(find.byKey(const Key('map-new-quiet-on')));
    await _settle(t);
    expect(find.byKey(NewQuietLayer.paintKey), findsNothing);
    expect(_map(t).layerState!.isOn(kRosterLayerId), isTrue, reason: 'the repeaters are back');
    expect(MapPrefs.shared.layerPrefs(kDriveLayerPage).toggles[kNewQuietLayerId], isFalse);
  });

  testWidgets('the time and the kinds: a kind that is off is left out, not drawn grey', (t) async {
    await _pump(t, mode: '24h-new');
    final p = _painter(t);
    expect(_of(p, BoardKind.fresh), ['Hilltop']);
    expect(_of(p, BoardKind.quiet), isEmpty);
    expect(_of(p, BoardKind.other), isNot(contains('Old Barn')));
    expect(find.text('New, 24 hours'), findsOneWidget);
  });

  for (final (size, text) in [(const Size(402, 874), 1.0), (const Size(375, 667), 1.6), (const Size(1024, 768), 1.0)]) {
    testWidgets('no name is cut off, under a card or over another one: ${size.width.toInt()}x${size.height.toInt()} at ${text}x', (t) async {
      NewQuietFeed.fetcher = (_) async => RegionBoard(rows: [
            for (var i = 0; i < 90; i++) _r(0xD000 + i, 'Repeater $i', first: i.isEven ? 20 : null, quiet: i.isOdd ? 30 : null, at: (39.75 + (i * 37 % 90) / 100, -83.5 + (i * 53 % 105) / 100)),
          ]);
      await _pump(t, size: size, text: text);
      final names = _painter(t).drawnNames;
      // On the small phone with large text the cards and the panel leave no room between 90 dots: no name, never half of one.
      if (text == 1.0) expect(names, isNotEmpty);
      final box = t.getSize(find.byType(CoverageMap));
      final foot = size.width < 600 ? t.widget<CoverageMap>(find.byType(CoverageMap)).bottomClearance : 0.0;
      final cards = (t.state(find.byType(CoverageMap)) as dynamic).debugOverlayRects() as List<Rect>;
      for (final (i, (d, r)) in names.indexed) {
        expect(labelBoundsFor(box, EdgeInsets.zero).inflate(1).expandToInclude(r), labelBoundsFor(box, EdgeInsets.zero).inflate(1), reason: '${d.row.label} is cut off');
        expect(r.bottom, lessThanOrEqualTo(box.height - foot), reason: '${d.row.label} is under the drive panel');
        expect(r.top, greaterThanOrEqualTo(47), reason: '${d.row.label} is under the clock');
        expect(cards.any((c) => c.deflate(1).overlaps(r)), isFalse, reason: '${d.row.label} is under a card');
        for (final (_, other) in names.skip(i + 1)) {
          expect(r.deflate(0.5).overlaps(other), isFalse, reason: d.row.label);
        }
      }
    });
  }

  testWidgets('on a turned map every dot stands on its repeater and the names stay upright', (t) async {
    await _pump(t);
    final map = _map(t).viewController!.map;
    map.rotate(50);
    await _settle(t);
    final p = _painter(t);
    final i = p.dots.indexWhere((d) => d.row.label == 'Hilltop');
    final box = t.renderObject<RenderBox>(find.byKey(NewQuietLayer.paintKey));
    final on = t.getTopLeft(find.byType(CoverageMap)) + map.camera.latLngToScreenOffset(p.dots[i].at);
    expect((box.localToGlobal(p.at[i]) - on).distance, lessThan(1));
    expect((box.localToGlobal(p.at[i] + const Offset(10, 0)) - on - const Offset(10, 0)).distance, lessThan(1), reason: 'not turned with the map');
  });

  testWidgets('a tap on a dot opens the repeater panel, with its page', (t) async {
    await _pump(t);
    final p = _painter(t);
    final i = p.dots.indexWhere((d) => d.row.label == 'Hilltop');
    await t.tapAt(t.getTopLeft(find.byKey(NewQuietLayer.paintKey)) + p.at[i]);
    await _settle(t);
    expect(find.text('Hilltop'), findsWidgets);
    await t.tap(find.byKey(const Key('info-panel-header'))); // the panel opens collapsed
    await _settle(t);
    expect(find.textContaining('Repeater page'), findsWidgets);
  });

  testWidgets('Layers: the switch, the times, the kinds with counts, every repeater by name with its ID and day', (t) async {
    await _pump(t, size: const Size(402, 1600), on: false);
    await t.tap(find.byKey(const Key('drive-map-layers')));
    await _settle(t);
    Finder k(String s) => find.byKey(Key(s), skipOffstage: false);
    await t.ensureVisible(k('layer-newquiet'));
    await t.pump();
    await t.tap(k('layer-newquiet'));
    await _settle(t);
    expect(reads, 1);
    expect(find.text('New (3)', skipOffstage: false), findsOneWidget);
    expect(find.text('Quiet (3)', skipOffstage: false), findsOneWidget);
    expect(find.descendant(of: k('nq-row-new-${_k(0xA101)}'), matching: find.text('A101', skipOffstage: false)), findsOneWidget);
    expect(find.text('Away', skipOffstage: false), findsOneWidget, reason: 'one without a place is in the list');
    expect(find.text('1 of them has no position, so it is only in this list.', skipOffstage: false), findsOneWidget);
    await t.ensureVisible(k('nq-time-1').first);
    await t.pump();
    await t.tap(k('nq-time-1').first);
    await _settle(t);
    expect(find.text('New (1)', skipOffstage: false), findsOneWidget);
    expect(find.text('Quiet (2)', skipOffstage: false), findsOneWidget);
    await t.tap(k('nq-quiet'));
    await _settle(t);
    expect(MapPrefs.shared.layerPrefs(kDriveLayerPage).modes[kNewQuietLayerId], '24h-new');
    expect(reads, 1, reason: 'another time is no new read');
  });

  testWidgets('an older server: the switch says why and the map keeps its repeaters', (t) async {
    NewQuietFeed.fetcher = (_) async => throw const BoardNotOffered();
    await _pump(t, size: const Size(402, 1600));
    expect(_map(t).layerState!.isOn(kRosterLayerId), isTrue);
    expect(find.byKey(NewQuietLayer.paintKey), findsNothing);
    await t.tap(find.byKey(const Key('drive-map-layers')));
    await _settle(t);
    // What this map cannot draw is one closed line at the end, with the reason.
    await t.scrollUntilVisible(find.byKey(const Key('layers-not-here-toggle')), 200, scrollable: find.descendant(of: find.byKey(const Key('layers-sheet')), matching: find.byType(Scrollable)).last);
    await t.tap(find.byKey(const Key('layers-not-here-toggle')));
    await _settle(t);
    expect(find.text('New and quiet repeaters', skipOffstage: false), findsOneWidget);
    expect(find.text('Not available on this server yet', skipOffstage: false), findsWidgets);
  });

  testWidgets('a read that fails keeps the map and offers Retry; one still reading its dates is asked again', (t) async {
    var n = 0;
    NewQuietFeed.fetcher = (_) async => switch (++n) { 1 => throw Exception('down'), 2 => RegionBoard(datesReady: false, rows: _rows), _ => RegionBoard(rows: _rows) };
    final feed = NewQuietFeed(clock: () => _now)..follow(const RosterRegion(slug: 'cmh', name: 'Columbus', baseUrl: 'https://cmh.meshsonar.com'));
    addTearDown(feed.dispose);
    await t.pump();
    expect(feed.state, MapFeedState.failed);
    await feed.load();
    expect(feed.board!.datesReady, isFalse);
    await t.pump(const Duration(seconds: 6));
    expect(feed.board!.datesReady, isTrue);
    expect(n, 3);
    feed.follow(null);
    expect(feed.board, isNull);
    await t.pump(const Duration(minutes: 6));
    expect(n, 3, reason: 'off: no more reads');
  });

  testWidgets('the legend explains the three marks while the layer is on', (t) async {
    await t.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: const Scaffold(body: LegendCard(on: {kNewQuietLayerId}, initiallyOpen: true))));
    await t.pump();
    expect(find.byKey(const Key('legend-section-newquiet')), findsOneWidget);
    expect(find.text('Quiet for 72 hours or more'), findsOneWidget);
  });

  test('a tap on the map\'s point carries the region, so its page opens', () {
    final p = boardPoint(_rows.first, const RosterRegion(slug: 'cmh', name: 'Columbus', baseUrl: 'https://cmh.meshsonar.com'));
    expect(RepeaterHit(p).point.region!.slug, 'cmh');
    expect(p.key, _k(0xA101));
  });

  // ---------------------------------------------------------------- pictures
  final out = Platform.environment['NQ_SHOTS'];
  testWidgets('pictures', skip: out == null, (t) async {
    LabelPainter.fontFamily = 'IBMPlexSans';
    addTearDown(() => LabelPainter.fontFamily = null);
    final file = Platform.environment['NQ_BOARD'];
    if (file != null) {
      final data = (jsonDecode(File(file).readAsStringSync()) as Map)['data'];
      NewQuietFeed.fetcher = (_) async => RegionBoard.parse(data);
    }
    Future<void> shot(String name) async {
      final b = t.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
      await t.runAsync(() async {
        final i = await b.toImage(pixelRatio: 2);
        final d = await i.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(d!.buffer.asUint8List());
      });
    }

    for (final b in Brightness.values) {
      await _pump(t, theme: b);
      await shot('app-map-${b.name}');
      await t.tap(find.byKey(const Key('drive-map-layers')));
      await _settle(t);
      await t.scrollUntilVisible(find.byKey(const Key('nq-new')), 120, scrollable: find.descendant(of: find.byKey(const Key('layers-sheet')), matching: find.byType(Scrollable)).last);
      await _settle(t);
      await shot('app-layers-${b.name}');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    }
  });
}
