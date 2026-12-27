// The two maps of a repeater from the network's data, no login and no radio needed: its neighbors, and the paths packets took
// through it. On the page of a repeater from Contacts, on Administer, and (as [RepeaterMaps]) on its network page. There is always
// something to see: with no data yet, the repeater itself on a map and one sentence.
//
// Keys: 'repeater-maps', 'maps-neighbours', 'maps-neighbours-none', 'maps-paths', 'maps-paths-none', 'maps-place', 'maps-loading',
// 'maps-error', 'maps-retry', 'maps-stats'.
import 'package:flutter/material.dart';

import '../../core/v1/nodes_api.dart';
import '../map/still/place_map.dart';
import '../my_repeaters/my_repeaters_common.dart' show favouriteRegionOf, hubUrlOf;
import '../network/keep_loaded.dart';
import '../network/nodes/node_links.dart';
import '../network/nodes/node_routes.dart' show homeOf, openNetworkNode;
import '../network/nodes/node_ui.dart' show readableName;
import '../network/nodes/repeater_facts_view.dart' show neighbourWords;
import '../network/packets/packet_detail_screen.dart' show NetworkPacketScreen;
import '../nodes/node_ref.dart' show nameHidesPosition;
import '../region/region_common.dart' show groupInt;
import '../theme.dart';
import 'map_parts.dart';
import 'neighbour_map.dart';
import 'paths_map.dart';

/// Loads a repeater's network page and shows [RepeaterMaps].
class RepeaterNetworkMaps extends StatefulWidget {
  final String nodeKey, name;

  /// The position its advert gives, for the map while the rest loads.
  final double? lat, lon;

  /// False when the page already shows the neighbors the repeater itself reported.
  final bool showNeighbours;
  final bool? tiles;
  const RepeaterNetworkMaps({super.key, required this.nodeKey, required this.name, this.lat, this.lon, this.showNeighbours = true, this.tiles});

  @override
  State<RepeaterNetworkMaps> createState() => _RepeaterNetworkMapsState();
}

class _RepeaterNetworkMapsState extends State<RepeaterNetworkMaps> with KeepLoaded<RepeaterNetworkMaps, NodePage> {
  String get _base => hubUrlOf(context);
  String get _region => favouriteRegionOf(context, widget.nodeKey) ?? 'hub';

  @override
  Future<NodePage> fetchPage() async {
    final api = nodesApiFactory(_base);
    try {
      return await api.node(widget.nodeKey.toLowerCase());
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<NodePage>(
        future: page,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return _bare(context, 'Loading its neighbors and paths…', key: 'maps-loading');
          final e = snap.error;
          if (e is V1Error && e.notFound) return _bare(context, 'No neighbors or paths yet: MeshSonar has not heard it on the network.', key: 'maps-neighbours-none');
          if (e != null || !snap.hasData) {
            return _bare(context, 'Its neighbors and paths did not load.${e is V1Error ? ' ${e.message}' : ''}', key: 'maps-error', retry: true);
          }
          final p = snap.data!;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            RepeaterMaps(page: p, baseUrl: _base, regionSlug: _region, lat: widget.lat, lon: widget.lon, showNeighbours: widget.showNeighbours, tiles: widget.tiles),
            _stats(context, p),
          ]);
        },
      );

  Widget _bare(BuildContext context, String words, {required String key, bool retry = false}) => Column(
        key: const Key('repeater-maps'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          mapsTitle(context, 'Neighbors and paths'),
          ?placeOnly(widget.name, widget.lat, widget.lon, widget.nodeKey, widget.tiles),
          mapsNote(context, words, key: key),
          if (retry)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(key: const Key('maps-retry'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: reload, child: const Text('Try again')),
            ),
        ],
      );

  /// What the network measured, and the way to all of it.
  Widget _stats(BuildContext context, NodePage p) {
    final relayed = p.detail.health?.relayed24h, heard = p.heardBy?.length ?? 0;
    final words = [
      if (relayed != null) '${groupInt(relayed)} relayed in 24 h',
      if (heard > 0) 'heard by ${groupInt(heard)} ${heard == 1 ? 'observer' : 'observers'}',
    ].join(' · ');
    return ListTile(
      key: const Key('maps-stats'),
      contentPadding: EdgeInsets.zero,
      title: const Text('All stats on the network'),
      subtitle: words.isEmpty ? null : Text(words),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => openNetworkNode(context, baseUrl: _base, regionSlug: _region, nodeKey: p.detail.key),
    );
  }
}

/// Both maps of a loaded [page].
class RepeaterMaps extends StatelessWidget {
  final NodePage page;
  final String baseUrl, regionSlug;

  /// Used when the network has no position for it.
  final double? lat, lon;
  final bool showNeighbours, showPaths;

