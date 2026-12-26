// The ONE path overlay for the small maps (MAP slice 5, app half; the website's components/map/path-layer.ts and path-key.tsx):
// a numbered, named route, drawn by paths_layer.dart like one path of a packet; a certain link is solid and a
// likely one dashed. A hop with no position is never drawn, the line stops
// there, and the caller lists the unplaced hops ([PathSpec.unplaced]) with the style's unplaced note ([PathKey]). Everything is
// read from the Map Definition's `symbols.path` ([MapPathStyle]); with none, callers keep what build 73 drew.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/map_path_style.dart';
import '../active_map_definition.dart';
import '../../../core/map_prefs.dart';
import '../../../core/path_model.dart';
import '../../repeaters/map_parts.dart' show MapNameLabel, MapNameLabels;
import '../look_marker.dart';
import '../node_symbol.dart';
import 'paths_layer.dart';

export '../../../core/map_path_style.dart' show MapPathStyle, PathCertainty;

/// The style of the definition every map draws from right now; null = it has no `symbols.path`.
MapPathStyle? activePathStyle() => MapPathStyle.of(ActiveMapDefinition.current);

/// One hop of a path. [n] is its place in the full path (1-based), the number the list beside the map shows; a hop with no
/// position keeps its number and is left out of the drawing.
class PathHop {
  final int n;
  final String name;
  final double? lat, lon;
  final PathCertainty certainty;
  const PathHop({required this.n, required this.name, this.lat, this.lon, this.certainty = PathCertainty.certain});
  bool get placed => lat != null && lon != null;
  LatLng? get point => placed ? LatLng(lat!, lon!) : null;
}

/// An observer that heard the packet (a public position only).
class PathObserverPoint {
  final double lat, lon;
  final String? name;
  const PathObserverPoint({required this.lat, required this.lon, this.name});
}

/// A path: its hops in order, and the observers that heard it.
class PathSpec {
  final List<PathHop> hops;
  final List<PathObserverPoint> observers;

  /// True = consecutive hops are joined by a line (a route); false = the hops are drawn on their own (a set of repeaters).
  final bool chain;

  /// True = the discs carry their number and the label is "N · Name"; false = no number, the label is the name.
  final bool numbered;
  const PathSpec({required this.hops, this.observers = const [], this.chain = true, this.numbered = true});

  /// Hops with a position, in order.
  List<PathHop> get placed => [for (final h in hops) if (h.placed) h];

  /// Hops with no position: listed beside the map, never drawn.
  List<PathHop> get unplaced => [for (final h in hops) if (!h.placed) h];

  /// Every point the map should frame.
  List<LatLng> get points => [for (final h in placed) h.point!, for (final o in observers) LatLng(o.lat, o.lon)];
}

/// A route is drawn as one path of a packet is ([PathsLayer]): each repeater once with all its numbers ("2, 10"), also when the route comes
/// back over it, and names that keep off each other. A set of repeaters ([PathSpec.chain] false) has no line: each is the person's
/// repeater symbol with its number, named the same way; observers get the observer symbol.
class PathLayer extends StatelessWidget {
  final PathSpec spec;
  final MapPathStyle style;
  const PathLayer({super.key, required this.spec, required this.style});

  /// Each hop's marker box (a 44 pt target; the symbol is drawn unclipped around its point).
  static const double hopBox = 44;

  /// [spec] as the one path of the shared model.
  static PathItem itemOf(PathSpec spec) => PathItem(
        n: 1,
        id: 'route',
        hops: [for (final h in spec.hops) PathStop(n: h.n, name: h.name, lat: h.lat, lon: h.lon, sure: h.certainty == PathCertainty.certain)],
        heardBy: [for (final o in spec.observers) PathHearer(name: o.name ?? '', lat: o.lat, lon: o.lon)],
      );

