// The paths packets took through a repeater (`GET /v1/nodes/{key}/paths`): each in its own color on one map, or one alone, and under it the
// list, the busiest first (map/still/paths_view.dart, the same on every page with paths). A hop with no known position, or one that could be
// several repeaters, is never drawn: the line stops there, and a likely hop is dashed.
//
// Keys: 'paths-title', 'paths-map', 'paths-map-full', 'paths-map-screen', 'path-row-<i>', 'paths-packet', 'paths-listed', 'paths-window', and
// those of paths_view.dart.
import 'package:flutter/material.dart';

import '../../core/time_format.dart' show relativeTime;
import '../../core/v1/nodes_api.dart';
import '../../core/v1/packet_paths.dart' show hopStop;
import '../map/still/paths_view.dart';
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

/// [rows] as the shared model's items, in their order. A repeater that hides its position is named and never drawn.
List<PathItem> pathItemsThrough(List<NodePathRow> rows, String nodeKey, {double? lat, double? lon, bool positionHidden = false}) {
  final own = nodeKey.toLowerCase();
  PathStop stop(PacketHop h, int n) {
    final s = hopStop(h, n), self = s.key == own;
    final at = s.key == null || nameHidesPosition(h.node?.name) || self && positionHidden ? null : (self ? mapPoint(lat, lon) : null) ?? mapPoint(s.lat, s.lon);
    return PathStop(n: n, key: s.key, name: s.name, lat: at?.latitude, lon: at?.longitude, sure: s.sure);
  }

  return [
    for (final (i, r) in rows.indexed)
      PathItem(
        n: i + 1,
        id: r.sampleHash ?? '',
        hops: [for (final (j, h) in r.hops.indexed) stop(h, j + 1)],
        count: r.count,
        lastAt: r.lastAt,
        from: r.from == null ? null : PathStop(n: 0, name: r.from!),
        heardBy: [if (r.to != null) PathHearer(name: r.to!)],
      ),
  ];
}

/// "Last 6 hours", "About the last day", "Last 3 days": how far back the paths really go; null when the server does not say.
String? pathsWindow(DateTime? from, DateTime? to) {
  if (from == null || to == null || !to.isAfter(from)) return null;
  final h = (to.difference(from).inMinutes / 60).round();
  return h <= 1 ? 'Last hour' : h < 20 ? 'Last $h hours' : h < 36 ? 'About the last day' : 'Last ${(h / 24).round()} days';
}

class PathsThroughSection extends StatefulWidget {
  /// This repeater. Leave [lat] and [lon] null and set [positionHidden] when its owner hides the position.
  final String nodeKey, name;
  final double? lat, lon;
  final bool positionHidden;
  final List<NodePathRow> rows;

  /// How many paths the server matched to this repeater ([NodePage.matchedPaths]); null = count [rows].
  final int? matchedPaths;

  /// "Last 3 days" ([pathsWindow]); null = not said.
  final String? window;

  /// The average signal of the links to its neighbors by key, for "Weakest link".
  final Map<String, ({String name, double snr})> links;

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
    this.window,
    this.links = const {},
    this.showTitle = true,
    this.tiles,
    this.onOpenPacket,
  });

  @override
  State<PathsThroughSection> createState() => _PathsThroughSectionState();
}

class _PathsThroughSectionState extends State<PathsThroughSection> {
  late List<NodePathRow> _rows = pathsThrough(widget.rows, widget.nodeKey);
  late final PathsController _paths = PathsController(_items(), self: widget.nodeKey.toLowerCase());

  List<PathItem> _items() => pathItemsThrough(_rows, widget.nodeKey, lat: widget.lat, lon: widget.lon, positionHidden: widget.positionHidden);

  @override
  void didUpdateWidget(PathsThroughSection old) {
    super.didUpdateWidget(old);
    if (identical(old.rows, widget.rows) && old.lat == widget.lat && old.lon == widget.lon && old.positionHidden == widget.positionHidden) return;
    // After this frame: a full-screen map that listens may be open over this page.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _rows = pathsThrough(widget.rows, widget.nodeKey);
      _paths.items = _items();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _paths.dispose();
    super.dispose();
  }

  String _detail(PathItem p) {
    final alone = p.hops.length == 1;
    return [
      alone ? '1 hop, no other repeater on the way' : hopsText(p.hops.length),
      if (!alone && !_paths.onMap(p.n)) 'no line to draw',
      if (p.from != null) 'from ${p.from!.name}',
      '${groupInt(p.count)} ${p.count == 1 ? 'packet' : 'packets'}',
      if (p.lastAt != null) 'last ${relativeTime(p.lastAt)}',
      if (p.heardBy.isNotEmpty) heardWords(p),
    ].join(' · ');
  }

  /// The weakest link this repeater has on the paths shown.
  List<(String, String)> _weakest(List<PathItem> shown) {
    final on = {
      for (final p in shown)
        for (final (i, h) in p.hops.indexed)
          if (h.key == _paths.self) ...[if (i > 0) p.hops[i - 1].key, if (i < p.hops.length - 1) p.hops[i + 1].key],
    };
    final l = [for (final e in widget.links.entries) if (on.contains(e.key)) e.value]..sort((a, b) => a.snr.compareTo(b.snr));
    return [if (l.length > 1) ('Weakest link', '${l.first.name}, ${l.first.snr.toStringAsFixed(1)} dB on average')];
  }

  @override
  Widget build(BuildContext context) {
    if (_rows.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final total = pathsThroughCount(widget.rows, widget.nodeKey, matchedPaths: widget.matchedPaths);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (widget.showTitle)
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.s),
          child: Semantics(header: true, child: Text('Paths through (${groupInt(total)})', key: const Key('paths-title'), style: t.textTheme.titleMedium)),
        ),
      if (widget.window != null) Padding(padding: const EdgeInsets.only(bottom: Gap.s), child: Text(widget.window!, key: const Key('paths-window'), style: muted)),
      if (_paths.anyOnMap) PathsMapSection(paths: _paths, title: 'Paths through ${widget.name}', id: 'paths-map', tiles: widget.tiles),
      PathFactsList(paths: _paths, packets: true, more: _weakest),
      PathFilters(paths: _paths, packets: true),
      ListenableBuilder(
        listenable: _paths,
        builder: (context, _) {
          final one = _paths.items.length == 1 || _paths.one == null ? null : _rows[_paths.one!.n - 1];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (one?.sampleHash != null && widget.onOpenPacket != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const Key('paths-packet'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: Gap.xs)),
                  onPressed: () => widget.onOpenPacket!(one!),
                  child: Text('Open a packet of path ${_paths.one!.n}'),
                ),
              ),
            const SizedBox(height: Gap.xs),
            NodeMoreList(id: 'paths', children: [for (final (i, p) in _paths.shown.indexed) PathRow(key: Key('path-row-$i'), paths: _paths, p: p, detail: _detail(p))]),
          ]);
        },
      ),
      if (total > _rows.length) Text('${groupInt(_rows.length)} of ${groupInt(total)} paths listed.', key: const Key('paths-listed'), style: muted),
    ]);
  }
}
