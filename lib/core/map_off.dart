// Nodes off the map (site drizzle 0203, docs/PLATFORM_CONTRACT.md "Nodes off the map"). The server withholds the position of a node that a
// person took off the maps (owner, region admin or MeshSonar admin) or that had no traffic or observation for the configured days, so every
// map in the app drops it with no app change. This file is the wire shape and the words, the same as the site's src/lib/map-off.ts:
// "Off the maps", "Remove from maps", "Put back on maps". Nothing is deleted: the node keeps its lists, page and history.

const offMapTitle = 'Off the maps';
const removeFromMapsLabel = 'Remove from maps';
const putBackOnMapsLabel = 'Put back on maps';

class OffMap {
  /// 'removed' (a person took it off) or 'stale' (no traffic for [days]).
  final String reason;

  /// removed: 'owner', 'region_admin' or 'super_admin'.
  final String? by;
  final int? days;

  /// Removed and also past the days: putting it back keeps it off until it is heard again.
  final bool stale;
  final String? note;
  const OffMap({required this.reason, this.by, this.days, this.stale = false, this.note});

  bool get removed => reason == 'removed';

  static OffMap? tryParse(Object? j) {
    if (j is! Map) return null;
    final r = j['reason'];
    if (r != 'removed' && r != 'stale') return null;
    final d = j['days'];
    return OffMap(
      reason: r as String,
      by: j['by'] is String ? j['by'] as String : null,
      days: d is num ? d.toInt() : null,
      stale: j['stale'] == true,
      note: j['note'] is String && (j['note'] as String).isNotEmpty ? j['note'] as String : null,
    );
  }
}

String offMapBy(String? by) => switch (by) {
      'owner' => 'its owner',
      'region_admin' => 'a region admin',
      'super_admin' => 'a MeshSonar admin',
      _ => 'a person',
    };

// The owner's say over their repeater (site 0306), the same words as the site's src/components/claim/manage-node.tsx.
const takeDownLabel = 'Take down';
const putBackLabel = 'Put back';
const takeDownText = 'Leaves maps, lists and search. History and paths stay. It returns when its advert is heard.';
const takenDownText = 'It returns when its advert is heard.';
const adminTookDownText = 'Only an admin can put it back.';

/// One sentence: why the node is not on the maps.
String offMapReason(OffMap o) => o.removed
    ? 'Removed from the maps by ${offMapBy(o.by)}.'
    : (o.days != null && o.days! > 0 ? 'No traffic or observation for ${o.days} days.' : 'No recent traffic or observation.');

/// The node screen line (same as the site's node page).
String offMapLine(OffMap? o) =>
    '$offMapTitle. ${o == null ? '' : '${offMapReason(o)} '}Its history, packets and paths stay on MeshSonar.';
