// A node's page in the Network tab (AZ-3.4). Website twin: `/nodes/:key`.
//
// Sections, each shown only when the API supplied it (absent = hidden, never an empty box): identity and position,
// node actions, health, activity (packets per hour, packet types), SNR trend, heard by, neighbours, paths through,
// reach, your drives and drive reach (when it has a position), clock, battery, radio, hash size, recent adverts. The
// app bar has the favourite star and Share (the region-host web link); the bell was removed in build 77 (it saved a
// watch that never alerted).
// Tools next to the data they answer (Round 2 N-U3): "See who shares this ID" on the short ID row opens the Prefix
// Tool with it; a repeater or room, with a radio connected, gets a "With your radio" block ("Test the path to it",
// "Read its battery").
// `/v1` not live: today's region-repeater fills identity, health, SNR trend, packet types, heard by and neighbours;
// paths, reach, clock and battery do not exist there and stay hidden. Offline: the stored copy with "Offline - as of".
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/map_off.dart';
import '../../../core/network_request.dart';
import '../../../core/time_format.dart';
import '../../../core/v1/nodes_api.dart';
import '../../charts/chart_frame.dart';
import '../../charts/time_line_chart.dart';
import '../../map/map_preview.dart' show MapPreview;
import '../../map/still/place_map.dart';
import '../../map/still/still_nodes.dart' show stillRepeatersOf;
import '../../my_repeaters/owner_card.dart';
import '../../nodes/node_actions.dart' show NodeActionBar;
import '../../nodes/node_ref.dart';
import '../../../core/repeater_detail_api.dart' show DailySnr;
import '../../../core/region_overview_api.dart' show RegionDataState;
import '../../app.dart' show AppScope;
import '../../region/region_common.dart' show RegionOfflineAsOf, RegionOfflineEmpty;
import '../../region/snr_trend_card.dart';
import '../../repeater_regions_line.dart';
import '../../repeater_reach_section.dart';
import '../../tools/contact_ref.dart';
import '../../tools/telemetry_screen.dart';
import '../../tools/tools_host.dart';
import '../../tools/trace_screen.dart';
import '../../your_drives_section.dart';
import '../../theme.dart';
import '../network_context.dart';
import '../network_share.dart';
import '../packets/packet_detail_screen.dart' show NetworkPacketScreen;
import '../packets/packet_ui.dart' show HopConfidenceBadge, WebTwinLine, plainServerText, snrText;
import '../../../core/v1/packet_models.dart' show hopConfidenceOf, packetTypeLabel;
import '../tools/prefix_tool_screen.dart';
import 'node_routes.dart';
import 'node_ui.dart';
import 'checkup_card.dart';
import '../../design/adaptive_tiles.dart';

class NetworkNodeScreen extends StatefulWidget {
  final String baseUrl, regionSlug, nodeKey;

  /// Draw map tiles in the drive sections (off under `flutter test`).
  final bool mapTiles;
  const NetworkNodeScreen({super.key, required this.baseUrl, required this.regionSlug, required this.nodeKey, this.mapTiles = true});
  @override
  State<NetworkNodeScreen> createState() => _NetworkNodeScreenState();
}

class _NetworkNodeScreenState extends State<NetworkNodeScreen> {
  late Future<NodePage> _f = _fetch();

  Future<NodePage> _fetch() async {
    final api = nodesApiFactory(widget.baseUrl);
    try {
      return await api.node(widget.nodeKey);
    } finally {
      api.close();
    }
  }

