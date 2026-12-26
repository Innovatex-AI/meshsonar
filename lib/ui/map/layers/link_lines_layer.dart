// The lines drawn when a repeater or a coverage cell is tapped (lib/core/map_links.dart): one line per link in the coverage band
// colour of its best SNR (the person's palette and theme, CoverageBandColors, the same bands as the coverage cells), wider the more
// packets it carried and dashed in the neutral colour when no SNR is known, all from the definition's `symbols.snrLink` (the same
// rules as the Links by SNR layer and the website's Links layer).
// The signals along them are placed by the names' layer (linkSignalTags).
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/map_links.dart';
import '../../../core/coverage_v2.dart' show coverageBandOf;
import '../../../core/m3_data.dart' show linkWidth;
import '../../theme.dart';
import '../active_map_definition.dart';
import '../coverage_bands.dart';
import 'm3_layers.dart' show SnrLinkStyle;
import 'repeater_name_labels.dart' show LinkTagInput;

/// The coverage band of a link: its best SNR's band (over the SF7 floor, like the Links by SNR layer), or null when no SNR is known.
int? linkBand(LinkEnd e) => e.snr == null ? null : coverageBandOf(snrMean: e.snr, nOk: 1, nSnr: 1);

/// The map layers for [set]: lines and a ring on the start. Empty when there is nothing to draw.
List<Widget> linkLineLayers(BuildContext context, LinkSet set) {
  if (set.ends.isEmpty) return const [];
  final t = Theme.of(context);
  final from = LatLng(set.lat, set.lon);
  final lineColor = MeshSonarColors.of(context).linkLine;
  final def = ActiveMapDefinition.current;
  final st = SnrLinkStyle.of(def, dark: t.brightness == Brightness.dark);
  final colorOf = _colorsOf(context);
  // Weakest first so the strongest lines end up on top.
  final order = [...set.ends]..sort((a, b) => (a.snr ?? -99).compareTo(b.snr ?? -99));
  return [
    PolylineLayer(
      key: const Key('link-lines'),
      polylines: [
        for (final e in order)
          Polyline(
            points: [from, LatLng(e.lat, e.lon)],
            strokeWidth: linkWidth(e.pings, def),
            color: colorOf(e),
            pattern: e.snr == null ? StrokePattern.dashed(segments: const [6, 5]) : const StrokePattern.solid(),
            borderStrokeWidth: 0.8,
            borderColor: st.casing.withValues(alpha: st.casingOpacity),
          ),
      ],
    ),
    CircleLayer(
      circles: [
        CircleMarker(point: from, radius: 9, color: Colors.transparent, borderColor: lineColor, borderStrokeWidth: 4),
        for (final e in set.ends)
          CircleMarker(
            point: LatLng(e.lat, e.lon),
            radius: 3.5,
            color: colorOf(e),
            borderColor: st.casing.withValues(alpha: st.casingOpacity),
            borderStrokeWidth: 1,
          ),
      ],
    ),
  ];
}

/// The signals written along the lines of [set], most packets first. RepeaterNameLabels places up to [maxLinkLabels] of them with
/// the names, so neither covers the other, a pin or a group's number. One without room is left out; zooming in makes room.
List<LinkTagInput> linkSignalTags(BuildContext context, LinkSet set) {
  final colorOf = _colorsOf(context);
  final byPings = [for (final e in set.ends) if (e.snr != null) e]..sort((a, b) => b.pings.compareTo(a.pings));
  return [
    for (final (i, e) in byPings.indexed)
      LinkTagInput(
        id: 'signal-${set.id}-${e.id}',
        a: LatLng(set.lat, set.lon),
        b: LatLng(e.lat, e.lon),
        text: linkSnrLabel(e.snr)!,
        color: colorOf(e),
        openRank: i,
      ),
  ];
}

/// The color of a link's line and of the edge of its label.
Color Function(LinkEnd) _colorsOf(BuildContext context) {
  final tone = Theme.of(context).brightness;
  final def = ActiveMapDefinition.current;
  final bands = CoverageBandColors.of(MeshSonarColors.of(context).palette, tone, definition: def);
  final st = SnrLinkStyle.of(def, dark: tone == Brightness.dark);
  return (e) {
    final b = linkBand(e);
    return (b == null ? st.noSnr : bands[b]).withValues(alpha: st.opacity);
  };
}
