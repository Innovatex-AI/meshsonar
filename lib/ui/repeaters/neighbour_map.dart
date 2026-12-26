// The map of the repeaters one hop away from a repeater: a line to each one, in the coverage band colour of its signal (the rules of
// map/layers/link_lines_layer.dart), with its name and distance. A tap says how good the link is. Nothing is drawn when no neighbor has a
// known position. The list beside it is the caller's.
//
// Keys: 'neighbour-map', 'neighbour-map-full', 'neighbour-map-screen', 'neighbour-pin-<n>' (n = place in the list), 'neighbour-map-self',
// 'neighbour-map-unplaced', 'neighbour-sheet', 'neighbour-open'.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/coverage_v2.dart' show coverageBandOf, kDefaultCoverageBands;
import '../../core/map_links.dart';
import '../../core/time_format.dart' show relativeDuration;
import '../../core/units.dart' show Units;
import '../app.dart' show AppScope;
import '../design/app_surfaces.dart';
import '../map/layers/link_lines_layer.dart' show linkLineLayers;
import '../map/look_marker.dart';
import '../map/map_preview.dart';
import '../map/still/path_map.dart' show stillMapTiles;
import '../network/nodes/node_ui.dart' show KvRow;
import '../network/packets/packet_ui.dart' show avgSnrText;
import '../nodes/node_ref.dart' show nameHidesPosition;
import '../region/region_common.dart' show groupInt;
import '../theme.dart';
import 'map_parts.dart';

/// One neighbor, from the network or from the radio. Leave [lat] and [lon] null when its owner hides the position.
class RepeaterNeighbour {
  final String? key;
  final String name;
  final double? lat, lon, snrDb;
  final Duration? heardAgo;
  final int? packets;
  const RepeaterNeighbour({this.key, required this.name, this.lat, this.lon, this.snrDb, this.heardAgo, this.packets});

  /// Where it is drawn; null = not known, or its owner hides it.
  LatLng? get point => nameHidesPosition(name) ? null : mapPoint(lat, lon);
}

/// The signal in words: "Good · 4.8 dB".
String neighbourSignalText(double snrDb) =>
    '${kDefaultCoverageBands[coverageBandOf(snrMean: snrDb, nOk: 1, nSnr: 1)].label} · ${avgSnrText(snrDb)}';

class NeighbourMap extends StatelessWidget {
  /// This repeater's name and position; with no position the neighbors are drawn without lines.
  final String? name;
  final double? lat, lon;
  final List<RepeaterNeighbour> neighbours;

  /// Draw map tiles; null = as the other small maps (off under `flutter test`).
  final bool? tiles;

  /// Opens a neighbor's page; the button is shown only for a neighbor with a key.
  final void Function(RepeaterNeighbour)? onOpen;

  /// The map alone, as large as the space it is given, with the signal beside each name; else a map in a page with its full-screen button.
  final bool fill;
  const NeighbourMap({super.key, this.name, this.lat, this.lon, required this.neighbours, this.tiles, this.onOpen, this.fill = false});

