// Shared rows for the repeater map tests.
import 'package:meshsonar/core/v1/packet_models.dart' show HopCandidate;
import 'package:meshsonar/core/v1/nodes_api.dart';
import 'package:meshsonar/ui/repeaters/neighbour_map.dart';

const kEaston = 'aa11aa11aa11aa11aa11aa11aa11aa11aa11aa11aa11aa11aa11aa11aa11aa11';

const _places = [
  ('Worthington Park Repeater', 40.0931, -83.0180, 9.5),
  ('Crossgate', 40.0402, -83.0711, 3.0),
  ('New Albany Water Tower', 40.0812, -82.8088, -2.25),
  ('Old Mill RPT', 39.9966, -83.1028, 4.75),
  ('Quarry Hill RPT', 40.0880, -82.9591, 8.0),
  ('Riverside RPT', 39.9612, -83.0041, -9.0),
  ('Gahanna High School North Tower', 40.0192, -82.8794, 6.0),
  ('Westerville Uptown', 40.1262, -82.9291, null),
  ('Clintonville', 40.0350, -83.0200, 1.0),
  ('Eastmoor', 39.9700, -82.9000, -4.0),
];

String keyOf(int i) => (i + 0x20).toRadixString(16) * 32;

List<RepeaterNeighbour> neighbours(int n, {int unplaced = 0}) => [
      for (final (i, p) in _places.take(n).indexed)
        RepeaterNeighbour(key: keyOf(i), name: p.$1, lat: p.$2, lon: p.$3, snrDb: p.$4, heardAgo: Duration(minutes: 7 * (i + 1)), packets: 30 * (i + 1) * (i + 1)),
      for (var i = 0; i < unplaced; i++) RepeaterNeighbour(key: keyOf(40 + i), name: 'No place $i', snrDb: 2),
    ];

PacketHop _own([HopConfidence c = HopConfidence.unique]) => PacketHop(index: 0, prefix: 'aa', confidence: c, node: const PacketNode(key: kEaston, name: 'Easton', role: 'repeater'));

/// Hop [i] of the places above; [placed] false = no position.
PacketHop hop(int i, {bool likely = false, bool placed = true}) => PacketHop(
      index: 0,
      prefix: keyOf(i).substring(0, 2),
      confidence: likely ? HopConfidence.likely : HopConfidence.unique,
      node: PacketNode(key: keyOf(i), name: _places[i].$1, role: 'repeater'),
      ownPosition: placed ? PacketPosition(_places[i].$2, _places[i].$3) : null,
    );

/// A hop that could be two repeaters.
const PacketHop either = PacketHop(index: 0, prefix: 'a7', confidence: HopConfidence.ambiguous, candidatesTotal: 2, candidates: [
  HopCandidate(node: PacketNode(key: 'a7b2', name: 'Ridge'), position: PacketPosition(39.9, -83.1)),
  HopCandidate(node: PacketNode(key: 'a70e', name: 'Scooter'), position: PacketPosition(40.2, -82.7)),
]);

List<NodePathRow> pathRows() => [
      NodePathRow(hops: [hop(4), _own(), hop(6)], count: 41, lastAt: DateTime.now().subtract(const Duration(hours: 3)), sampleHash: 'c4b0'),
      NodePathRow(hops: [hop(0), hop(4), _own()], count: 412, lastAt: DateTime.now().subtract(const Duration(minutes: 4)), sampleHash: 'a03a'),
      NodePathRow(hops: [hop(1), hop(8, likely: true), _own(), hop(2)], count: 133, lastAt: DateTime.now().subtract(const Duration(minutes: 40))),
      NodePathRow(hops: [hop(3), either, _own()], count: 12, lastAt: DateTime.now().subtract(const Duration(days: 2))),
      // Its short ID, but not certain to be this repeater: not one of its paths.
      NodePathRow(hops: [hop(5), _own(HopConfidence.ambiguous)], count: 900),
    ];
