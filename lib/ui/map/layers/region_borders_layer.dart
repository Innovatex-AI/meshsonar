// The Region borders layer (Map Definition `borders`, group Context, default on; the website's region outline): the viewed
// region's boundary as a thin line with a faint fill, in the definition's border symbol (`symbols.border`: width, colour per
// theme, opacity, fill opacity). No tags and no names on the line (plan §2.4: pointer tags are gone for good).
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/region_lookup.dart' show RegionIndexEntry;
import '../active_map_definition.dart';
import 'repeater_name_labels.dart' show labelBoundsFor;

/// The outer rings of a GeoJSON Polygon / MultiPolygon as LatLng lists (holes are left out: a border is drawn, not a mask).
List<List<LatLng>> boundaryRings(Map<String, dynamic>? geo) {
  if (geo == null) return const [];
  List<LatLng> ring(Object? r) => [
    for (final p in (r as List? ?? const []))
      if (p is List && p.length >= 2 && p[0] is num && p[1] is num) LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()),
  ];
  final c = geo['coordinates'];
  if (c is! List) return const [];
  final List<List<LatLng>> rings = switch (geo['type']) {
    'Polygon' => [if (c.isNotEmpty) ring(c.first)],
    'MultiPolygon' => [for (final poly in c) if (poly is List && poly.isNotEmpty) ring(poly.first)],
    _ => <List<LatLng>>[],
  };
  return [for (final r in rings) if (r.length >= 3) r];
}

/// The rings of [r]'s boundary, else its bbox as a rectangle (the website does the same), else none.
List<List<LatLng>> regionBorderRings(RegionIndexEntry? r) {
  if (r == null) return const [];
  final rings = boundaryRings(r.boundary);
  if (rings.isNotEmpty) return rings;
  final b = r.bbox;
  if (b == null || b.length != 4) return const [];
  return [
    [LatLng(b[1], b[0]), LatLng(b[1], b[2]), LatLng(b[3], b[2]), LatLng(b[3], b[0])],
  ];
}

/// A region around the viewed one: its name and its border rings.
typedef NeighborBorder = ({String name, List<List<LatLng>> rings});

/// Where a neighbor's name of [size] goes: centered on [at], moved inside [bounds] when an edge would cut it. Null when its
/// spot is off the screen, or when it would then touch one of [taken]: a name is whole or not there.
Rect? neighborNameRect({required Offset at, required Size size, required Size screen, required Rect bounds, required Iterable<Rect> taken}) {
  if (!(Offset.zero & screen).contains(at) || size.width > bounds.width || size.height > bounds.height) return null;
  final r = Rect.fromLTWH(
    (at.dx - size.width / 2).clamp(bounds.left, bounds.right - size.width),
    (at.dy - size.height / 2).clamp(bounds.top, bounds.bottom - size.height),
    size.width,
    size.height,
  );
  return taken.any(r.overlaps) ? null : r;
}

/// True when [p] lies inside one of [rings] (screen points).
bool _insideAny(List<List<Offset>> rings, Offset p) {
  for (final r in rings) {
    var inside = false;
    for (var i = 0, j = r.length - 1; i < r.length; j = i++) {
      final a = r[i], b = r[j];
      if ((a.dy > p.dy) != (b.dy > p.dy) && p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) inside = !inside;
    }
    if (inside) return true;
  }
  return false;
}

/// How far from the middle of its region a name may stand to keep off the repeaters, and the steps it looks in.
const double _nameReach = 168, _nameStep = 12;

/// The offsets around a region's middle, nearest first.
final List<Offset> _nameOffsets = [
  for (var x = -_nameReach; x <= _nameReach; x += _nameStep)
    for (var y = -_nameReach; y <= _nameReach; y += _nameStep)
      if (x * x + y * y <= _nameReach * _nameReach) Offset(x, y),
]..sort((a, b) => a.distanceSquared.compareTo(b.distanceSquared));

/// The spot nearest the middle [at] of a region ([rings] on the screen) where a name of [size] touches none of [groups] and, if
/// there is one, none of [singles]. Null when every spot inside the region is on a group. It depends on the map alone, not on the
/// cards over it, so a name does not jump about while the map is moved.
Offset? clearNameSpot({required Offset at, required Size size, required List<List<Offset>> rings, required List<Rect> groups, required List<Rect> singles}) {
  final reach = Rect.fromCenter(center: at, width: size.width + 2 * _nameReach, height: size.height + 2 * _nameReach);
  final near = [for (final g in groups) if (g.overlaps(reach)) g], nearSingles = [for (final g in singles) if (g.overlaps(reach)) g];
  Offset? second;
  for (final o in _nameOffsets) {
    final p = at + o, r = Rect.fromCenter(center: p, width: size.width, height: size.height);
    if (near.any(r.overlaps) || (o != Offset.zero && !_insideAny(rings, p))) continue;
    if (!nearSingles.any(r.overlaps)) return p;
    second ??= p;
  }
  return second;
}

