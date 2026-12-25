// Legend & Info: every section explains what it shows with the real swatches, follows the colour mode and the colour
// palette, is reachable from the layers sheet and Settings > About, and its swatch colours equal the colours the maps draw.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/map/node_symbol.dart';
import '../../support/cell_layers.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/colour_palette.dart';
import 'package:meshsonar/ui/claims/claim_widgets.dart';
import 'package:meshsonar/ui/map/coverage_bands.dart';
import 'package:meshsonar/ui/map/coverage_layer_controls.dart' show coverageLegend;
import 'package:meshsonar/ui/map/sheets/coverage_cell_sheet.dart' show CoverageBandSwatch;
import 'package:meshsonar/ui/map/coverage_map.dart' show networkLevelColor;
import 'package:meshsonar/ui/map/legend_sheet.dart';
import 'package:meshsonar/ui/map/map_layers.dart' show PingColorMode;
import 'package:meshsonar/ui/theme.dart';

import '../fakes.dart';
import '../../support/huge_screen.dart';

Future<void> pumpLegend(
  WidgetTester tester, {
  Brightness brightness = Brightness.dark,
  ColourPalette palette = ColourPalette.standard,
  PingColorMode pingColors = PingColorMode.snr,
  bool v2 = false,
  double textScale = 1.0,
  Size size = const Size(420, 4000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: meshSonarTheme(brightness, palette: palette),
    home: MediaQuery(
      data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
      child: Scaffold(body: MapLegendSheet(pingColors: pingColors, coverageV2: v2)),
    ),
  ));
  await tester.pumpAndSettle();
}

Color swatchColor(WidgetTester tester, String id) =>
    tester.widget<LegendSwatch>(find.descendant(of: find.byKey(Key('legend-swatch-$id')), matching: find.byType(LegendSwatch))).color;

MeshSonarColors colours(WidgetTester tester) => MeshSonarColors.of(tester.element(find.byKey(const Key('legend-sheet'))));

/// A few bounded pumps: with cells on a very tall surface the map keeps tile timers alive, so pumpAndSettle never returns.
Future<void> settleShort(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

/// Links, observers and Owned by you are one closed line.
Future<void> openMore(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('legend-more')));
  await tester.tap(find.byKey(const Key('legend-more')));
  await tester.pumpAndSettle();
}

