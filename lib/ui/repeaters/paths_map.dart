// The paths packets took through a repeater (`GET /v1/nodes/{key}/paths`): a map with every path, the wider the line the more packets, and
// under it the list. A tap on a path shows only that one; a second tap shows all. A hop with no known position, or one that could be
// several repeaters, is never drawn: the line stops there (map/still/path_layer.dart has the same rule), and a likely hop is dashed.
//
// Keys: 'paths-title', 'paths-map', 'paths-map-full', 'paths-map-screen', 'paths-map-solid', 'paths-map-dashed', 'path-row-<n>',
// 'paths-show-all', 'paths-packet', 'paths-gaps', 'paths-listed'.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/hop_words.dart';
import '../../core/m3_data.dart' show linkWidth;
import '../../core/time_format.dart' show relativeTime;
import '../../core/v1/nodes_api.dart';
import '../design/adaptive_tiles.dart';
import '../map/active_map_definition.dart';
import '../map/look_marker.dart';
import '../map/map_preview.dart';
import '../map/still/path_map.dart' show stillMapTiles;
import '../map/still/path_layer.dart' show activePathStyle;
import '../network/nodes/node_ui.dart' show NodeMoreList;
import '../nodes/node_ref.dart' show nameHidesPosition;
import '../region/region_common.dart' show groupInt;
import '../theme.dart';
import 'map_parts.dart';

bool _named(PacketHop h) => h.node != null && (h.confidence == HopConfidence.unique || h.confidence == HopConfidence.likely);

List<NodePathRow> _through(List<NodePathRow> rows, String nodeKey) {
  final key = nodeKey.toLowerCase();
  return [for (final r in rows) if (r.hops.any((h) => _named(h) && h.node!.key == key)) r];
}

/// The same repeaters in the same order. The server counts a path once per ID size (df01 and df0136), which reads as the same row twice.
String _same(NodePathRow r) =>
    [r.from ?? '', r.to ?? '', for (final h in r.hops) _named(h) ? '${h.node!.key} ${h.confidence.name}' : h.prefix].join('>');

/// The paths of [rows] that really go through [nodeKey], each once, busiest first. A path whose hop could be another repeater with the
/// same short ID is left out.
List<NodePathRow> pathsThrough(List<NodePathRow> rows, String nodeKey) {
  final out = <String, NodePathRow>{};
  for (final r in _through(rows, nodeKey)) {
    out.update(_same(r), (a) {
      final newest = a.lastAt == null || (r.lastAt != null && r.lastAt!.isAfter(a.lastAt!)) ? r : a;
      return NodePathRow(hops: a.hops, count: a.count + r.count, lastAt: newest.lastAt, sampleHash: newest.sampleHash ?? a.sampleHash, from: a.from, to: a.to);
    }, ifAbsent: () => r);
  }
  return out.values.toList()..sort((a, b) => b.count.compareTo(a.count));
}

/// How many paths go through [nodeKey]: the server's count without the ones joined here, else the ones in [rows].
int pathsThroughCount(List<NodePathRow> rows, String nodeKey, {int? matchedPaths}) {
  final n = pathsThrough(rows, nodeKey).length;
  final all = (matchedPaths ?? 0) - (_through(rows, nodeKey).length - n);
  return all > n ? all : n;
}

/// A hop's name, never its ID.
String _hopName(PacketHop h) => _named(h)
    ? hopWords(name: h.node!.name ?? 'Unnamed repeater', sure: h.confidence == HopConfidence.unique)
    : hopWords(candidates: [for (final c in h.candidates) ?c.node.name], total: h.candidatesTotal == 0 ? null : h.candidatesTotal);

class _Stop {
  final String key, name;
  final LatLng point;
  final bool sure;
  const _Stop(this.key, this.name, this.point, this.sure);
}

class _Link {
  final LatLng a, b;
  int packets = 0;
  bool sure = false;
  _Link(this.a, this.b);
}

class PathsThroughSection extends StatefulWidget {
  /// This repeater. Leave [lat] and [lon] null and set [positionHidden] when its owner hides the position.
  final String nodeKey, name;
  final double? lat, lon;
  final bool positionHidden;
  final List<NodePathRow> rows;

  /// How many paths the server matched to this repeater ([NodePage.matchedPaths]); null = count [rows].
  final int? matchedPaths;

  /// False when the page around it already has the title.
  final bool showTitle;
  final bool? tiles;

  /// Opens a sample packet of the path that is shown alone; null = no button.
  final void Function(NodePathRow)? onOpenPacket;
  const PathsThroughSection({
    super.key,
    required this.nodeKey,
    required this.name,
    this.lat,
    this.lon,
    this.positionHidden = false,
    required this.rows,
    this.matchedPaths,
    this.showTitle = true,
    this.tiles,
    this.onOpenPacket,
  });

