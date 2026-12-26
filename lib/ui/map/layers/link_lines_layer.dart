// The lines drawn when a repeater or a coverage cell is tapped (lib/core/map_links.dart): one line per link in the coverage band
// colour of its best SNR (the person's palette and theme, CoverageBandColors, the same bands as the coverage cells), wider the more
// packets it carried and dashed in the neutral colour when no SNR is known, all from the definition's `symbols.snrLink` (the same
// rules as the Links by SNR layer and the website's Links layer).
// The strongest few are labelled with their SNR.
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

/// The coverage band of a link: its best SNR's band (over the SF7 floor, like the Links by SNR layer), or null when no SNR is known.
int? linkBand(LinkEnd e) => e.snr == null ? null : coverageBandOf(snrMean: e.snr, nOk: 1, nSnr: 1);

/// The map layers for [set]: lines, a ring on the start, and SNR labels. Empty when there is nothing to draw.
List<Widget> linkLineLayers(BuildContext context, LinkSet set, {required bool labels}) {
  if (set.ends.isEmpty) return const [];
  final t = Theme.of(context);
  final from = LatLng(set.lat, set.lon);
  final mc = MeshSonarColors.of(context);
  final lineColor = mc.linkLine;
  final def = ActiveMapDefinition.current;
  final bands = CoverageBandColors.of(mc.palette, t.brightness, definition: def);
  final st = SnrLinkStyle.of(def, dark: t.brightness == Brightness.dark);
  Color colorOf(LinkEnd e) {
    final b = linkBand(e);
    return (b == null ? st.noSnr : bands[b]).withValues(alpha: st.opacity);
  }
  // Weakest first so the strongest lines end up on top.
  final order = [...set.ends]..sort((a, b) => (a.snr ?? -99).compareTo(b.snr ?? -99));
  final labelled = <LinkEnd>[];
  if (labels) {
    final byPings = [...set.ends]..sort((a, b) => b.pings.compareTo(a.pings));
    for (final e in byPings) {
      if (linkSnrLabel(e.snr) != null) labelled.add(e);
    }
  }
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
    if (labelled.isNotEmpty) LinkLabels(set: set, ends: labelled, colorOf: colorOf),
  ];
}

/// The SNR at the middle of a line, for the lines with the most pings. A label that would lie on another one, or on the ring at the start,
/// is left out: on a repeater with hundreds of links they lay in a heap. Zooming in makes room for more.
class LinkLabels extends StatelessWidget {
  final LinkSet set;

  /// Most pings first.
  final List<LinkEnd> ends;
  final Color Function(LinkEnd) colorOf;
  const LinkLabels({super.key, required this.set, required this.ends, required this.colorOf});

  static const double _w = 74, _h = 20;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cam = MapCamera.of(context);
    final taken = [Rect.fromCircle(center: cam.latLngToScreenOffset(LatLng(set.lat, set.lon)), radius: 13)];
    final shown = <(LinkEnd, LatLng)>[];
    for (final e in ends) {
      if (shown.length >= maxLinkLabels) break;
      final mid = LatLng((set.lat + e.lat) / 2, (set.lon + e.lon) / 2);
      final box = Rect.fromCenter(center: cam.latLngToScreenOffset(mid), width: _w, height: _h + 2);
      if (taken.any(box.overlaps)) continue;
      taken.add(box);
      shown.add((e, mid));
    }
    return MarkerLayer(
      key: const Key('link-labels'),
      rotate: true,
      markers: [
        for (final (e, mid) in shown)
          Marker(
            point: mid,
            width: _w,
            height: _h,
            child: IgnorePointer(
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.colorScheme.surface.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colorOf(e), width: 1.2),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    child: Text(
                      linkSnrLabel(e.snr)!,
                      maxLines: 1,
                      style: t.textTheme.labelSmall?.copyWith(fontSize: 10.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
