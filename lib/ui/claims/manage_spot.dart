// The small map on the Manage sheet of a repeater or room of yours: where the repeater itself says it is, as the server shows it
// (the website's components/claim/manage-spot.tsx). Nothing is drawn while it loads, when the server has no position for it, or offline.
//
// Keys: 'manage-spot'.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/v1/nodes_api.dart' show NodeDetail, nodesApiFactory;
import '../map/look_marker.dart';
import '../map/map_preview.dart';
import '../map/still/path_map.dart' show stillMapTiles;
import '../my_repeaters/my_repeaters_common.dart' show hubUrlOf;
import '../repeaters/map_parts.dart' show MapNameLabel, MapNameLabels, mapPoint;
import '../theme.dart';

class ManageSpot extends StatefulWidget {
  final String pubkey, name, role;
  const ManageSpot({super.key, required this.pubkey, required this.name, this.role = 'repeater'});
  @override
  State<ManageSpot> createState() => _ManageSpotState();
}

class _ManageSpotState extends State<ManageSpot> {
  LatLng? _at;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    _load(hubUrlOf(context));
  }

  Future<void> _load(String base) async {
    final api = nodesApiFactory(base);
    try {
      final d = (await api.v1.get('nodes/${widget.pubkey.toLowerCase()}', NodeDetail.fromJson)).data;
      if (mounted) setState(() => _at = mapPoint(d.position?.lat, d.position?.lon));
    } catch (_) {
      // No map: the sheet works without it.
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final at = _at;
    if (at == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Gap.s),
      child: ClipRRect(
        key: const Key('manage-spot'),
        borderRadius: BorderRadius.circular(Corners.small),
        child: SizedBox(
          height: 180,
          child: MapPreview(
            center: at,
            zoom: 13,
            tiles: stillMapTiles(null),
            overlays: [
              MarkerLayer(markers: [Marker(point: at, width: 40, height: 40, child: Center(child: LookMarker(role: widget.role)))]),
              MapNameLabels(labels: [MapNameLabel(id: widget.pubkey, name: widget.name, point: at, priority: 0)]),
            ],
          ),
        ),
      ),
    );
  }
}