  Future<void> _reload() async {
    final f = _fetch();
    setState(() {
      _f = f;
    });
    try {
      await f;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<NodePage>(
        future: _f,
        builder: (context, snap) {
          final p = snap.data;
          final name = p?.detail.label ?? 'Node ${widget.nodeKey.substring(0, 2)}';
          return Scaffold(
            key: const Key('network-node-screen'),
            appBar: AppBar(
              title: Text(name, key: const Key('node-title'), maxLines: 1, overflow: TextOverflow.ellipsis),
              actions: [
                FavouriteStar(kind: FavouriteKind.node, id: widget.nodeKey, name: p?.detail.name, region: widget.regionSlug),
                NetworkShareButton(request: NetworkRequest.node(widget.nodeKey, region: widget.regionSlug), subject: '$name on MeshSonar'),
              ],
            ),
            body: switch (snap.connectionState) {
              ConnectionState.done when snap.hasError => _error(context, snap.error),
              ConnectionState.done => RefreshIndicator(onRefresh: _reload, child: NodePageBody(page: p!, baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, mapTiles: widget.mapTiles)),
              _ => const _Loading('Loading this node…'),
            },
          );
        },
      );

  Widget _error(BuildContext context, Object? e) {
    if (e is V1Error && e.offline) return SingleChildScrollView(child: RegionOfflineEmpty(what: 'this node', onRetry: _reload));
    final notFound = e is V1Error && e.notFound;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(notFound ? 'This node is not in this region. It may belong to another region or has not been heard here.' : (e is V1Error ? e.message : 'The node did not load.'),
              key: const Key('node-error'), textAlign: TextAlign.center),
          const SizedBox(height: Gap.m),
          if (!notFound) FilledButton(key: const Key('node-retry'), onPressed: _reload, child: const Text('Try again')),
          if (notFound) FilledButton(key: const Key('node-error-back'), onPressed: () => Navigator.of(context).maybePop(), child: const Text('Go back')),
        ]),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  final String text;
  const _Loading(this.text);
  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: Gap.m),
          Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ]),
      );
}

NodeKind _kindOf(String role) => switch (role) {
      'room' => NodeKind.room,
      'companion' => NodeKind.companion,
      'sensor' => NodeKind.sensor,
      _ => NodeKind.repeater,
    };

/// The page content (also used by tests without the app bar).
class NodePageBody extends StatelessWidget {
  final NodePage page;
  final String baseUrl, regionSlug;
  final bool mapTiles;
  const NodePageBody({super.key, required this.page, required this.baseUrl, required this.regionSlug, this.mapTiles = true});

