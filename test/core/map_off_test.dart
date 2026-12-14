// Nodes off the map (site 0203): the wire shape parses on claims and node pages, and the words match the site's src/lib/map-off.ts.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/map_off.dart';
import 'package:meshsonar/core/node_claim.dart';
import 'package:meshsonar/core/v1/nodes_api.dart';

void main() {
  const key = 'e462a1098c76931806a656a829d5a6b7a0de5710ea0056298eea479179074ad0';

  test('OffMap parses removed and stale, and refuses anything else', () {
    final r = OffMap.tryParse({'reason': 'removed', 'by': 'owner', 'since': '2026-12-14T00:41:00Z', 'stale': true, 'note': ''})!;
    expect(r.removed, isTrue);
    expect(r.by, 'owner');
    expect(r.stale, isTrue);
    expect(r.note, isNull);
    final s = OffMap.tryParse({'reason': 'stale', 'days': 14, 'lastHeardAt': '2026-11-20T00:00:00Z'})!;
    expect(s.removed, isFalse);
    expect(s.days, 14);
    expect(OffMap.tryParse({'reason': 'gone'}), isNull);
    expect(OffMap.tryParse(null), isNull);
  });

  test('words match the site', () {
    expect(offMapReason(const OffMap(reason: 'removed', by: 'owner')), 'Removed from the maps by its owner.');
    expect(offMapReason(const OffMap(reason: 'removed', by: 'region_admin')), 'Removed from the maps by a region admin.');
    expect(offMapReason(const OffMap(reason: 'removed', by: 'super_admin')), 'Removed from the maps by a MeshSonar admin.');
    expect(offMapReason(const OffMap(reason: 'stale', days: 14)), 'No traffic or observation for 14 days.');
    expect(offMapLine(const OffMap(reason: 'stale', days: 14)),
        'Off the maps. No traffic or observation for 14 days. Its history, packets and paths stay on MeshSonar.');
  });

  test('a claim carries onMap and offMap; an older server sends neither', () {
    final c = NodeClaim.parse({'pubkey': key, 'nodeType': 'repeater', 'onMap': false, 'offMap': {'reason': 'removed', 'by': 'owner'}});
    expect(c.onMap, isFalse);
    expect(c.offMap!.by, 'owner');
    final old = NodeClaim.parse({'pubkey': key, 'nodeType': 'repeater'});
    expect(old.onMap, isNull);
    expect(old.offMap, isNull);
  });

  test('a node detail off the map carries the reason', () {
    final d = NodeDetail.fromJson({'key': key, 'role': 'repeater', 'position': null, 'positionReason': 'off_map', 'offMap': {'reason': 'stale', 'days': 14}});
    expect(d.positionReason, 'off_map');
    expect(d.offMap!.days, 14);
  });
}
