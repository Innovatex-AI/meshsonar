// One map engine (Andy, Dec 12 2026: "every map follows the person's map choices, like CSS"): the small maps, the radio tools'
// maps, the Live map's packets, the Planner, the drive report, the link lines and the CarPlay gap rings all draw through the shared
// look (icon set, Icon and Label size, palette, theme) instead of their own discs, icons and colours.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/colour_palette.dart';
import 'package:meshsonar/core/coverage_v2.dart' show CoverageBand;
import 'package:meshsonar/core/drive_report.dart' show ReportCell;
import 'package:meshsonar/core/map_definition.dart';
import 'package:meshsonar/core/map_links.dart';
import 'package:meshsonar/core/map_look.dart';
import 'package:meshsonar/core/map_prefs.dart';
import 'package:meshsonar/platform/car_pin_image.dart' show carGapRingArgb, withCarGapRing;
import 'package:meshsonar/radio/protocol.dart' show AdvType;
import 'package:meshsonar/ui/map/active_map_definition.dart';
import 'package:meshsonar/ui/map/coverage_bands.dart';
import 'package:meshsonar/ui/map/icon_set_painter.dart';
import 'package:meshsonar/ui/map/layers/link_lines_layer.dart';
import 'package:meshsonar/ui/map/layers/plan_layer.dart';
import 'package:meshsonar/ui/map/layers/plan_overlay.dart' show PlanOverlayNodeKind;
import 'package:meshsonar/ui/map/look_marker.dart';
import 'package:meshsonar/ui/map/node_symbol.dart';
import 'package:meshsonar/ui/network/live/live_map_view.dart' show liveOriginRole;
import 'package:meshsonar/ui/report/drive_report_screen.dart' show reportCellBand, reportCellStyle;
import 'package:meshsonar/ui/theme.dart';
import 'package:meshsonar/ui/tools/tool_kit.dart';

MapDefinition _live() => MapDefinition.parse(File('test/fixtures/map_v2/definition-v2-minor7-cmh.json').readAsStringSync());

void _useLive() {
  ActiveMapDefinition.notifier.value = _live();
  addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
}