  /// False where the paths sit under a heading of their own.
  final bool pathsTitle;
  final bool? tiles;
  const RepeaterMaps(
      {super.key, required this.page, required this.baseUrl, required this.regionSlug, this.lat, this.lon, this.showNeighbours = true, this.showPaths = true, this.pathsTitle = true, this.tiles});

  @override
  Widget build(BuildContext context) {
    final d = page.detail;
    // The network withholds a position for a reason ('off_map', hidden): the advert's own is used only when it simply has none.
    final own = d.position == null && (d.positionReason == null || d.positionReason == 'not_advertised');
    final hidden = nameHidesPosition(d.name) || d.position == null && !own;
    final la = hidden ? null : d.position?.lat ?? lat, lo = hidden ? null : d.position?.lon ?? lon;
    final links = nodeLinks(context, page, regionSlug: regionSlug);
    final all = page.paths ?? const <NodePathRow>[], rows = pathsThrough(all, d.key);
    // The number the repeater's own page shows: linked in 7 days and seen in the last 2. The map holds the others too, so they are named.
    final (count, countLine) = neighbourWords(const RepeaterFacts().withPage(page));
    final number = int.tryParse((count ?? '').replaceAll(',', '')) != null;
    final placed = links.any((l) => l.onMap.point != null);
    final place = placeOnly(d.label, la, lo, d.key, tiles);
    return Column(key: const Key('repeater-maps'), crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (showNeighbours) ...[
        mapsTitle(context, !showPaths ? 'Neighbors on the map' : links.isEmpty || !number ? 'Neighbors' : 'Neighbors ($count)', key: 'maps-neighbours'),
        if (placed)
          NeighbourMap(
            name: d.label,
            lat: la,
            lon: lo,
            neighbours: [for (final l in links) l.onMap],
            tiles: tiles,
            onOpen: (n) {
              final at = homeOf([for (final l in links) if (l.onMap.key == n.key) l.region].firstOrNull, baseUrl: baseUrl, regionSlug: regionSlug);
              openNetworkNode(context, baseUrl: at.baseUrl, regionSlug: at.regionSlug, nodeKey: n.key!);
            },
          )
        else ...[
          ?place,
          mapsNote(context, links.isEmpty ? (page.neighbours == null && page.reach == null ? 'Its neighbors did not load. Open this page again in a moment.' : 'No neighbors heard yet.') : 'None of its neighbors has a known position.', key: 'maps-neighbours-none'),
        ],
        if (showPaths && links.isNotEmpty && (!number || countLine.contains('not seen'))) mapsNote(context, number ? countLine : '${count ?? ''}. $countLine', key: 'maps-neighbours-unseen'),
      ],
      if (showPaths && pathsTitle)
        mapsTitle(context, rows.isEmpty ? 'Paths through' : 'Paths through (${groupInt(pathsThroughCount(all, d.key, matchedPaths: page.matchedPaths))})', key: 'maps-paths'),
      if (!showPaths)
        ...const <Widget>[]
      else if (rows.isEmpty) ...[
        if (!showNeighbours || placed) ?place,
        mapsNote(context, page.paths == null ? 'Its paths did not load. Open this page again in a moment.' : 'No packets seen going through it yet.', key: 'maps-paths-none'),
      ] else
        PathsThroughSection(
          nodeKey: d.key,
          name: d.label,
          lat: la,
          lon: lo,
          positionHidden: hidden,
          rows: all,
          matchedPaths: page.matchedPaths,
          window: pathsWindow(page.pathsFrom, page.pathsTo),
          links: {
            for (final n in page.neighbours ?? const <NeighbourRow>[])
              if (n.node != null && n.avgSnr != null) n.node!.key: (name: readableName(n.node!.name ?? n.node!.key), snr: n.avgSnr!),
          },
          showTitle: false,
          tiles: tiles,
          onOpenPacket: (r) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NetworkPacketScreen(baseUrl: baseUrl, regionSlug: regionSlug, hash: r.sampleHash!))),
        ),
    ]);
  }
}

Widget mapsTitle(BuildContext context, String text, {String? key}) => Padding(
      padding: const EdgeInsets.only(top: Gap.m, bottom: Gap.s),
      child: Semantics(header: true, child: Text(text, key: key == null ? null : Key(key), style: Theme.of(context).textTheme.titleMedium)),
    );

Widget mapsNote(BuildContext context, String text, {required String key}) {
  final t = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.only(top: Gap.xs),
    child: Text(text, key: Key(key), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
  );
}

/// The repeater alone on a map; null when its position is not known or hidden.
Widget? placeOnly(String name, double? lat, double? lon, String nodeKey, bool? tiles) {
  final at = nameHidesPosition(name) ? null : mapPoint(lat, lon);
  return at == null
      ? null
      : StillPlaceMap(key: const Key('maps-place'), page: 'node', role: 'repeater', name: name, lat: at.latitude, lon: at.longitude, tiles: tiles, nodeKey: nodeKey);
}