  @override
  Widget build(BuildContext context) {
    if (spec.chain) return PathsLayer(paths: PathsController([itemOf(spec)], spots: true), taps: false);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: MapPrefs.shared,
        builder: (context, _) => Stack(fit: StackFit.expand, children: [
          if (spec.observers.isNotEmpty)
            MarkerLayer(
              key: const Key('path-observers'),
              markers: [
                for (final o in spec.observers)
                  Marker(point: LatLng(o.lat, o.lon), width: hopBox, height: hopBox, child: Center(child: LookMarker(role: style.observerSymbol, dark: dark))),
              ],
            ),
          MarkerLayer(
            key: const Key('path-discs'),
            markers: [
              for (final h in spec.placed)
                Marker(
                  point: h.point!,
                  width: hopBox,
                  height: hopBox,
                  child: Center(child: LookMarker(key: Key('path-disc-${h.n}'), role: 'repeater', badge: spec.numbered ? h.n : null, dark: dark)),
                ),
            ],
          ),
          MapNameLabels(labels: [
            for (final h in spec.placed) MapNameLabel(id: '${h.n}', name: spec.numbered ? style.labelFor(h.n, h.name) : h.name, point: h.point!, priority: 1),
          ]),
        ]),
      ),
    );
  }
}

/// The legend line of a path map (the website's PathKey): the numbered hop, certain (solid) and likely (dashed) links, the
/// observer, and the rule for hops with no position. One widget for every page that shows a path.
class PathKey extends StatelessWidget {
  final MapPathStyle style;
  final bool observers;

  /// Hops with no position, of [total]; 0 = say the style's rule instead.
  final int unplaced, total;
  final bool? dark;
  const PathKey({super.key, required this.style, this.observers = false, this.unplaced = 0, this.total = 0, this.dark});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final isDark = dark ?? t.brightness == Brightness.dark;
    final ink = pathInk(0, dark: isDark), line = ink.fill;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    Widget item(Widget mark, String text) => Row(mainAxisSize: MainAxisSize.min, children: [mark, const SizedBox(width: 6), Flexible(child: Text(text, style: muted))]);
    Widget swatch(bool dashed) => SizedBox(
          width: 26,
          height: 8,
          child: CustomPaint(painter: _KeyLinePainter(line, dashed, style.widthPx, style.dash)),
        );
    return Semantics(
      container: true,
      label: 'Map key. Hops are numbered in order and named. A solid line is certain, a dashed line is likely. '
          '${unplaced > 0 ? '$unplaced of $total hops have no position: listed, not drawn.' : style.unplacedNote}',
      excludeSemantics: true,
      child: Wrap(
        key: const Key('path-key'),
        spacing: 14,
        runSpacing: 6,
        children: [
          item(
            HopBadge(1, radius: 9, dark: isDark, ink: ink, ring: true),
            'Repeaters, numbered in order',
          ),
          item(swatch(false), 'Certain: a solid line'),
          item(swatch(true), 'Likely: a dashed line'),
          if (observers) item(NodeSymbol(role: style.observerSymbol, size: 18, scaled: false, dark: isDark), style.observerLabel),
          Text(
            unplaced > 0 ? '$unplaced of $total hops have no position: listed, not drawn.' : style.unplacedNote,
            key: const Key('path-key-unplaced'),
            style: muted,
          ),
        ],
      ),
    );
  }
}

class _KeyLinePainter extends CustomPainter {
  final Color color;
  final bool dashed;
  final double width;
  final List<double> dash;
  _KeyLinePainter(this.color, this.dashed, this.width, this.dash);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = dashed ? StrokeCap.butt : StrokeCap.round;
    final y = size.height / 2;
    if (!dashed) {
      canvas.drawLine(Offset(width / 2, y), Offset(size.width - width / 2, y), p);
      return;
    }
    final on = dash.first * width / 2, off = dash.last * width / 2;
    for (var x = 0.0; x < size.width; x += on + off) {
      canvas.drawLine(Offset(x, y), Offset((x + on).clamp(0, size.width), y), p);
    }
  }

  @override
  bool shouldRepaint(_KeyLinePainter o) => o.color != color || o.dashed != dashed || o.width != width;
}