/// The neighbors' names, each in the middle of its own outline, or the nearest place there that is clear of the repeaters.
class NeighborNamesLayer extends StatelessWidget {
  final List<NeighborBorder> neighbors;

  /// What stands over the map's edges (the chips above, the panel below), and the boxes on it no name may touch.
  final EdgeInsets inset;
  final List<Rect> Function(Size size)? avoid;

  /// The numbered groups and the single repeaters on the screen, which a name keeps off.
  final ({List<Rect> groups, List<Rect> singles}) Function(MapCamera camera)? repeaters;

  /// Told where the names stand after each layout, so that the repeaters' own names keep off them.
  final ValueChanged<List<Rect>>? onPlaced;
  const NeighborNamesLayer({super.key, required this.neighbors, this.inset = EdgeInsets.zero, this.avoid, this.repeaters, this.onPlaced});

  static const _pad = EdgeInsets.symmetric(horizontal: 8, vertical: 3);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), camera = MapCamera.of(context), size = camera.size;
    final style = t.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600);
    final bounds = labelBoundsFor(size, inset), taken = <Rect>[...?avoid?.call(size)];
    final placed = <(String, Rect)>[];
    final marks = repeaters?.call(camera) ?? (groups: const <Rect>[], singles: const <Rect>[]);
    for (final n in neighbors) {
      if (n.rings.isEmpty) continue;
      final all = LatLngBounds.fromPoints([for (final r in n.rings) ...r]);
      final at = camera.latLngToScreenOffset(all.center);
      if (!(Offset.zero & size).contains(at)) continue;
      final text = TextPainter(
        text: TextSpan(text: n.name, style: DefaultTextStyle.of(context).style.merge(style)),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final box = Size(text.width.ceilToDouble() + _pad.horizontal + 2, text.height.ceilToDouble() + _pad.vertical + 2);
      text.dispose();
      // Zoomed out to a continent a region is a speck: its name would cover the regions around it and name none of them.
      final area = Rect.fromPoints(camera.latLngToScreenOffset(LatLng(all.north, all.west)), camera.latLngToScreenOffset(LatLng(all.south, all.east)));
      if (area.longestSide < box.width * 0.75) continue;
      final spot = marks.groups.isEmpty && marks.singles.isEmpty
          ? at
          : clearNameSpot(
              at: at,
              size: box,
              rings: [for (final r in n.rings) [for (final p in r) camera.latLngToScreenOffset(p)]],
              groups: marks.groups,
              singles: marks.singles,
            );
      if (spot == null) continue;
      final r = neighborNameRect(at: spot, size: box, screen: size, bounds: bounds, taken: taken);
      if (r == null || marks.groups.any(r.overlaps)) continue; // moved in from an edge, onto a group
      taken.add(r.inflate(2));
      placed.add((n.name, r));
    }
    onPlaced?.call([for (final (_, r) in placed) r]);
    return IgnorePointer(
      child: Stack(
        children: [
          for (final (name, r) in placed)
            Positioned.fromRect(
              rect: r,
              child: DecoratedBox(
                decoration: BoxDecoration(color: t.colorScheme.surface.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(4), border: Border.all(color: t.colorScheme.outlineVariant)),
                child: Center(child: Text(name, maxLines: 1, softWrap: false, overflow: TextOverflow.visible, style: style)),
              ),
            ),
        ],
      ),
    );
  }
}

class RegionBordersLayer extends StatelessWidget {
  final List<List<LatLng>> rings;
  const RegionBordersLayer({super.key, required this.rings});

  @override
  Widget build(BuildContext context) {
    final d = ActiveMapDefinition.current;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final sym = d.symbol('border');
    final colour = Color(d.symbolColour('border', 'x', dark: dark));
    final width = (sym['widthPx'] as num?)?.toDouble() ?? 1.4;
    final opacity = (sym['opacity'] as num?)?.toDouble() ?? 0.75;
    final fill = (sym['fillOpacity'] as num?)?.toDouble() ?? 0.04;
    return IgnorePointer(
      child: PolygonLayer(
        polygons: [
          for (final r in rings)
            Polygon(points: r, color: colour.withValues(alpha: fill), borderColor: colour.withValues(alpha: opacity), borderStrokeWidth: width),
        ],
      ),
    );
  }
}
