// The app's colours and shapes are the platform's (meshcore-insights docs/design/tokens.json, copied to
// test/fixtures/design/tokens.json, v2): graphite neutrals, one orange accent for "act here", white or ink for a map
// selection, the status colours, 4 pt corners, no purple or teal outside the logo. Refresh the fixture when the site
// changes the tokens.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/theme.dart';

Color _hex(String h) => Color(int.parse('FF${h.substring(1)}', radix: 16));

void main() {
  final tokens = jsonDecode(File('test/fixtures/design/tokens.json').readAsStringSync()) as Map<String, dynamic>;

  for (final b in Brightness.values) {
    test('${b.name}: neutrals, ink, accent, selection and status come from the tokens', () {
      final k = (tokens[b.name] as Map).cast<String, String>();
      final t = meshSonarTheme(b);
      final cs = t.colorScheme;
      expect(t.scaffoldBackgroundColor, _hex(k['paper']!));
      expect(cs.surface, _hex(k['surface']!));
      expect(cs.onSurface, _hex(k['ink']!));
      expect(cs.onSurfaceVariant, _hex(k['slate']!));
      expect(cs.outlineVariant, _hex(k['hairline']!));
      expect(cs.primary, _hex(k['accent']!));
      expect(cs.onPrimary, _hex(k['on-accent']!));
      expect(cs.error, _hex(k['bad']!));
      if (b == Brightness.dark) expect(ColourLanguage.of(b).warning, _hex(k['warn']!)); // light: the same hue darkened to 5.3:1 for text
      expect(t.extension<MeshSonarColors>()!.beacon, _hex(k['ping']!), reason: 'the selection colour');
    });
  }

  test('shape: 4 pt cards and controls, no shadow on cards, app bars or the map button', () {
    expect((tokens['shape'] as Map)['radius-card'], Corners.card);
    expect((tokens['shape'] as Map)['radius-control'], Corners.button);
    final t = meshSonarTheme(Brightness.dark);
    expect(t.cardTheme.elevation, 0);
    expect(t.appBarTheme.elevation, 0);
    expect(t.floatingActionButtonTheme.elevation, 0);
  });

  test('no purple or teal in the UI palette (the logo keeps its own)', () {
    for (final b in Brightness.values) {
      final t = meshSonarTheme(b);
      final cs = t.colorScheme;
      final mc = t.extension<MeshSonarColors>()!;
      for (final c in [cs.primary, cs.secondary, cs.primaryContainer, cs.tertiary, cs.error, mc.beacon, ColourLanguage.of(b).warning, ...mc.heardStops]) {
        final h = HSVColor.fromColor(c);
        final colourful = h.saturation > 0.35 && h.value > 0.25;
        expect(colourful && h.hue >= 150 && h.hue <= 200, isFalse, reason: '$c on ${b.name} reads as teal');
        expect(colourful && h.hue >= 255 && h.hue <= 320, isFalse, reason: '$c on ${b.name} reads as purple');
      }
    }
  });
}