  @override
  Widget build(BuildContext context) {
    final d = page.detail;
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final hidden = (d.name ?? '').contains('\u{1F6AB}');
    final ref = NodeRef(
      key: d.key,
      name: d.label,
      kind: _kindOf(d.role),
      lat: hidden ? null : d.position?.lat,
      lon: hidden ? null : d.position?.lon,
      source: NodeSource.region,
      positionHidden: hidden,
    );
    return ListView(
      key: const Key('node-page'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl),
      children: [
        if (page.offlineAsOf != null) RegionOfflineAsOf(asOf: page.offlineAsOf!),
        // First: what it is, whether it is alive, where it is, and what you can do with it.
        _identity(context, d, hidden),
        // Dec 11 2026: the check-up (verdict, findings, what to do) right under the name, the same answer as the website.
        if ((d.role == 'repeater' || d.role == 'room') && page.checkup != null) CheckupCard(page.checkup!),
        // MAP slice 5: the node's small map (page `node`), when the definition presets one and the node has a public position.
        if (!hidden && d.position != null && MapPreview.presetOf('node') != null)
          Padding(
            key: const Key('node-map'),
            padding: const EdgeInsets.only(top: Gap.s),
            child: StillPlaceMap(page: 'node', role: d.role, name: d.label, lat: d.position!.lat, lon: d.position!.lon, tiles: mapTiles ? null : false, nodeKey: d.key, repeaters: stillRepeatersOf(context, regionSlug: regionSlug)),
          ),
        const SizedBox(height: Gap.s),
        NodeActionBar(node: ref),
        // App 1.0: the owner's block (alert for this one, manage over the radio) on a repeater they claimed or starred.
        MyRepeaterOwnerCard(nodeKey: d.key, name: d.label, role: d.role),
        NodeKeyRow(d.key),
        // The region scopes it carries, from the anonymous regions request drivers' apps send (server answer, no airtime here).
        if (d.role == 'repeater' && d.key.length == 64) RepeaterRegionsLine(repeaterKey: d.key),
        if (d.health != null) _health(context, d),
        // Then the rest, one closed row each (a tap opens it): the page is a few screens, not twenty.
        if (page.activity != null) ..._activity(context, page.activity!),
        if (page.heardBy != null && page.heardBy!.isNotEmpty) _heardBy(context, page),
        if (page.neighbours != null && page.neighbours!.isNotEmpty) _neighbours(context, page.neighbours!),
        if (page.paths != null && page.paths!.isNotEmpty) _paths(context, page),
        if (page.reach != null && (page.reach!.links.isNotEmpty || page.reach!.directObservers.isNotEmpty)) _reach(context, page.reach!),
        if (page.battery != null || d.batteryMv != null) _battery(context, d, page.battery),
        if (page.clock != null || (d.clockSeverity != null && d.clockSeverity != 'no_clock')) _clock(context, d, page.clock),
        if (d.radio != null) _radio(context, d.radio!),
        if (d.recentAdverts.isNotEmpty) _adverts(context, d),
        _about(context, d),
        if (d.role == 'repeater' || d.role == 'room') _WithYourRadio(node: ref),
        // What this phone's own drives know about the node (they need its position, and show nothing without drives).
        if (!hidden && d.position != null) ...[
          Padding(
            key: const Key('node-your-drives'),
            padding: const EdgeInsets.only(top: Gap.l),
            child: YourDrivesSection(repeaterKey: d.key, lat: d.position!.lat, lon: d.position!.lon, mapTiles: mapTiles),
          ),
          Padding(
            key: const Key('node-drive-reach'),
            padding: const EdgeInsets.only(top: Gap.l),
            child: RepeaterReachSection(repeaterKey: d.key, lat: d.position!.lat, lon: d.position!.lon, mapTiles: mapTiles),
          ),
        ],
        const SizedBox(height: Gap.m),
        // Quiet notes last: where the figures came from and what the server could not fill in.
        if (page.source == NetworkReadSource.legacy)
          Text('Some parts (paths, reach, clock, battery) are not available for this region yet.', key: const Key('node-legacy-note'), style: muted),
        // Only when data is really missing (still being built, or failed). A "partial" note is the server saying what a
        // page does not cover by design, and it used to print under the very sections it called missing (Round 2 W7).
        if (page.status != null && nodeStatusNoteShown(page.status!.state) && plainServerText(page.status!.reason) != null)
          Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text(plainServerText(page.status!.reason)!, key: const Key('node-status-note'), style: muted)),
        WebTwinLine(Uri(scheme: 'https', host: '$regionSlug.meshsonar.com', path: '/nodes/${d.key}')),
      ],
    );
  }

  Widget _identity(BuildContext context, NodeDetail d, bool hidden) {
    final t = Theme.of(context);
    final status = d.health?.status;
    final pos = d.position;
    final posText = hidden
        ? 'Position hidden by the owner'
        : pos != null
            ? '${pos.lat.toStringAsFixed(4)}, ${pos.lon.toStringAsFixed(4)}${pos.precision.startsWith('rounded') ? ' (rounded)' : ''}'
            : switch (d.positionReason) {
                'hidden_by_owner' => 'Position hidden by the owner',
                'off_map' => offMapLine(d.offMap),
                'invalid' => 'The announced position is not valid',
                _ => 'Never announced a position',
              };
    final heard = d.lastHeardAt ?? d.health?.lastHeardAt;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: Gap.xs),
      // The whole name (the app bar cuts a long one short).
      Semantics(header: true, child: Text(d.label, key: const Key('node-name'), maxLines: 3, overflow: TextOverflow.ellipsis, style: t.textTheme.headlineSmall)),
      const SizedBox(height: Gap.xs),
      Row(children: [
        if (status != null) ...[StatusDot(status, size: 12), const SizedBox(width: Gap.s)],
        Expanded(child: Text([nodeRoleLabel(d.role), if (status != null) nodeStatusLabel(status, label: d.health?.statusLabel)].join(' · '), style: t.textTheme.titleMedium)),
      ]),
      Text(heard == null ? 'Not heard yet' : 'Last heard ${relativeTime(heard)}',
          key: const Key('node-heard'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      if (d.aka.isNotEmpty) Text('Also seen as ${d.aka.join(', ')}', style: t.textTheme.bodySmall),
      const SizedBox(height: Gap.xs),
      KvRow('Position', posText, valueKey: const Key('node-position')),
    ]);
  }

  /// The rarely needed identity facts, closed by default: the short IDs packets carry, first seen, last advert, claim,
  /// and how many relays share its short ID.
  Widget _about(BuildContext context, NodeDetail d) {
    final col = d.hashSize == null ? null : d.collisions[(d.hashSize ?? 1).toString()];
    // The ID this node uses on air: its own size when known, else the one-byte one.
    final shortId = d.prefixes['${d.hashSize ?? 1}'] ?? d.prefixes['1'] ?? d.prefix;
    return NodeSection(id: 'hash', title: 'More about this node', collapsible: true, summary: 'Short ID, first seen, last announce', children: [
      KvRow('Short ID in packets', [d.prefixes['1'] ?? d.prefix, ?d.prefixes['2'], ?d.prefixes['3']].join(' · ')),
      if (shortId.isNotEmpty)
        PageLink(
          id: 'node-shares-id',
          label: 'See who shares this ID',
          detail: 'Prefix Tool, with $shortId filled in',
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/tools/prefix'), builder: (_) => PrefixToolScreen(baseUrl: baseUrl, regionSlug: regionSlug, initialPrefix: shortId))),
        ),
      if (d.hashSize != null)
        KvRow('Path hash size', '${d.hashSize} byte${d.hashSize == 1 ? '' : 's'}${d.hashInconsistent ? ' (changes between packets)' : ''}'),
      if (col != null) KvRow('Shares its short ID with', col == 0 ? 'no other relay' : '$col other relay${col == 1 ? '' : 's'}'),
      if (d.firstSeen != null) KvRow('First seen', relativeTime(d.firstSeen)),
      if (d.lastAdvertAt != null) KvRow('Last announce', relativeTime(d.lastAdvertAt)),
      if (d.claimed == true) const KvRow('Claimed', 'Claimed by its owner'),
    ]);
  }

  Widget _health(BuildContext context, NodeDetail d) {
    final h = d.health!;
    final how = switch (h.lastHeardHow) {
      'own_packet' => 'its own packet',
      'relay_unique_prefix' => 'a packet it relayed',
      'relay_likely' => 'a packet it likely relayed',
      _ => null,
    };
    return NodeSection(id: 'health', title: 'Health', children: [
      if (how != null) KvRow('Heard through', how),
      if (h.offlineAfterH != null) KvRow('Counts as silent after', '${h.offlineAfterH!.round()} h${h.thresholdKind == 'adaptive' ? ' (learned from this node)' : ''}'),
      if (h.packetsToday != null) KvRow('Packets today', '${h.packetsToday}'),
      if (h.relayed1h != null) KvRow('Relayed last hour', '${h.relayed1h}'),
      if (h.relayed24h != null) KvRow('Relayed in 24 h', '${h.relayed24h}'),
      if (h.avgSnr != null) KvRow('Mean SNR', snrText(h.avgSnr)),
      if (h.avgHops != null) KvRow('Mean hops', h.avgHops!.toStringAsFixed(1)),
      if (h.heard24h != null) KvRow('Heard (24 h)', shareText(h.heard24h!)),
      if (h.heard7d != null) KvRow('Heard (7 d)', shareText(h.heard7d!), valueKey: const Key('node-heard-7d')),
      if (h.heard30d != null) KvRow('Heard (30 d)', shareText(h.heard30d!)),
      if (h.heard7d != null || h.heard24h != null || h.heard30d != null)
        Text('Heard = the share of busy hours in which someone heard this node.', style: Theme.of(context).textTheme.bodySmall),
      if (d.usefulnessGrade != null)
        KvRow('Usefulness', '${d.usefulnessGrade}${d.usefulnessScore == null ? '' : ' (${shareText(d.usefulnessScore!)})'}'),
    ]);
  }

  /// An hour of the activity chart, in the zone the app is showing ("Nov 10, 6:00 PM").
  String _hour(DateTime t) => shortDateTime(t);

  static String _packets(int n) => '$n ${n == 1 ? 'packet' : 'packets'}';

  List<Widget> _activity(BuildContext context, NodeActivity a) {
    final pal = chartPalette(context);
    final out = <Widget>[];
    if (a.timeline.isNotEmpty) {
      final peak = a.timeline.reduce((x, y) => y.$2 > x.$2 ? y : x);
      out.add(NodeSection(id: 'activity', title: 'Activity', collapsible: true, summary: 'Busiest hour: ${_packets(peak.$2)} at ${_hour(peak.$1)}', children: [
        ChartFrame(
          id: 'node-activity',
          title: 'Packets per hour',
          summary: 'Peak ${_packets(peak.$2)} at ${_hour(peak.$1)}.',
          table: ChartTable(head: const ['Hour', 'Packets', 'Relayed'], rows: [
            for (final r in a.timeline.reversed.take(72)) [_hour(r.$1), '${r.$2}', r.$3 == null ? '—' : '${r.$3}']
          ]),
          chart: TimeLineChart(
            series: [
              ChartSeries(name: 'Packets', points: [for (final r in a.timeline) (r.$1, r.$2.toDouble())], color: pal[0]),
              if (a.timeline.any((r) => r.$3 != null))
                ChartSeries(name: 'Relayed', points: [for (final r in a.timeline) if (r.$3 != null) (r.$1, r.$3!.toDouble())], color: pal[1]),
            ],
            yLabel: 'packets',
            xFormat: _hour,
            includeLo: 0,
            legend: true,
            breakGap: const Duration(hours: 2),
          ),
        ),
      ]));
    }
    if (a.types.isNotEmpty) {
      final sorted = a.types.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
      out.add(NodeSection(id: 'types', title: 'Packet types', collapsible: true, summary: 'Mostly ${packetTypeLabel(sorted.first.key)} · ${_packets(sorted.fold<int>(0, (n, e) => n + e.value))}', children: [
        for (final e in sorted) KvRow(packetTypeLabel(e.key), '${e.value}'),
      ]));
    }
    final snr = [for (final s in a.snrTrend) if (s.$2 != null) (s.$1, s.$2!)];
    if (snr.isNotEmpty) {
      // The server counts these per UTC day, so the day is named as a UTC day whatever the time setting.
      String day(DateTime t) => utcDayLabel(t);
      // Collapsed by default (a small screen): the header says the latest reading; the card (summary, chart, table) is
      // the one the old region repeater page had.
      out.add(NodeSection(
        id: 'snr',
        title: 'Signal trend',
        collapsible: true,
        summary: 'Latest ${snrText(snr.last.$2)} on ${day(snr.last.$1)} · ${snr.length} ${snr.length == 1 ? 'day' : 'days'} with readings',
        summaryKey: const Key('node-snr-latest'),
        children: [SnrTrendCard(daily: [for (final s in a.snrTrend) DailySnr(s.$1, s.$2, s.$3)])],
      ));
    }
    return out;
  }

  Widget _heardBy(BuildContext context, NodePage p) {
    final t = Theme.of(context);
    return NodeSection(id: 'heard-by', title: 'Heard by (${p.heardBy!.length})', collapsible: true, summary: 'Listening stations that heard it · ${p.heardBy!.where((h) => h.direct).length} directly · tap one to open it', children: [
      NodeMoreList(id: 'heard-by', children: [
      for (final h in p.heardBy!)
        AppListTile(
          key: Key('heard-by-${h.observer.id}'),
          contentPadding: EdgeInsets.zero,
          title: Text(readableName(h.observer.name), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          subtitle: Text([
            observerKindLabel(h.observer.kind),
            h.direct ? 'heard directly' : 'heard through relays',
            '${h.packets} ${h.packets == 1 ? 'packet' : 'packets'}',
            if (h.avgSnr != null) 'mean ${snrText(h.avgSnr)}',
            if (h.bestSnr != null) 'best ${snrText(h.bestSnr)}',
            if (h.lastAt != null) 'last ${relativeTime(h.lastAt)}',
          ].join(' · ')),
          onTap: () => openNetworkObserver(context, baseUrl: baseUrl, regionSlug: regionSlug, observerId: h.observer.id),
        ),
      ]),
      if (p.relayOnlyObservers != null && p.relayOnlyObservers! > 0)
        Text('${p.relayOnlyObservers} more observers heard it only as a relay.', style: t.textTheme.bodySmall),
    ]);
  }

  Widget _neighbours(BuildContext context, List<NeighbourRow> rows) => NodeSection(id: 'neighbours', title: 'Neighbours (${rows.length})', collapsible: true, summary: 'Nodes one radio hop away · tap one to open it', children: [
        NodeMoreList(id: 'neighbours', children: [
        for (final n in rows)
          AppListTile(
            key: Key('neighbour-${n.node?.key ?? n.prefix}'),
            contentPadding: EdgeInsets.zero,
            title: Text(readableName(n.label), maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text([
              if (n.count != null) '${n.count} ${n.count == 1 ? 'packet' : 'packets'}',
              if (n.avgSnr != null) snrText(n.avgSnr),
              if (n.distanceKm != null) distanceText(context, n.distanceKm!),
              if (n.kinds.isNotEmpty) n.kinds.join(', '),
              if (n.node == null && n.candidates.isNotEmpty) 'could be ${n.candidates.map((c) => c.label).join(' or ')}',
            ].join(' · ')),
            trailing: HopConfidenceBadge(hopConfidenceOf(n.confidence)),
            onTap: n.node == null ? null : () => openNetworkNode(context, baseUrl: baseUrl, regionSlug: regionSlug, nodeKey: n.node!.key),
          ),
        ]),
      ]);

  Widget _paths(BuildContext context, NodePage p) {
    final t = Theme.of(context);
    String hop(PacketHop h) => switch (h.confidence) {
          // A name only when the hash matches exactly one node; every other hop is its hash, as MeshCore apps show paths.
          HopConfidence.unique => h.node?.label ?? h.prefix,
          _ => '${h.prefix}?',
        };
    return NodeSection(id: 'paths', title: 'Paths through (${p.totalPaths ?? p.paths!.length})', collapsible: true, summary: 'Routes packets took through this node · tap one for a sample packet', children: [
      NodeMoreList(id: 'paths', children: [
      for (final r in p.paths!)
        AppListTile(
          contentPadding: EdgeInsets.zero,
          trailing: r.sampleHash == null ? null : const Icon(Icons.chevron_right),
          title: Text(r.hops.map(hop).join(' › '), maxLines: 3, overflow: TextOverflow.ellipsis),
          subtitle: Text(['${r.count} ${r.count == 1 ? 'packet' : 'packets'}', if (r.lastAt != null) 'last ${relativeTime(r.lastAt)}'].join(' · ')),
          onTap: r.sampleHash == null
              ? null
              : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NetworkPacketScreen(baseUrl: baseUrl, regionSlug: regionSlug, hash: r.sampleHash!))),
        ),
      ]),
      Text('A hop is named only when its hash matches one node for sure; "?" marks a hash more than one node could own.', style: t.textTheme.bodySmall),
    ]);
  }

  Widget _reach(BuildContext context, NodeReach r) => NodeSection(id: 'reach', title: 'Reach', collapsible: true, summary: r.degree != null ? '${r.degree} direct ${r.degree == 1 ? 'link' : 'links'} to other nodes' : 'The nodes it links to directly', children: [
        if (r.degree != null) KvRow('Direct links', '${r.degree}${r.degreeRank == null ? '' : ' (rank ${r.degreeRank} here)'}'),
        if (r.directObservers.isNotEmpty) KvRow('Observers in direct range', r.directObservers.map((o) => readableName(o.name)).join(', ')),
        NodeMoreList(id: 'reach', children: [
        for (final l in r.links)
          AppListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(readableName(l.node.label), maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            subtitle: Text([
              l.bidirectional ? 'both ways' : 'one way',
              'hears them ${l.weHear}×, they hear it ${l.theyHear}×',
              if (l.distanceKm != null) distanceText(context, l.distanceKm!),
            ].join(' · ')),
            onTap: () => openNetworkNode(context, baseUrl: baseUrl, regionSlug: regionSlug, nodeKey: l.node.key),
          ),
        ]),
      ]);

  Widget _clock(BuildContext context, NodeDetail d, NodeClock? c) {
    final sev = c?.severity ?? d.clockSeverity ?? 'no_clock';
    final skew = c?.skewS ?? d.clockSkewS;
    final drift = c?.driftSPerDay ?? d.clockDriftSPerDay;
    return NodeSection(id: 'clock', title: 'Clock', collapsible: true, summary: [clockSeverityLabel(sev), if (skew != null) skewText(skew)].join(' · '), children: [
      KvRow('Clock', clockSeverityLabel(sev), valueKey: const Key('node-clock')),
      if (skew != null) KvRow('Offset', skewText(skew)),
      if (drift != null) KvRow('Drift', driftText(drift)),
      if (c?.bimodal == true) const KvRow('Note', 'Two different clocks seem to announce this key'),
    ]);
  }

  Widget _battery(BuildContext context, NodeDetail d, NodeBattery? b) {
    final mv = b?.latestMv ?? d.batteryMv;
    final status = b?.status ?? d.batteryStatus ?? 'unknown';
    final pal = chartPalette(context);
    // A repeater's readings carry their own time; an observer's are one per UTC day.
    final read = b?.source == 'telemetry';
    String day(DateTime t) => read ? relativeTime(t) : utcDayLabel(t, label: false);
    final word = switch (status) { 'ok' => 'OK', 'low' => 'Low', 'critical' => 'Critical', _ => 'Unknown' };
    return NodeSection(id: 'battery', title: 'Battery', collapsible: true, summary: mv == null ? word : '${voltsText(mv)} · $word', children: [
      if (mv != null) KvRow('Battery', '${voltsText(mv)} · $word', valueKey: const Key('node-battery')),
      if (b?.latestTempC != null) KvRow('Temperature', AppScope.unitsOf(context).temperature(b!.latestTempC!), valueKey: const Key('node-temperature')),
      if (b?.latestAt != null || b?.latestTempAt != null) KvRow('Read', relativeTime(b!.latestAt ?? b.latestTempAt), valueKey: const Key('node-battery-read')),
      if (b != null && b.series.length > 1)
        ChartFrame(
          id: 'node-battery',
          title: 'Battery voltage',
          summary: 'From ${voltsText(b.series.first.$2)} to ${voltsText(b.series.last.$2)}.',
          table: ChartTable(head: [read ? 'Read' : 'Day (UTC)', 'Voltage'], rows: [for (final s in b.series.reversed) [day(s.$1), voltsText(s.$2)]]),
          chart: TimeLineChart(
            series: [ChartSeries(name: 'Battery', points: [for (final s in b.series) (s.$1, s.$2 / 1000)], color: pal[0])],
            yLabel: 'V',
            xFormat: (t) => utcDayLabel(t, label: false),
            refLine: b.lowBelowMv / 1000,
            refLabel: 'low',
          ),
        ),
    ]);
  }

  Widget _radio(BuildContext context, NodeRadio r) => NodeSection(id: 'radio', title: 'Radio', collapsible: true, summary: [?r.model, ?r.preset, if (r.model == null && r.preset == null && r.freqMhz != null) '${trimNumber(r.freqMhz!, 3)} MHz'].join(' · '), children: [
        if (r.model != null) KvRow('Model', r.model!),
        if (r.firmware != null) KvRow('Firmware', r.firmware!),
        if (r.preset != null) KvRow('Preset', r.preset!),
        if (r.freqMhz != null) KvRow('Frequency', '${trimNumber(r.freqMhz!, 3)} MHz'),
        if (r.bwKhz != null || r.sf != null)
          KvRow('Settings', [if (r.bwKhz != null) 'BW ${trimNumber(r.bwKhz!, 2)} kHz', if (r.sf != null) 'SF ${r.sf}', if (r.cr != null) 'CR ${r.cr}'].join(' · ')),
        if (r.differsFromNearby) const KvRow('Note', 'Its radio settings differ from nearby nodes'),
      ]);

  Widget _adverts(BuildContext context, NodeDetail d) => NodeSection(id: 'adverts', title: 'Recent announcements', collapsible: true, summary: 'Its last ${d.recentAdverts.take(10).length} "I am here" broadcasts · tap one for the packet', children: [
        for (final a in d.recentAdverts.take(10))
          AppListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(a.at == null ? shortKey(a.hash) : relativeTime(a.at)),
            trailing: const Icon(Icons.chevron_right),
            subtitle: Text([
              if (a.hops != null) '${a.hops} ${a.hops == 1 ? 'hop' : 'hops'}',
              if (a.observers != null) '${a.observers} ${a.observers == 1 ? 'observer' : 'observers'}',
              if (a.signatureValid == false) 'signature not valid',
            ].join(' · ')),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NetworkPacketScreen(baseUrl: baseUrl, regionSlug: regionSlug, hash: a.hash))),
          ),
      ]);
}

