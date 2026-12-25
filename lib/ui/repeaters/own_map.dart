// My repeaters on one map: each with its name, faded when it has not been heard lately. A tap opens its page. Nothing is drawn when none
// has a known position.
//
// Keys: 'own-map', 'own-map-full', 'own-pin-<key>'.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../map/look_marker.dart';
import '../map/map_preview.dart';
import '../map/still/path_map.dart' show stillMapTiles;
import '../nodes/node_ref.dart' show nameHidesPosition;
import 'map_parts.dart';

class OwnRepeater {
  final String key, name, role;
  final double? lat, lon;

  /// `fresh`, `recent` or `stale` ([LookMarker.freshness]).
  final String freshness;
  const OwnRepeater({required this.key, required this.name, this.role = 'repeater', this.lat, this.lon, this.freshness = 'fresh'});
  LatLng? get point => nameHidesPosition(name) ? null : mapPoint(lat, lon);
}

class OwnRepeatersMap extends StatelessWidget {
  final List<OwnRepeater> repeaters;
  final void Function(String key) onOpen;
  final bool? tiles;
  const OwnRepeatersMap({super.key, required this.repeaters, required this.onOpen, this.tiles});

  @override
  Widget build(BuildContext context) {
    final placed = [for (final r in repeaters) if (r.point != null) r];
    if (placed.isEmpty) return const SizedBox.shrink();
    return RepeaterMapFrame(
      key: const Key('own-map'),
      buttonKey: const Key('own-map-full'),
      map: _map(context, placed, MapPreviewInteraction.zoom),
      onFullScreen: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (context) => RepeaterMapScreen(title: 'My repeaters', map: _map(context, placed, MapPreviewInteraction.edit)),
      )),
    );
  }

  Widget _map(BuildContext context, List<OwnRepeater> placed, MapPreviewInteraction interaction) {
    final points = [for (final r in placed) r.point!];
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Map of my repeaters',
      child: MapPreview(
        key: ValueKey(points.map((p) => '${p.latitude},${p.longitude}').join(' ')),
        center: points.first,
        fit: repeaterMapFit(context, points),
        interaction: interaction,
        tiles: stillMapTiles(tiles),
        overlays: [
          MarkerLayer(markers: [
            for (final r in placed.reversed)
              Marker(
                point: r.point!,
                width: kMarkerTarget,
                height: kMarkerTarget,
                child: Semantics(
                  button: true,
                  label: '${r.name}, opens its page',
                  child: GestureDetector(
                    key: Key('own-pin-${r.key}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onOpen(r.key),
                    child: Center(child: LookMarker(role: r.role, freshness: r.freshness)),
                  ),
                ),
              ),
          ]),
          MapNameLabels(labels: [for (final (i, r) in placed.indexed) MapNameLabel(id: r.key, name: r.name, point: r.point!, priority: i)]),
        ],
      ),
    );
  }
}
