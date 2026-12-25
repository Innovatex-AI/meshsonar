// Land cover under the plan (site parity, meshsonar.com/plan "Land cover: trees, buildings, water"): the server's ESA WorldCover
// renderer, GET /api/cmh/landcover-tile?z=&x=&y= (z 9 to 14, 256 px PNG; trees green, built-up grey, water blue). The same map
// the server's link model reads for trees and buildings, so a person can see why a link lost dB to clutter. Hidden until asked
// for (Radio and trees sheet); the tiles go through the map's own tile provider (disk cache, request gate, circuit breaker).
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../map/basemap_layer.dart';
import '../map/coverage_map.dart';

/// Whether the land cover layer is shown on the Planner map. Not saved: it is a look, not part of the plan.
final ValueNotifier<bool> planLandcoverShown = ValueNotifier(false);

/// The attribution the site shows with the layer.
const String landcoverAttribution = 'Land cover: ESA WorldCover 2021';

/// The tile URL template on [serverUrl].
String landcoverTileUrl(String serverUrl) {
  final base = serverUrl.endsWith('/') ? serverUrl.substring(0, serverUrl.length - 1) : serverUrl;
  return '$base/api/cmh/landcover-tile?z={z}&x={x}&y={y}';
}

/// The legend rows, as on the site: colour and word.
const List<(Color, String)> landcoverLegend = [
  (Color(0xB32E7D32), 'Trees'),
  (Color(0xCC60646E), 'Buildings'),
  (Color(0x993478C8), 'Water'),
  (Color(0x66789646), 'Shrubs'),
];

/// The land cover tile layer, drawn when [planLandcoverShown] is on.
class PlanLandcoverLayer extends StatelessWidget {
  final String serverUrl;
  const PlanLandcoverLayer({super.key, required this.serverUrl});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: planLandcoverShown,
        builder: (context, on, _) => !on
            ? const SizedBox.shrink()
            : Opacity(
                opacity: 0.85,
                child: TileLayer(
                  key: const ValueKey('plan-landcover'),
                  urlTemplate: landcoverTileUrl(serverUrl),
                  userAgentPackageName: CoverageMap.userAgentPackageName,
                  tileDimension: 256,
                  minZoom: 9,
                  minNativeZoom: 9,
                  maxNativeZoom: 14,
                  tileProvider: BasemapLayer.sharedTiles,
                  tileDisplay: const TileDisplay.fadeIn(duration: Duration(milliseconds: 150)),
                ),
              ),
      );
}

/// The switch and legend for the Radio and trees sheet.
class PlanLandcoverControl extends StatelessWidget {
  const PlanLandcoverControl({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: planLandcoverShown,
      builder: (context, on, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile.adaptive(
            key: const Key('plan-landcover'),
            contentPadding: EdgeInsets.zero,
            value: on,
            activeTrackColor: Theme.of(context).colorScheme.primary,
            onChanged: (v) => planLandcoverShown.value = v,
            title: const Text('Show land cover on the map'),
            subtitle: const Text('Trees, buildings and water, as the estimate reads them. Zoom in to see it.'),
          ),
          if (on)
            Wrap(
              key: const Key('plan-landcover-legend'),
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final (c, w) in landcoverLegend)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 12, height: 12, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
                    const SizedBox(width: 4),
                    Text(w, style: t.textTheme.bodySmall),
                  ]),
                Text(landcoverAttribution, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ],
            ),
        ],
      ),
    );
  }
}