/// Whether the node page prints the server's status sentence: only while its data is still being built or could not
/// be read. `partial` and `stale` are not printed: the page already hides every section it has no data for.
bool nodeStatusNoteShown(RegionDataState state) => state == RegionDataState.pending || state == RegionDataState.unavailable;

/// "With your radio" on a repeater or room page (Round 2 N-U3): the two radio tools that answer "can I reach it?" and
/// "what is its battery?", opened for this node. Shown only while a radio is connected: with none there is nothing to
/// do here, and the Tools list says how to connect one.
class _WithYourRadio extends StatelessWidget {
  final NodeRef node;
  const _WithYourRadio({required this.node});

  static ToolsHost? _host(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ToolsHostScope>();
    if (scope != null) return scope.host;
    final app = AppScope.maybeOf(context);
    return app == null ? null : AppStateToolsHost.of(app);
  }

  @override
  Widget build(BuildContext context) {
    final host = _host(context);
    if (host == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: host,
      builder: (context, _) {
        if (host.tools == null) return const SizedBox.shrink();
        final name = host.radioName;
        void open(Widget page, String route) => Navigator.of(context).push(MaterialPageRoute<void>(settings: RouteSettings(name: route), builder: (_) => page));
        return NodeSection(id: 'with-radio', title: 'With your radio', children: [
          Text('Using ${name == null || name.isEmpty ? 'your connected radio' : name}.', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          PageLink(
              id: 'node-radio-trace',
              label: 'Test the path to it',
              detail: 'Sends one small packet to it and shows how well each repeater heard it',
              onTap: () => open(TraceScreen(contact: ContactRef.fromNode(node)), '/tools/radio-trace')),
          PageLink(
              id: 'node-radio-telemetry',
              label: 'Read its battery',
              detail: 'Asks it for its battery and sensor readings',
              onTap: () => open(TelemetryScreen(contact: ContactRef.fromNode(node)), '/tools/telemetry')),
        ]);
      },
    );
  }
}
