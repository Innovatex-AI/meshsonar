// Shared parts of the repeater maps (neighbour_map.dart, paths_map.dart): which positions can be drawn, a 48 pt marker, name labels that
// are never cut or overlapping (the placement rules of map/layers/repeater_name_labels.dart), and the full-screen button.
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/map_definition_v2.dart';
import '../../core/map_look.dart';
import '../../core/map_prefs.dart';
import '../design/app_symbols.dart';
import '../map/active_map_definition.dart';
import '../map/layers/repeater_name_labels.dart' show LabelPainter, RectGrid, labelBoundsFor, rectInside;
import '../map/look_marker.dart';
import '../map/overlays/map_controls.dart' show MapControlButton;
import '../map/page_map_controls.dart' show MapControlsRoom;

/// The size of a marker's tap target.
const double kMarkerTarget = 48;

/// [lat], [lon] as a point, or null when it is not a real place (missing, out of range, or the 0, 0 of a radio never set).
LatLng? mapPoint(double? lat, double? lon) {
  if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) return null;
  if (lat.abs() > 90 || lon.abs() > 180 || (lat == 0 && lon == 0)) return null;
  return LatLng(lat, lon);
}

/// The height of a repeater map inside a page.
double repeaterMapHeight(BuildContext context) => MediaQuery.sizeOf(context).shortestSide >= 600 ? 420 : 320;

/// The camera over [points]: all of them in view with room for the names, or close by when there is one.
/// [full] = a map with the Layers and location buttons at its right edge.
CameraFit repeaterMapFit(BuildContext context, List<LatLng> points, {bool full = false}) => CameraFit.bounds(
      bounds: LatLngBounds.fromPoints(points),
      // Above: a pin is taller than its point, and the legend grows with the text size.
      padding: EdgeInsets.fromLTRB(36, 44 + 2.4 * MediaQuery.textScalerOf(context).scale(10), full ? 76 : 36, 48),
      maxZoom: 13,
    );

/// One name on the map.
class MapNameLabel {
  final String id, name;

  /// The second line (a distance), left out when there is no room for it.
  final String? detail;
  final LatLng point;

  /// Lower is placed first; a name with no room is left out until the map is zoomed in.
  final int priority;

  /// The radius of the dot it stands beside; null = the person's repeater symbol.
  final double? dot;
  const MapNameLabel({required this.id, required this.name, required this.point, this.detail, this.priority = 1, this.dot});
}

/// The names beside the markers. Put it in the overlays of a MapPreview. [legend] = the signal legend is at the top left;
/// [most] = how many names at once, when there can be hundreds of markers.
class MapNameLabels extends StatelessWidget {
  final List<MapNameLabel> labels;
  final bool legend;
  final int? most;