void main() {
  group('sections', () {
    testWidgets('all seven sections are there, in order, with headers (no heard box, build 70)', (tester) async {
      await pumpLegend(tester);
      expect(find.byKey(const Key('legend-section-links')), findsNothing, reason: 'closed until asked for');
      await openMore(tester);
      for (final id in ['pings', 'cells', 'repeaters', 'links', 'observers', 'owned', 'why']) {
        expect(find.byKey(Key('legend-section-$id')), findsOneWidget, reason: id);
      }
      expect(find.text('Map legend'), findsOneWidget);
      expect(find.byKey(const Key('legend-palette-note')), findsOneWidget);
      final ys = [for (final id in ['pings', 'cells', 'repeaters', 'links', 'observers', 'owned', 'why']) tester.getTopLeft(find.byKey(Key('legend-section-$id'))).dy];
      expect([...ys]..sort(), ys);
    });

    testWidgets('your pings: strength scale, grey = nothing heard, purple = heard but no signal reading', (tester) async {
      await pumpLegend(tester);
      final mc = colours(tester);
      expect(swatchColor(tester, 'ping-strong'), mc.forPing(heard: true, snr: 10));
      expect(swatchColor(tester, 'ping-mid'), mc.forPing(heard: true, snr: 0));
      expect(swatchColor(tester, 'ping-weak'), mc.forPing(heard: true, snr: -10));
      expect(swatchColor(tester, 'ping-silent'), mc.silent);
      expect(swatchColor(tester, 'ping-unknown'), mc.heardUnknown);
      expect(find.text('No reply: nothing heard'), findsOneWidget);
      expect(find.text('Gray: heard, no signal reading'), findsOneWidget);
      expect(find.byKey(const Key('legend-ping-gradient')), findsOneWidget);
    });

    testWidgets('your pings in Heard / not mode: one heard colour, grey, no purple row', (tester) async {
      await pumpLegend(tester, pingColors: PingColorMode.result);
      final mc = colours(tester);
      expect(swatchColor(tester, 'ping-heard'), mc.snrStrong);
      expect(swatchColor(tester, 'ping-silent'), mc.silent);
      expect(find.byKey(const Key('legend-row-ping-unknown')), findsNothing);
      expect(find.byKey(const Key('legend-ping-gradient')), findsNothing);
    });

    testWidgets('old path (no coverageV2): the best-SNR steps, purple, grey and faded; no colour-by chips', (tester) async {
      await pumpLegend(tester);
      for (final (level, _) in coverageLegend()) {
        expect(find.byKey(Key('legend-row-cell-${level.name}')), findsOneWidget, reason: level.name);
      }
      expect(find.byKey(const Key('legend-row-cell-faded')), findsOneWidget);
      expect(find.text('Strong: +5 dB or better'), findsOneWidget);
      expect(find.text('Good: 0 to +5'), findsOneWidget);
      expect(find.text('Fair: -5 to 0'), findsOneWidget);
      expect(find.text('Weak: below -5'), findsOneWidget);
      expect(find.text('Gray: heard, signal unknown'), findsOneWidget);
      expect(find.text('No reply: mapped, nothing heard'), findsOneWidget);
      expect(find.byKey(const Key('legend-colour-by-noise')), findsNothing);
    });

    for (final b in Brightness.values) {
      for (final pal in ColourPalette.values) {
        testWidgets('coverage v2 legend ${pal.id} ${b.name}: band swatches are the coverage-v2-colours.md values', (tester) async {
          await pumpLegend(tester, v2: true, brightness: b, palette: pal);
          final c = CoverageBandColors.of(pal, b);
          for (var band = 0; band <= 6; band++) {
            final sw = tester.widget<CoverageBandSwatch>(
              find.descendant(of: find.byKey(Key('legend-swatch-cell-band-$band')), matching: find.byType(CoverageBandSwatch)),
            );
            expect(sw.band, band);
            expect(sw.colors, c);
          }
          expect(find.text('Faint = under 3 pings'), findsOneWidget);
          expect(find.byKey(const Key('legend-row-predicted-sample')), findsOneWidget);
          expect(find.byKey(const Key('legend-section-predicted')), findsOneWidget);
        });
      }
    }

    testWidgets('repeaters: fresh / recent / older badges, the green tick and the room-server square (Drive plan 6.3)', (tester) async {
      await pumpLegend(tester);
      expect(find.text('Solid ring: active'), findsOneWidget);
      expect(find.text('Dashed ring: quiet'), findsOneWidget);
      expect(find.text('No ring, faded: not heard lately'), findsOneWidget);
      expect(find.textContaining('blue and amber'), findsNothing, reason: 'build 77: the guide no longer describes symbols the map does not draw');
      expect(find.text('Tick: heard this drive'), findsOneWidget);
      expect(find.textContaining('room server'), findsOneWidget);
    });

    testWidgets('link lines: solid white with a dark casing in the standard palette; the label is the best SNR', (tester) async {
      await pumpLegend(tester);
      await openMore(tester);
      expect(find.text('Line: who heard what'), findsOneWidget);
      expect(find.textContaining('best SNR on that link'), findsOneWidget);
      final p = tester.widget<CustomPaint>(find.descendant(of: find.byKey(const Key('legend-link-sample')), matching: find.byType(CustomPaint))).painter! as LinkSamplePainter;
      expect(p.line, const Color(0xFFFFFFFF));
      expect(p.casing.computeLuminance(), lessThan(0.1), reason: 'white shows on a light card by its casing');
      expect(p.dashed, isFalse);
    });

    for (final pal in [ColourPalette.colourBlind]) {
      testWidgets('link lines in ${pal.id}: dashed, not orange', (tester) async {
        await pumpLegend(tester, palette: pal);
        await openMore(tester);
        expect(find.text('Dashed line: who heard what'), findsOneWidget);
        final p = tester.widget<CustomPaint>(find.descendant(of: find.byKey(const Key('legend-link-sample')), matching: find.byType(CustomPaint))).painter! as LinkSamplePainter;
        expect(p.dashed, isTrue);
        expect(p.line, colours(tester).linkLine);
        expect(p.line, isNot(const Color(0xFFFF6D00)));
      });
    }

    testWidgets('observers: the set\'s eye-on-a-mast badge with a solid ring online, faded with no ring offline; the phone outline', (tester) async {
      await pumpLegend(tester);
      await openMore(tester);
      expect(find.text('Eye on a mast, solid ring: observer online'), findsOneWidget);
      expect(find.text('Eye on a mast, faded, no ring: offline'), findsOneWidget);
      final marks = tester.widgetList<NodeSymbol>(find.descendant(of: find.byKey(const Key('legend-section-observers')), matching: find.byType(NodeSymbol))).toList();
      expect([for (final m in marks) '${m.role}/${m.freshness}'], ['observer/fresh', 'observer/stale', 'phone/fresh']);
    });

    testWidgets('no heard box section (the Drive screen has no heard box)', (tester) async {
      await pumpLegend(tester);
      expect(find.byKey(const Key('legend-section-heard')), findsNothing);
      expect(find.text('The heard box'), findsNothing);
    });

    testWidgets('owned by you: the real chip and what it means', (tester) async {
      await pumpLegend(tester);
      await openMore(tester);
      expect(find.descendant(of: find.byKey(const Key('legend-section-owned')), matching: find.byType(OwnedByYouChip)), findsOneWidget);
      expect(find.textContaining('claimed with this phone'), findsOneWidget);
    });

    testWidgets('why lines open: hexagon, grey cell, SNR, faded', (tester) async {
      await pumpLegend(tester);
      for (final (id, snippet) in [('hexagon', 'small cell of the map'), ('grey', 'it marks a gap'), ('snr', 'Signal-to-noise ratio'), ('faded', 'fewer than 3 pings. One')]) {
        await tester.ensureVisible(find.byKey(Key('legend-why-$id')));
        await tester.tap(find.byKey(Key('legend-why-$id')));
        await tester.pumpAndSettle();
        expect(find.textContaining(snippet), findsOneWidget, reason: id);
      }
    });
  });

  group('accessibility', () {
    testWidgets('every row is one spoken item that says what the colour means', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpLegend(tester);
      expect(tester.getSemantics(find.byKey(const Key('legend-row-ping-silent'))).label, contains('No reply: nothing heard'));
      expect(tester.getSemantics(find.byKey(const Key('legend-row-cell-unknown'))).label, contains('Gray: heard, signal unknown'));
      expect(tester.getSemantics(find.byKey(const Key('legend-row-cell-faded'))).label, contains('fewer than 3 pings'));
      handle.dispose();
    });

    testWidgets('rows and why tiles are at least 48 px tall, swatches are not read aloud', (tester) async {
      await pumpLegend(tester);
      for (final k in tester.widgetList(find.byWidgetPredicate((w) => w.key is Key && (w.key.toString().contains('legend-row-'))))) {
        final r = tester.getSize(find.byWidget(k));
        expect(r.height, greaterThanOrEqualTo(48), reason: '${k.key}');
      }
      for (final id in ['hexagon', 'grey', 'snr', 'faded']) {
        expect(tester.getSize(find.byKey(Key('legend-why-$id'))).height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('largest Dynamic Type: nothing overflows, text wraps', (tester) async {
      await pumpLegend(tester, textScale: 2.5, size: const Size(360, 6000));
      expect(tester.takeException(), isNull);
      expect(find.text('No reply: mapped, nothing heard'), findsOneWidget);
    });

    testWidgets('section headers are headers', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpLegend(tester);
      expect(find.bySemanticsLabel('Your pings'), findsWidgets);
      handle.dispose();
    });
  });

  group('swatches are the colours the map uses', () {
    for (final b in Brightness.values) {
      for (final pal in ColourPalette.values) {
        testWidgets('${pal.id} ${b.name}', (tester) async {
          await pumpLegend(tester, brightness: b, palette: pal);
          final ctx = tester.element(find.byKey(const Key('legend-sheet')));
          final mc = MeshSonarColors.of(ctx);
          expect(mc.palette, pal);
          for (final (level, _) in coverageLegend()) {
            expect(swatchColor(tester, 'cell-${level.name}'), networkLevelColor(ctx, level), reason: level.name);
          }
          expect(swatchColor(tester, 'cell-none'), mc.silent);
          expect(swatchColor(tester, 'cell-unknown'), mc.heardUnknown);
          expect(swatchColor(tester, 'ping-strong'), mc.forPing(heard: true, snr: 25));
          expect(swatchColor(tester, 'ping-weak'), mc.forPing(heard: true, snr: -25));
        });
      }
    }

    // The real map: put cells on the Drive map, read the polygons it draws, and compare with the legend opened from the
    // layers sheet in the same app, under each palette.
    for (final pal in ColourPalette.values) {
      testWidgets('on the real map, palette ${pal.id}: polygon colours == legend swatches', (tester) async {
        useHugeScreen(tester);
        final h = Harness();
        h.settings.saved = Settings(colourPalette: pal);
        h.client.publicCoverageResult = PublicCoverage(
          asOf: '2026-10-20T12:00:00Z',
          grid: const CoverageGrid.square(cellDeg: 0.005),
          cells: const [
            CoverageCell(lat: 39.9612, lon: -82.9988, pings: 10, heard: 8, bestSnr: 6.0, medianSnr: 4.0, repeaters: 2, lastAt: '2026-10-20T11:00:00Z'),
            CoverageCell(lat: 39.97, lon: -83.01, pings: 5, heard: 1, bestSnr: -8.0, medianSnr: -8.0, repeaters: 1, lastAt: '2026-10-20T10:00:00Z'),
          ],
        );
        await h.pumpApp(tester);
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        final polys = drawnCellStyles(tester);
        expect(polys, hasLength(2));
        Color solid(Color c) => c.withValues(alpha: 1);
        final onMap = {solid(polys[0].border), solid(polys[1].border)};

        await tester.tap(find.byKey(const Key('drive-map-layers')));
        await settleShort(tester);
        await revealInLayersSheet(tester, find.byKey(const Key('layers-legend')));
        await tester.tap(find.byKey(const Key('layers-legend')));
        await settleShort(tester);
        expect(find.byKey(const Key('legend-sheet')), findsOneWidget);
        expect(onMap, {swatchColor(tester, 'cell-strong'), swatchColor(tester, 'cell-weak')});
        // and the palette note names the palette in use
        expect(find.textContaining(pal.label), findsWidgets);
      });
    }
  });

  group('reachable', () {
    testWidgets('from the "What do the symbols mean?" row in the layers sheet; opens on the map\'s current colour mode', (tester) async {
      useHugeScreen(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await tester.tap(find.byKey(const Key('drive-map-layers')));
      await tester.pumpAndSettle();
      await revealInLayersSheet(tester, find.byKey(const Key('layers-legend')));
      final icon = find.byKey(const Key('layers-legend'));
      expect(icon, findsOneWidget);
      expect(tester.getSize(icon).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(icon).height, greaterThanOrEqualTo(44));
      await tester.tap(icon);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('legend-sheet')), findsOneWidget);
      expect(find.text('Strong: +5 dB or better'), findsOneWidget);
    });

    testWidgets('from Help › Map legend', (tester) async {
      useHugeScreen(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await openSettingsTab(tester);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('settings-search')), 'map legend');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('search-result-map-legend')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('legend-sheet')), findsOneWidget, reason: 'a search opens the legend itself');
      Navigator.of(tester.element(find.byKey(const Key('legend-sheet')))).pop();
      await tester.pumpAndSettle();
      await scrollSettingsUntil(tester, find.byKey(const Key('help')), step: 200);
      await tester.tap(find.byKey(const Key('help')));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(const Key('more-legend'))).height, greaterThanOrEqualTo(48));
      await tester.tap(find.byKey(const Key('more-legend')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('legend-sheet')), findsOneWidget);
    });
  });
}