void main() {
  tearDown(MapPrefs.shared.resetLook);

  group('hop badge', () {
    test('the website\'s geometry: centre = head + (0.78 headR k, -0.78 headR k), radius max(7, 0.55 headR k)', () {
      final spec = fallbackMapLook;
      final beacon = spec.set('beacon'), chart = spec.set('chart');
      const k = 0.85 * 1.5;
      final b = hopBadgeGeometry(beacon, 'repeater', k);
      final head = Offset(0, -beacon.headFromTip * k);
      expect(b.centre.dx, closeTo(head.dx + 0.78 * beacon.headR * k, 1e-9));
      expect(b.centre.dy, closeTo(head.dy - 0.78 * beacon.headR * k, 1e-9));
      expect(b.radius, closeTo(0.55 * beacon.headR * k, 1e-9));
      // A centred set: the head is on the point; a small Icon size keeps the 7 px floor.
      final c = hopBadgeGeometry(chart, 'repeater', 0.85 * 0.85);
      expect(c.centre.dx, closeTo(0.78 * chart.headR * 0.85 * 0.85, 1e-9));
      expect(c.centre.dy, closeTo(-0.78 * chart.headR * 0.85 * 0.85, 1e-9));
      expect(c.radius, 7);
      expect(lookSymbolBelow(beacon, 'repeater', 1), 0);
      expect(lookSymbolBelow(chart, 'repeater', 1), chart.headR);
    });

    testWidgets('colours: the definition\'s path style, else the look\'s accent', (t) async {
      expect(hopBadgeColours(dark: true).fill, Color(MapDefinition.bundled.mapLook.accent.dark));
      _useLive();
      expect(hopBadgeColours(dark: false).fill, const Color(0xFF1D4ED8));
    });
  });

  group('LookMarker', () {
    testWidgets('is the person\'s icon set symbol, scaled by their Icon size, with the badge at the head\'s upper right', (t) async {
      await t.pumpWidget(const MaterialApp(home: Center(child: LookMarker(key: Key('m'), role: 'repeater', badge: 3))));
      final normal = t.getSize(find.byKey(const Key('m'))).width;
      final painter = t.widget<CustomPaint>(find.descendant(of: find.byKey(const Key('m')), matching: find.byType(CustomPaint)).first).painter! as LookSymbolPainter;
      expect(painter.role, 'repeater');
      expect(painter.set.id, 'beacon');
      expect(painter.markerScale, closeTo(kMarkerSpriteScale, 1e-9));
      expect(find.text('3'), findsOneWidget);
      final mid = t.getCenter(find.byKey(const Key('m')));
      final badge = t.getCenter(find.byType(HopBadge));
      expect(badge.dx, greaterThan(mid.dx));
      expect(badge.dy, lessThan(mid.dy));

      MapPrefs.shared.iconSize = MapSizeChoice.large;
      MapPrefs.shared.pickIconSet('pulse', labelStyle: 'outline', labelFont: 'plex-sans');
      await t.pump();
      final p2 = t.widget<CustomPaint>(find.descendant(of: find.byKey(const Key('m')), matching: find.byType(CustomPaint)).first).painter! as LookSymbolPainter;
      expect(p2.set.id, 'pulse');
      expect(p2.markerScale, closeTo(kMarkerSpriteScale * 1.25, 1e-9));
      expect(t.getSize(find.byKey(const Key('m'))).width, isNot(normal));
    });
  });

  group('LookLabel', () {
    testWidgets('uses the map names\' ink, font and Label size', (t) async {
      MapPrefs.shared.look = MapPrefs.shared.look.copyWith(labelInk: 'warm', labelStyle: 'outline');
      await t.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: const Center(child: LookLabel('2 · Hill'))));
      final fill = t.widgetList<Text>(find.text('2 · Hill')).last;
      expect(fill.style!.color, const Color(0xFFFFD9B3));
      expect(fill.style!.fontFamily, 'IBMPlexSans');
      final size = fill.style!.fontSize!;
      MapPrefs.shared.labelSize = MapSizeChoice.small;
      await t.pump();
      expect(t.widgetList<Text>(find.text('2 · Hill')).last.style!.fontSize!, closeTo(size * 0.85, 1e-9));
    });
  });

  group('plan role', () {
    test('MapLookSpec carries the definition\'s plan colours (symbols.plan), else the accent', () {
      expect(_live().mapLook.planDiscOr.light, 0xFF6A1B9A);
      expect(_live().mapLook.planIconOr.dark, 0xFF12161B);
      expect(fallbackMapLook.planDiscOr.dark, fallbackMapLook.accent.dark);
    });

    test('every set paints a plan symbol (planned dashed, installed solid)', () {
      for (final set in fallbackMapLook.sets) {
        for (final kind in PlanOverlayNodeKind.values) {
          final rec = ui.PictureRecorder();
          paintIconSymbol(Canvas(rec), spec: _live().mapLook, set: set, role: 'plan', fresh: PlanNodeMarker.freshnessOf(kind), dark: false);
          rec.endRecording().dispose();
        }
      }
      expect(PlanNodeMarker.freshnessOf(PlanOverlayNodeKind.planned).ring, 'dashed');
      expect(PlanNodeMarker.freshnessOf(PlanOverlayNodeKind.installed).ring, 'solid');
    });

    testWidgets('a plan marker is drawn through the look and follows the Icon size', (t) async {
      await t.pumpWidget(const MaterialApp(home: Center(child: PlanNodeMarker(key: Key('p'), kind: PlanOverlayNodeKind.planned, targetColour: Color(0xFF123456)))));
      final s1 = t.getSize(find.byKey(const Key('p'))).width;
      final p = t.widget<CustomPaint>(find.descendant(of: find.byKey(const Key('p')), matching: find.byType(CustomPaint))).painter! as LookSymbolPainter;
      expect(p.role, 'plan');
      expect(p.tint, isNull);
      MapPrefs.shared.iconSize = MapSizeChoice.extraLarge;
      await t.pump();
      expect(t.getSize(find.byKey(const Key('p'))).width, closeTo(s1 * 1.5, 0.01));
    });
  });

  group('tool maps', () {
    test('advert types map to the set\'s roles', () {
      expect(lookRoleOfAdvType(AdvType.chat), 'companion');
      expect(lookRoleOfAdvType(AdvType.repeater), 'repeater');
      expect(lookRoleOfAdvType(AdvType.room), 'room');
      expect(lookRoleOfAdvType(99), 'unknown');
    });

    testWidgets('pins are look symbols with the hop badge, never Material icons', (t) async {
      ToolMap.tilesEnabled = false;
      addTearDown(() => ToolMap.tilesEnabled = true);
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: ToolMap(
            pins: [MapPin(point: LatLng(40.1, -82.9), label: 'You', role: 'companion'), MapPin(point: LatLng(40.2, -82.8), label: 'Hop 1', n: 1)],
            semanticLabel: 'Two points.',
          ),
        ),
      ));
      await t.pump();
      final markers = t.widgetList<LookMarker>(find.byType(LookMarker)).toList();
      expect(markers.map((m) => m.role), containsAll(['companion', 'repeater']));
      expect(markers.firstWhere((m) => m.role == 'repeater').badge, 1);
      expect(find.byType(Icon), findsNothing);
    });
  });

  group('drive report cells', () {
    test('take the coverage map\'s band rule and measured style', () {
      final none = ReportCell(0, 0)..pings = 3;
      final noSnr = ReportCell(0, 1)
        ..pings = 2
        ..heard = 1;
      final strong = ReportCell(0, 2)
        ..pings = 2
        ..heard = 2
        ..bestSnr = 12;
      expect(reportCellBand(none), CoverageBand.noReply);
      expect(reportCellBand(noSnr), CoverageBand.heardNoSnr);
      expect(reportCellBand(strong), CoverageBand.excellent);
      final bands = CoverageBandColors.of(ColourPalette.standard, Brightness.dark, definition: _live());
      expect(reportCellStyle(bands, strong).fill, bands[5].withValues(alpha: 0.85));
    });
  });

  group('link lines', () {
    testWidgets('band colour by SNR, width by packets, dashed neutral when no SNR', (t) async {
      _useLive();
      late List<Widget> layers;
      await t.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.dark, definition: _live()),
        home: Builder(builder: (c) {
          layers = linkLineLayers(
            c,
            const LinkSet(id: 'repeater:aa', lat: 40, lon: -83, title: 'A', ends: [
              LinkEnd(lat: 40.1, lon: -83, id: 'b', pings: 1, snr: 10),
              LinkEnd(lat: 40.2, lon: -83, id: 'c', pings: 400),
            ]),
            labels: false,
          );
          return const SizedBox();
        }),
      ));
      final lines = (layers.first as PolylineLayer).polylines;
      final strong = lines.firstWhere((l) => l.points.last.latitude == 40.1), unknown = lines.firstWhere((l) => l.points.last.latitude == 40.2);
      final bands = CoverageBandColors.of(ColourPalette.standard, Brightness.dark, definition: _live());
      expect(strong.color.toARGB32() & 0xFFFFFF, bands[linkBand(const LinkEnd(lat: 0, lon: 0, id: 'x', pings: 1, snr: 10))!].toARGB32() & 0xFFFFFF);
      expect(strong.pattern.segments, isNull);
      expect(unknown.pattern.segments, isNotNull);
      expect(unknown.strokeWidth, greaterThan(strong.strokeWidth));
      expect(linkBand(const LinkEnd(lat: 0, lon: 0, id: 'x', pings: 1)), isNull);
    });
  });

  group('Live map and CarPlay', () {
    test('a packet origin is drawn in its own role, else unknown', () {
      expect(liveOriginRole('companion'), 'companion');
      expect(liveOriginRole('repeater'), 'repeater');
      expect(liveOriginRole(null), 'unknown');
      expect(liveOriginRole('weird'), 'unknown');
    });

    test('CarPlay gap rings take the definition\'s colours for the car\'s appearance', () {
      final look = MapDefinition.bundled.mapLook;
      expect(carGapRingArgb(silent: true, dark: true), look.accent.dark);
      expect(carGapRingArgb(silent: false, dark: false), look.plain.light);
      expect(withCarGapRing({'kind': 'silent'}, dark: false)['ring'], look.accent.light);
      expect(withCarGapRing({'status': 'unmapped', 'gap': true}, dark: true)['ring'], look.plain.dark);
    });
  });

}