  @override
  Widget build(BuildContext context) {
    final unplaced = neighbours.where((n) => n.point == null).length;
    if (unplaced == neighbours.length) return const SizedBox.shrink();
    final note = unplaced == 0 ? null : _note(context, unplaced);
    if (fill) {
      return Column(key: const Key('neighbour-map'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: _map(context, MapPreviewInteraction.edit)),
        if (note != null) Padding(padding: const EdgeInsets.all(Gap.s), child: note),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      RepeaterMapFrame(
        key: const Key('neighbour-map'),
        buttonKey: const Key('neighbour-map-full'),
        map: _map(context, MapPreviewInteraction.zoom),
        onFullScreen: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (context) => RepeaterMapScreen(
            key: const Key('neighbour-map-screen'),
            title: 'Neighbors',
            map: _map(context, MapPreviewInteraction.edit),
            note: note,
          ),
        )),
      ),
      if (note != null) Padding(padding: const EdgeInsets.only(top: Gap.xs), child: note),
    ]);
  }

  Widget _note(BuildContext context, int n) => Builder(
        builder: (context) => Text(
          '$n more ${n == 1 ? 'has' : 'have'} no known position',
          key: const Key('neighbour-map-unplaced'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );

  LatLng? get _self => nameHidesPosition(name) ? null : mapPoint(lat, lon);

  String? _distance(RepeaterNeighbour n, Units units) {
    final a = _self, b = n.point;
    return a == null || b == null ? null : units.distance(const Distance(calculator: Haversine()).distance(a, b));
  }

  Widget _map(BuildContext context, MapPreviewInteraction interaction) {
    final self = _self;
    final placed = [
      for (final (i, n) in neighbours.indexed)
        if (n.point != null) (i, n),
    ];
    final points = [?self, for (final (_, n) in placed) n.point!];
    final units = AppScope.unitsOf(context);
    final accent = Theme.of(context).colorScheme.primary;
    final signal = self != null && placed.any((e) => e.$2.snrDb != null);
    // The strongest get their names first.
    final bySignal = [...placed]..sort((a, b) => (b.$2.snrDb ?? -99).compareTo(a.$2.snrDb ?? -99));
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Map of the neighbors${name == null ? '' : ' of $name'}',
      child: MapPreview(
        // A new list of places is framed again (a radio reads its neighbors page by page).
        key: ValueKey(points.map((p) => '${p.latitude},${p.longitude}').join(' ')),
        center: points.first,
        fit: repeaterMapFit(context, points),
        interaction: interaction,
        tiles: stillMapTiles(tiles),
        overlays: [
          if (self != null)
            ...linkLineLayers(
              context,
              LinkSet(id: 'neighbours', title: '', lat: self.latitude, lon: self.longitude, ends: [
                for (final (i, n) in placed) LinkEnd(lat: n.lat!, lon: n.lon!, id: '$i', snr: n.snrDb, pings: n.packets ?? 20),
              ]),
              labels: false,
            ).take(1), // the lines; the ends are the pins below
          MarkerLayer(markers: [
            // The strongest on top, where two share a place.
            for (final (i, n) in bySignal.reversed)
              Marker(
                point: n.point!,
                width: kMarkerTarget,
                height: kMarkerTarget,
                child: Semantics(
                  button: true,
                  label: [
                    n.name,
                    if (n.snrDb != null) 'signal ${neighbourSignalText(n.snrDb!).replaceAll(' · ', ', ')}',
                    if (_distance(n, units) case final d?) '$d away',
                    if (n.heardAgo != null) 'heard ${relativeDuration(n.heardAgo!)}',
                  ].join(', '),
                  child: GestureDetector(
                    key: Key('neighbour-pin-$i'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _show(context, n, _distance(n, units)),
                    child: Center(child: LookMarker(role: 'repeater', freshness: _freshness(n.heardAgo))),
                  ),
                ),
              ),
            if (self != null)
              Marker(
                key: const Key('neighbour-map-self'),
                point: self,
                width: kMarkerTarget,
                height: kMarkerTarget,
                child: IgnorePointer(
                  child: Semantics(label: name ?? 'This repeater', child: Center(child: LookMarker(role: 'repeater', ring: accent))),
                ),
              ),
          ]),
          MapNameLabels(legend: signal, labels: [
            if (self != null) MapNameLabel(id: 'self', name: name ?? 'This repeater', point: self, priority: 0),
            for (final (rank, (i, n)) in bySignal.indexed) MapNameLabel(id: '$i', name: n.name, detail: fill && n.snrDb != null ? '${n.snrDb} dB' : _distance(n, units), point: n.point!, priority: rank + 1),
          ]),
          // Smaller rather than under the full-screen button when the text is large.
          if (signal)
            const Align(
              alignment: Alignment.topLeft,
              child: Padding(padding: EdgeInsets.only(right: 60), child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.topLeft, child: MiniMapLegend())),
            ),
        ],
      ),
    );
  }

  static String _freshness(Duration? ago) => ago == null || ago <= const Duration(days: 1) ? 'fresh' : (ago <= const Duration(days: 7) ? 'recent' : 'stale');

  void _show(BuildContext context, RepeaterNeighbour n, String? distance) {
    final canOpen = onOpen != null && n.key != null;
    showAppSheet<void>(
      context,
      detents: const [0.42, 0.92],
      builder: (sheet, controller) => AppSheetScaffold(
        key: const Key('neighbour-sheet'),
        controller: controller,
        title: n.name,
        primaryAction: canOpen
            ? FilledButton(
                key: const Key('neighbour-open'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () {
                  Navigator.of(sheet).pop();
                  onOpen!(n);
                },
                child: const Text('Open its page'),
              )
            : null,
        children: [
          KvRow('Signal', n.snrDb == null ? 'Not known' : neighbourSignalText(n.snrDb!)),
          if (distance != null) KvRow('Distance', distance),
          if (n.heardAgo != null) KvRow('Heard', relativeDuration(n.heardAgo!)),
          if (n.packets != null) KvRow('Packets', groupInt(n.packets!)),
        ],
      ),
    );
  }
}
