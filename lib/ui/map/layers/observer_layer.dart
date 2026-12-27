// The Observers map layer: the viewed region's observers whose owner made the position public (`region-observers`
// rows with lat/lon; the server leaves them null otherwise and rounds per `location_public`), drawn as the
// observer pin of the person's icon set: online = solid, offline = faded. A region has a
// handful of observers (cmh: 9, 3 with a position), so this stays one small widget per observer. Tap -> ObserverHit.
// Design: stream-1-maps.md 4.1 (z 45) and 4.6. Keys: 'map-observer-<key>' (+ '-online' / '-offline' state key).
// Contract section 8.4 (Nov 9 2026): online MeshSonar phones on the move (`kind: mobile`) are drawn too, at the centre of
// their latest ~2.4 km cell (never exact): the set's phone ('-mobile' state key), fading out over the 10
// minutes after they were last seen and gone after that. Same as the website's Observers layer (parity).
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../../core/region_overview_api.dart' show RegionObserver;
import '../look_marker.dart' show LookTapTarget;
import '../node_symbol.dart';
import 'map_layer.dart';

/// True when [o] carries a drawable public position (both set, finite, in range, not 0/0).
bool observerHasPosition(RegionObserver o) {
  final la = o.lat, lo = o.lon;
  if (la == null || lo == null || !la.isFinite || !lo.isFinite) return false;
  if (la.abs() > 90 || lo.abs() > 180) return false;
  return !(la == 0 && lo == 0);
}

/// How long a moving phone stays on the map after it was last seen (contract section 8.4).
const Duration kMobileObserverFade = Duration(minutes: 10);

/// 1 = just seen, falling to 0.2 at [kMobileObserverFade] (the website's fade); 0 = past it (not drawn). Fixed observers are
/// always 1.
double observerOpacity(RegionObserver o, DateTime now) {
  if (!o.mobile) return 1;
  final seen = o.lastSeen;
  if (seen == null) return o.online ? 1 : 0;
  final age = now.difference(seen);
  if (age.isNegative) return 1;
  if (age >= kMobileObserverFade) return 0;
  return 1 - 0.8 * (age.inSeconds / kMobileObserverFade.inSeconds);
}

/// The observers of [rows] that can be drawn.
List<RegionObserver> positionedObservers(List<RegionObserver> rows) => [for (final o in rows) if (observerHasPosition(o)) o];

class ObserverLayer extends StatelessWidget {
  final List<RegionObserver> observers;
  final String? regionName;
  final ValueChanged<MapHit>? onHit;

  /// The clock for the moving-phone fade (tests pass one).
  final DateTime Function()? now;
  /// The definition's two layers: `observers` (fixed stations) and `phones` (moving MeshSonar phones).
  final bool showFixed, showMobile;
  const ObserverLayer({super.key, required this.observers, this.regionName, this.onHit, this.now, this.showFixed = true, this.showMobile = true});

  @override
  Widget build(BuildContext context) {
    final at = (now ?? DateTime.now)().toUtc();
    Marker pin(RegionObserver o, {required String role, required String label, required Widget symbol}) => Marker(
      point: LatLng(o.lat!, o.lon!),
      width: LookTapTarget.box,
      height: LookTapTarget.box,
      // The whole pin answers: its head stands above the point.
      child: LookTapTarget(
        key: ValueKey('map-observer-${o.key}'),
        role: role,
        label: label,
        onTap: onHit == null ? null : () => onHit!(ObserverHit(o, regionName: regionName)),
        child: symbol,
      ),
    );
    return MarkerLayer(
      rotate: true,
      markers: [
        for (final o in observers)
          if (showMobile && observerHasPosition(o) && o.mobile && observerOpacity(o, at) > 0)
            // The set's phone (MAP slice 3), fading over the 10 minutes after it was last heard.
            pin(
              o,
              role: 'phone',
              label: 'MeshSonar phone on the move, listening',
              symbol: NodeSymbol(key: ValueKey('map-observer-${o.key}-mobile'), role: 'phone', opacity: observerOpacity(o, at)),
            ),
        for (final o in observers)
          if (showFixed && observerHasPosition(o) && !o.mobile)
            // The set's observer badge (MAP slice 3): heard recently = a solid ring, offline = faded with no ring, the same
            // freshness rule as every node.
            pin(
              o,
              role: 'observer',
              label: 'Observer, ${o.online ? 'online' : 'offline'}',
              symbol: NodeSymbol(key: ValueKey('map-observer-${o.key}-${o.online ? 'online' : 'offline'}'), role: 'observer', freshness: o.online ? 'fresh' : 'stale'),
            ),
      ],
    );
  }
}