  @override
  State<PathsThroughSection> createState() => _PathsThroughSectionState();
}

class _PathsThroughSectionState extends State<PathsThroughSection> {
  final MapController _map = MapController();
  late List<NodePathRow> _rows = pathsThrough(widget.rows, widget.nodeKey);
  String? _picked;

  static String _id(NodePathRow r) => [for (final h in r.hops) '${h.prefix}:${h.node?.key}'].join('>') + (r.from ?? '') + (r.to ?? '');

  @override
  void didUpdateWidget(PathsThroughSection old) {
    super.didUpdateWidget(old);
    if (identical(old.rows, widget.rows) && old.nodeKey == widget.nodeKey) return;
    _rows = pathsThrough(widget.rows, widget.nodeKey);
    if (!_rows.any((r) => _id(r) == _picked)) _picked = null;
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  NodePathRow? get _one => _picked == null ? null : _rows.where((r) => _id(r) == _picked).firstOrNull;
  List<NodePathRow> get _shown => _one == null ? _rows : [_one!];

  /// The hops of [r] in order; null = a hop that is not drawn.
  List<_Stop?> _stops(NodePathRow r) => [
        for (final h in r.hops)
          () {
            if (!_named(h) || nameHidesPosition(h.node!.name)) return null;
            final own = h.node!.key == widget.nodeKey.toLowerCase();
            if (own && widget.positionHidden) return null;
            final p = (own ? mapPoint(widget.lat, widget.lon) : null) ?? mapPoint(h.position?.lat, h.position?.lon);
            return p == null ? null : _Stop(h.node!.key, h.node!.name ?? 'Unnamed repeater', p, h.confidence == HopConfidence.unique);
          }(),
      ];

  List<LatLng> _points(List<NodePathRow> rows) => {for (final r in rows) for (final s in _stops(r)) ?s?.point}.toList();

  void _pick(NodePathRow? r) {
    setState(() => _picked = r == null || _picked == _id(r) ? null : _id(r));
    if (_points(_rows).length < 2) return;
    final pts = _points(_shown);
    _map.fitCamera(repeaterMapFit(context, pts.length < 2 ? _points(_rows) : pts));
  }

  @override
  Widget build(BuildContext context) {
    if (_rows.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final total = pathsThroughCount(widget.rows, widget.nodeKey, matchedPaths: widget.matchedPaths);
    final one = _one;
    final drawn = _points(_rows).length > 1;
    final gaps = _shown.any((r) => _stops(r).contains(null));
    final dashed = _links(_shown).any((l) => !l.sure);
    Widget button(String key, String label, VoidCallback onTap) => TextButton(
          key: Key(key),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: onTap,
          child: Text(label),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (widget.showTitle)
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.s),
          child: Semantics(header: true, child: Text('Paths through (${groupInt(total)})', key: const Key('paths-title'), style: t.textTheme.titleMedium)),
        ),
      if (drawn) ...[
        RepeaterMapFrame(
          key: const Key('paths-map'),
          buttonKey: const Key('paths-map-full'),
          map: _drawing(context, _shown, MapPreviewInteraction.zoom, _map),
          onFullScreen: () {
            final rows = _shown;
            Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (context) => RepeaterMapScreen(
                key: const Key('paths-map-screen'),
                title: rows.length == 1 ? 'Path' : 'Paths through',
                map: _drawing(context, rows, MapPreviewInteraction.edit, null),
              ),
            ));
          },
        ),
        const SizedBox(height: Gap.xs),
        Text(
          [
            if (one == null && _rows.length > 1) 'Thicker lines, more packets.',
            if (dashed) 'Dashed lines are likely.',
            if (one == null && _rows.length > 1) 'Tap a path to see only that one.',
          ].join(' '),
          style: muted,
        ),
      ],
      if (drawn && gaps) Text('Lines stop where a position is not known.', key: const Key('paths-gaps'), style: muted),
      if (one != null)
        Wrap(spacing: Gap.s, children: [
          button('paths-show-all', 'Show all paths', () => _pick(null)),
          if (widget.onOpenPacket != null && one.sampleHash != null) button('paths-packet', 'Open a packet', () => widget.onOpenPacket!(one)),
        ]),
      NodeMoreList(id: 'paths', children: [for (final (i, r) in _rows.indexed) _row(context, i, r)]),
      if (total > _rows.length) Text('${groupInt(_rows.length)} of ${groupInt(total)} paths listed.', key: const Key('paths-listed'), style: muted),
    ]);
  }

  Widget _row(BuildContext context, int i, NodePathRow r) {
    final cs = Theme.of(context).colorScheme;
    final own = widget.nodeKey.toLowerCase();
    final names = [
      if (r.from != null && (r.hops.isEmpty || _hopName(r.hops.first) != r.from)) (r.from!, false),
      for (final h in r.hops) (_hopName(h), _named(h) && h.node!.key == own),
      if (r.to != null && (r.hops.isEmpty || _hopName(r.hops.last) != r.to)) (r.to!, false),
    ];
    final on = _picked == _id(r);
    return AppListTile(
      key: Key('path-row-$i'),
      contentPadding: const EdgeInsets.symmetric(horizontal: Gap.s),
      minTileHeight: 48,
      selected: on,
      selectedColor: cs.onSurface,
      selectedTileColor: cs.primary.withValues(alpha: 0.14),
      title: Text.rich(TextSpan(children: [
        for (final (j, (name, self)) in names.indexed) ...[
          if (j > 0) const TextSpan(text: ' › '),
          TextSpan(text: name, style: self ? TextStyle(fontWeight: FontWeight.w700, color: cs.primary) : null),
        ],
      ]), style: Theme.of(context).textTheme.bodyMedium),
      subtitle: Text(['${groupInt(r.count)} ${r.count == 1 ? 'packet' : 'packets'}', if (r.lastAt != null) 'last ${relativeTime(r.lastAt)}'].join(' · ')),
      onTap: () => _pick(r),
    );
  }

  List<_Link> _links(List<NodePathRow> rows) {
    final out = <String, _Link>{};
    for (final r in rows) {
      final stops = _stops(r);
      for (var i = 1; i < stops.length; i++) {
        final a = stops[i - 1], b = stops[i];
        if (a == null || b == null || a.key == b.key) continue;
        final id = a.key.compareTo(b.key) < 0 ? '${a.key} ${b.key}' : '${b.key} ${a.key}';
        final l = out[id] ??= _Link(a.point, b.point);
        l.packets += r.count;
        l.sure |= a.sure && b.sure;
      }
    }
    return out.values.toList()..sort((a, b) => b.packets.compareTo(a.packets));
  }

  Widget _drawing(BuildContext context, List<NodePathRow> rows, MapPreviewInteraction interaction, MapController? controller) {
    final cs = Theme.of(context).colorScheme;
    final style = activePathStyle();
    final line = style == null ? cs.primary : Color(style.colours(dark: Theme.of(context).brightness == Brightness.dark).line);
    final links = _links(rows);
    final stops = <String, _Stop>{};
    for (final r in rows) {
      for (final s in _stops(r)) {
        if (s != null) stops.putIfAbsent(s.key, () => s);
      }
    }
    final own = widget.nodeKey.toLowerCase();
    final others = [for (final s in stops.values) if (s.key != own) s];
    final self = stops[own];
    final points = _points(rows);
    Polyline draw(_Link l) => Polyline(
          points: [l.a, l.b],
          strokeWidth: linkWidth(l.packets, ActiveMapDefinition.current) + 1,
          color: line,
          pattern: l.sure ? const StrokePattern.solid() : StrokePattern.dashed(segments: const [9, 7]),
          strokeCap: l.sure ? StrokeCap.round : StrokeCap.butt,
        );
    Widget pin(_Stop s, {bool me = false}) => Center(child: LookMarker(role: 'repeater', ring: me ? cs.primary : null));
    return Semantics(
      container: true,
      label: rows.length == 1 ? 'Map of one path through ${widget.name}' : 'Map of ${rows.length} paths through ${widget.name}',
      // The full map's buttons stay readable.
      excludeSemantics: interaction != MapPreviewInteraction.edit,
      child: MapPreview(
        controller: controller,
        center: points.isEmpty ? null : points.first,
        fit: points.isEmpty ? null : repeaterMapFit(context, points, full: interaction == MapPreviewInteraction.edit),
        interaction: interaction,
        tiles: stillMapTiles(widget.tiles),
        overlays: [
          PolylineLayer(key: const Key('paths-map-solid'), polylines: [for (final l in links) if (l.sure) draw(l)]),
          PolylineLayer(key: const Key('paths-map-dashed'), polylines: [for (final l in links) if (!l.sure) draw(l)]),
          IgnorePointer(
            child: MarkerLayer(markers: [
              for (final s in others) Marker(point: s.point, width: kMarkerTarget, height: kMarkerTarget, child: pin(s)),
              if (self != null) Marker(point: self.point, width: kMarkerTarget, height: kMarkerTarget, child: pin(self, me: true)),
            ]),
          ),
          MapNameLabels(labels: [
            if (self != null) MapNameLabel(id: own, name: widget.name, point: self.point, priority: 0),
            // The rows are busiest first, so the names on the busiest paths are placed first.
            for (final (i, s) in others.indexed) MapNameLabel(id: s.key, name: s.name, point: s.point, priority: i + 1),
          ]),
        ],
      ),
    );
  }
}