  /// Boxes on the map that no name may cover (path numbers, lines).
  final List<Rect> Function(MapCamera camera)? keepOff;
  const MapNameLabels({super.key, required this.labels, this.legend = false, this.most, this.keepOff});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: MapPrefs.shared, builder: (context, _) => _place(context));

  Widget _place(BuildContext context) {
    final cam = MapCamera.of(context);
    final def = ActiveMapDefinition.current;
    final look = MapPrefs.shared.look;
    LabelPainter.applyLook(def.mapLook, look, Theme.of(context).brightness == Brightness.dark);
    // Measured exactly as LookLabel draws it.
    final style = DefaultTextStyle.of(context).style.merge(LabelPainter.styleFor(def.labelSpec.sizeAt(cam.zoom) * MapPrefs.shared.labelScale));
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    final pill = look.labelStyle == 'pill';
    Size line(String s) {
      final tp = TextPainter(
        text: TextSpan(text: look.labelStyle == 'caps' ? s.toUpperCase() : s, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final size = Size(tp.width.ceilToDouble() + (pill ? 13 : 7), tp.height.ceilToDouble() + (pill ? 4 : 2));
      tp.dispose();
      return size;
    }

    // The whole symbol (a pin's head and tail, or a disc) keeps names off it.
    final (spec: _, :set, :k) = lookNow();
    final top = lookHeadOffset(set, 'repeater', k).dy - lookHeadRadius(set, 'repeater', k);
    final bottom = lookSymbolBelow(set, 'repeater', k);
    final size = cam.nonRotatedSize;
    final ts = MediaQuery.textScalerOf(context).scale(10) / 10;
    final centre = Offset(0, (top + bottom) / 2), radius = (bottom - top) / 2;
    final bounds = labelBoundsFor(size, EdgeInsets.zero);
    // The page's own full-screen button at the top right, or a full map's buttons at the bottom right.
    final grid = RectGrid()
      ..add(MapControlsRoom.of(context, size) ?? Rect.fromLTWH(size.width - 60, 0, 60, 60))
      ..add(Rect.fromLTWH(size.width - 60 - 110 * ts, size.height - 8 - 15 * ts, 60 + 110 * ts, 8 + 15 * ts));
    if (legend) grid.add(Rect.fromLTWH(0, 0, 70 + 85 * ts, 18 + 16 * ts));
    for (final r in keepOff?.call(cam) ?? const <Rect>[]) {
      grid.add(r);
    }
    final at = {for (final l in labels) l.id: cam.latLngToScreenOffset(l.point) + (l.dot == null ? centre : Offset.zero)};
    for (final l in labels) {
      grid.add(Rect.fromCircle(center: at[l.id]!, radius: l.dot ?? radius), 'symbol ${l.id}');
    }
    // Every name first, as many as fit; then a distance under each name that has room for one.
    final order = [...labels]..sort((a, b) => a.priority.compareTo(b.priority));
    final names = <MapNameLabel, Rect>{};
    for (final l in most == null ? order : order.take(most!)) {
      final s = line(l.name), p = at[l.id]!, r = (l.dot ?? radius) + 2;
      final d = r * 0.75;
      for (final o in [
        Offset(p.dx + r, p.dy - s.height / 2),
        Offset(p.dx - r - s.width, p.dy - s.height / 2),
        Offset(p.dx - s.width / 2, p.dy - r - s.height),
        Offset(p.dx - s.width / 2, p.dy + r),
        Offset(p.dx + d, p.dy + d),
        Offset(p.dx - d - s.width, p.dy + d),
        Offset(p.dx + d, p.dy - d - s.height),
        Offset(p.dx - d - s.width, p.dy - d - s.height),
        // Near an edge: under or over the symbol, moved in just enough to fit.
        for (final y in [p.dy + r, p.dy - r - s.height])
          if ((p.dx - s.width / 2).clamp(bounds.left, math.max(bounds.left, bounds.right - s.width)).toDouble() case final x when x < p.dx && x + s.width > p.dx) Offset(x, y),
        // Over a pin that has its number at the top.
        if (l.dot == null) Offset((p.dx - s.width / 2).clamp(bounds.left, math.max(bounds.left, bounds.right - s.width)).toDouble(), p.dy - r - s.height - 10),
      ]) {
        final box = o & s;
        // Its own symbol is round: a name at its corner touches the square around it, not the symbol.
        if (!rectInside(bounds, box) || grid.overlaps(box, skipOwner: 'symbol ${l.id}')) continue;
        grid.add(box, l.id);
        names[l] = box;
        break;
      }
    }
    final details = <MapNameLabel, Rect>{};
    for (final MapEntry(key: l, value: box) in names.entries) {
      if (l.detail == null) continue;
      final s = line(l.detail!), p = at[l.id]!;
      final x = box.left > p.dx ? box.left : (box.right < p.dx ? box.right - s.width : box.center.dx - s.width / 2);
      final under = Offset(x, box.bottom) & s;
      if (!rectInside(bounds, under) || grid.overlaps(under, skipOwner: l.id)) continue;
      grid.add(under, l.id);
      details[l] = under;
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Stack(children: [
          for (final MapEntry(key: l, value: box) in names.entries) Positioned.fromRect(key: Key('map-name-${l.id}'), rect: box, child: LookLabel(l.name)),
          for (final MapEntry(key: l, value: box) in details.entries) Positioned.fromRect(key: Key('map-detail-${l.id}'), rect: box, child: LookLabel(l.detail!)),
        ]),
      ),
    );
  }
}

/// A map in a page, with its full-screen button.
class RepeaterMapFrame extends StatelessWidget {
  final Widget map;
  final Key buttonKey;
  final VoidCallback onFullScreen;
  const RepeaterMapFrame({super.key, required this.map, required this.buttonKey, required this.onFullScreen});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          height: repeaterMapHeight(context),
          child: Stack(children: [
            Positioned.fill(child: map),
            Positioned(
              top: 6,
              right: 6,
              child: MapControlButton(
                key: buttonKey,
                icon: const AppSymbolIcon(AppSymbol('arrow.up.left.and.arrow.down.right', CupertinoIcons.fullscreen, Icons.fullscreen), scaleWithText: false),
                label: 'Full screen map',
                onPressed: onFullScreen,
              ),
            ),
          ]),
        ),
      );
}

/// The full-screen page of a repeater map; [note] is the one line under it.
class RepeaterMapScreen extends StatelessWidget {
  final String title;
  final Widget map;
  final Widget? note;
  const RepeaterMapScreen({super.key, required this.title, required this.map, this.note});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
        body: SafeArea(
          top: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: map),
            if (note != null) Padding(padding: const EdgeInsets.all(12), child: note),
          ]),
        ),
      );
}
