// One packet's paths as the shared model's items (core/path_model.dart; the website's route-view.tsx packetItems): its number is its place
// in the server's list, and each path knows who heard it. Pure Dart: no Flutter imports.
import '../path_model.dart';
import 'packet_models.dart';

/// One copy: who heard it, how strong, and by which path (null = the first one, as on the Live map).
typedef PacketCopy = ({String id, PacketObserver observer, String? pathId, double? snr});
typedef Place = ({double lat, double lon});

/// [observerPlace] = an observer's public place, [nodePlace] = a node's, for the sender and for hops the server sent no position of.
List<PathItem> packetPathItems(List<PacketPath> paths, List<PacketCopy> copies, {PacketNode? origin, Place? Function(String observerId)? observerPlace, Place? Function(String key)? nodePlace}) {
  final o = origin == null || origin.key.isEmpty ? null : nodePlace?.call(origin.key.toLowerCase());
  return [
    for (final (i, p) in paths.indexed)
      () {
        final heard = <String, PathHearer>{};
        for (final c in copies) {
          if (c.pathId != null ? c.pathId != p.id : !p.observationIds.contains(c.id)) continue;
          final at = observerPlace?.call(c.observer.id);
          heard.putIfAbsent(c.observer.id, () => PathHearer(name: c.observer.name, snr: c.snr, lat: at?.lat, lon: at?.lon));
        }
        return PathItem(
          n: i + 1,
          id: p.id,
          hops: [for (final (j, h) in p.hops.indexed) hopStop(h, j + 1, place: nodePlace)],
          from: o == null || p.direction == 'remaining' ? null : PathStop(n: 0, key: origin!.key.toLowerCase(), name: origin.label, lat: o.lat, lon: o.lon),
          ahead: p.direction == 'remaining',
          count: heard.isEmpty ? 1 : heard.length,
          heardBy: heard.values.toList(),
        );
      }(),
  ];
}

/// Hop [n] of a path. Only a repeater the server named has a key and a place; one that could be several repeaters is said by name.
PathStop hopStop(PacketHop h, int n, {Place? Function(String key)? place}) {
  final node = h.confidence == HopConfidence.unique || h.confidence == HopConfidence.likely ? h.node : null, key = node?.key.toLowerCase();
  final own = node == null ? null : h.position, at = own != null ? (lat: own.lat, lon: own.lon) : (key == null ? null : place?.call(key));
  return PathStop(n: n, key: key, name: node != null && node.name == null ? 'Unnamed repeater' : h.words, lat: at?.lat, lon: at?.lon, sure: h.confidence == HopConfidence.unique);
}
