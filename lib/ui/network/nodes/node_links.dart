// The nodes one radio hop away from a node: the neighbors answer, then the links only the reach answer knows. The node page lists
// them, and the neighbor maps (ui/repeaters/network_maps.dart) draw them.
import 'package:flutter/widgets.dart';

import '../../../core/v1/nodes_api.dart';
import '../../../core/v1/packet_models.dart' show RegionRef;
import '../../map/still/still_nodes.dart' show StillNode, stillRepeatersOf;
import '../../nodes/node_ref.dart' show nameHidesPosition;
import '../../repeaters/neighbour_map.dart' show RepeaterNeighbour;
import 'node_ui.dart' show readableName;

/// One neighbor: what the map shows, and the rows the neighbors and reach answers have for it.
class NodeLink {
  final RepeaterNeighbour onMap;
  final NeighbourRow? row;
  final ReachLink? reach;
  const NodeLink(this.onMap, {this.row, this.reach});

  /// The bordering region it stands in; null in the page's own region.
  RegionRef? get region => row?.region ?? reach?.node.region;
}

List<NodeLink> nodeLinks(BuildContext context, NodePage page, {required String regionSlug}) {
  final roster = {for (final n in stillRepeatersOf(context, regionSlug: regionSlug) ?? const <StillNode>[]) n.key: n};
  final reach = {for (final l in page.reach?.links ?? const <ReachLink>[]) l.node.key: l};
  final now = DateTime.now();
  RepeaterNeighbour place(String? key, String name, {bool sure = true, PacketPosition? at, double? snr, DateTime? heard, int? packets}) {
    // A hidden position stays hidden, and a node that could be another one is not placed.
    final show = sure && !nameHidesPosition(name);
    final r = show && at == null ? roster[key] : null;
    return RepeaterNeighbour(
      key: key,
      name: name,
      lat: show ? at?.lat ?? r?.lat : null,
      lon: show ? at?.lon ?? r?.lon : null,
      snrDb: snr,
      heardAgo: heard == null ? null : now.difference(heard),
      packets: packets,
    );
  }

  // A count of 0: known from a repeater's report or a drive, not from packets.
  return [
    for (final n in page.neighbours ?? const <NeighbourRow>[])
      NodeLink(
        place(n.node?.key, readableName(n.node != null && n.node!.name == null ? n.node!.key : n.label), sure: n.node != null, at: n.position, snr: n.avgSnr, heard: n.lastAt, packets: n.count == 0 ? null : n.count),
        row: n,
        reach: reach.remove(n.node?.key),
      ),
    for (final l in reach.values) NodeLink(place(l.node.key, readableName(l.node.name ?? l.node.key)), reach: l),
  ];
}
