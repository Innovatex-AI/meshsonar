// A node's page in the Network tab (AZ-3.4). Website twin: `/nodes/:key`.
//
// A repeater or room server (Andy 12-26): five facts first (repeater_facts_view.dart), actions, neighbors on the map, when it was heard,
// traffic, what it carries, share by day, then one closed row each for the rest. No verdict, no grade, no advice.
// Any other node, each section shown only when the API supplied it (absent = hidden, never an empty box): identity and position,
// node actions, when it is heard, activity (packets per hour, packet types), SNR trend, heard by, neighbours (with the reach
// answer's both ways / one way: one list, on one map), paths through, your drives and drive reach (when it has a position), clock, battery, radio, hash size, recent adverts. The
// app bar has the favourite star and Share (the region-host web link); the bell was removed in build 77 (it saved a
// watch that never alerted).
// Tools next to the data they answer (Round 2 N-U3): "See who shares this ID" on the short ID row opens the Prefix
// Tool with it; a repeater or room, with a radio connected, gets a "With your radio" block ("Read its battery"; Trace path is
// among the actions).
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
import '../../claims/my_radios_screen.dart' show ManageRepeaterButton;
import '../../map/map_preview.dart' show MapPreview;
import '../../map/still/place_map.dart';
import '../../map/still/still_nodes.dart' show stillRepeatersOf;
import '../../my_repeaters/my_repeaters_common.dart' show hubUrlOf;
import '../../my_repeaters/owner_card.dart';
import '../../nodes/node_actions.dart' show NodeActionBar, NodeActionId;
import '../../nodes/node_ref.dart';
import '../../repeaters/network_maps.dart' show RepeaterMaps;
import '../../repeaters/paths_map.dart' show pathsThroughCount;
import '../../../core/repeater_detail_api.dart' show DailySnr;
import '../../../core/region_overview_api.dart' show RegionDataState;
import '../../app.dart' show AppScope;
import '../../region/region_common.dart' show RegionOfflineAsOf, RegionOfflineEmpty, groupInt;
import '../../region/snr_trend_card.dart';
import '../../repeater_regions_line.dart';
import '../../repeater_reach_section.dart';
import '../../tools/contact_ref.dart';
import '../../tools/telemetry_screen.dart';
import '../../tools/tools_host.dart';
import '../../your_drives_section.dart';
import '../../theme.dart';
import '../analytics/site_links.dart' show regionSlugOfBase;
import '../network_context.dart';
import '../network_share.dart';
import '../packets/packet_detail_screen.dart' show NetworkPacketScreen;
import '../keep_loaded.dart';
import '../packets/packet_ui.dart' show snrText, HopConfidenceBadge, plainServerText;
import '../../../core/v1/packet_models.dart' show hopConfidenceOf, packetTypeLabel;
import '../tools/prefix_tool_screen.dart';
import 'node_links.dart';
import 'node_routes.dart';
import 'node_ui.dart';
import 'repeater_facts_view.dart';
import '../../design/adaptive_tiles.dart';
import '../../design/app_surfaces.dart' show PageColumn;

class NetworkNodeScreen extends StatefulWidget {
  final String baseUrl, regionSlug, nodeKey;

  /// Draw map tiles in the drive sections (off under `flutter test`).
  final bool mapTiles;

  /// What the page it was opened from calls the node: the title while it loads, and when the server does not know it.
  final String? name;
  const NetworkNodeScreen({super.key, required this.baseUrl, required this.regionSlug, required this.nodeKey, this.mapTiles = true, this.name});
  @override
  State<NetworkNodeScreen> createState() => _NetworkNodeScreenState();
}

class _NetworkNodeScreenState extends State<NetworkNodeScreen> with KeepLoaded<NetworkNodeScreen, NodePage> {

  @override
  Future<NodePage> fetchPage() async {
    final api = nodesApiFactory(widget.baseUrl);
    try {
      return await api.node(widget.nodeKey);
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<NodePage>(
        future: page,
        builder: (context, snap) {
          final p = snap.data;
          final name = p?.detail.label ?? widget.name ?? AppScope.maybeOf(context)?.repeaterName(widget.nodeKey) ?? 'Node ${widget.nodeKey.substring(0, 2)}';
          return Scaffold(
            key: const Key('network-node-screen'),
            appBar: AppBar(
              title: Text(p == null ? name : nodeRoleLabel(p.detail.role), key: const Key('node-title'), maxLines: 1, overflow: TextOverflow.ellipsis),
              actions: [
                ManageRepeaterButton(nodeKey: widget.nodeKey),
                FavouriteStar(kind: FavouriteKind.node, id: widget.nodeKey, name: p?.detail.name, region: widget.regionSlug),
                NetworkShareButton(request: NetworkRequest.node(widget.nodeKey, region: widget.regionSlug), subject: '$name on MeshSonar'),
              ],
            ),
            body: switch (snap.connectionState) {
              ConnectionState.done when snap.hasError => _error(context, snap.error),
              ConnectionState.done => PageColumn(child: RefreshIndicator(onRefresh: reload, child: _FactsAgain(page: p!, baseUrl: widget.baseUrl, builder: (p) => NodePageBody(page: p, baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, mapTiles: widget.mapTiles, updated: UpdatedLine(at: loadedAt, onReturn: () => unawaited(reload(quiet: true)), onRefresh: reload, padding: EdgeInsets.zero))))),
              _ => const _Loading('Loading this node…'),
            },
          );
        },
      );

  Widget _error(BuildContext context, Object? e) {
    if (e is V1Error && e.offline) return SingleChildScrollView(child: RegionOfflineEmpty(what: 'this node', onRetry: reload));
    final notFound = e is V1Error && e.notFound;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              notFound
                  ? (widget.baseUrl == hubUrlOf(context) ? 'No observer has heard this node yet.' : 'This node is not in this region. It may belong to another region or has not been heard here.')
                  : (e is V1Error ? e.message : 'The node did not load.'),
              key: const Key('node-error'), textAlign: TextAlign.center),
          const SizedBox(height: Gap.m),
          if (!notFound) FilledButton(key: const Key('node-retry'), onPressed: reload, child: const Text('Try again')),
          if (notFound) FilledButton(key: const Key('node-error-back'), onPressed: () => Navigator.of(context).maybePop(), child: const Text('Go back')),
        ]),
      ),
    );
  }
}

/// The page as it came, and again with its facts once the server has them all: a slow read leaves figures out of the first answer.
class _FactsAgain extends StatefulWidget {
  final NodePage page;
  final String baseUrl;
  final Widget Function(NodePage page) builder;
  const _FactsAgain({required this.page, required this.baseUrl, required this.builder});
  @override
  State<_FactsAgain> createState() => _FactsAgainState();
}

class _FactsAgainState extends State<_FactsAgain> {
  late NodePage _page = widget.page;
  FactsRead? _read;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(_FactsAgain old) {
    super.didUpdateWidget(old);
    if (identical(old.page, widget.page)) return;
    _read?.cancel();
    // read again while open: the figures that are there stay until the new ones are whole
    final was = old.page.detail.key == widget.page.detail.key && _page.factsWhole ? _page.facts : null;
    _page = widget.page.factsWhole || was == null ? widget.page : widget.page.withFacts(was);
    _ask();
  }

  void _ask() {
    final p = widget.page;
    if (p.factsWhole || p.offlineAsOf != null || !const {'repeater', 'room'}.contains(p.detail.role)) return;
    _read = FactsRead(nodesApiFactory(widget.baseUrl), p.detail.key, (f) => setState(() => _page = _page.withFacts(f)), first: false);
  }

  @override
  void dispose() {
    _read?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_page);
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

  /// The page's refresh line.
  final Widget? updated;
  const NodePageBody({super.key, required this.page, required this.baseUrl, required this.regionSlug, this.mapTiles = true, this.updated});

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
    final relay = d.role == 'repeater' || d.role == 'room';
    final links = nodeLinks(context, page, regionSlug: regionSlug);
    final body = relay ? _relay(context, d, ref, links) : _other(context, d, ref, links, hidden);
    return ListView(
      key: const Key('node-page'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl),
      children: [
        if (page.offlineAsOf != null) RegionOfflineAsOf(asOf: page.offlineAsOf!) else ?updated,
        _identity(context, d, hidden, relay: relay),
        ...body,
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
      ],
    );
  }

  /// A repeater or room server (Andy 12-26): the owner's five facts first, then the figures behind them, then one closed row each for the rest.
  List<Widget> _relay(BuildContext context, NodeDetail d, NodeRef ref, List<NodeLink> links) {
    final f = (page.facts ?? const RepeaterFacts()).withPage(page);
    final line = page.activity?.timeline ?? const <(DateTime, int, int?)>[];
    final relays = line.any((r) => r.$3 != null);
    final regionBase = _regionBase(f);
    final paths = pathsThroughCount(page.paths ?? const <NodePathRow>[], d.key, matchedPaths: page.matchedPaths);
    return [
      RepeaterFactTiles(
        facts: f,
        units: AppScope.unitsOf(context),
        mine: AppScope.maybeOf(context)?.claims.active.any((c) => c.pubkey.toLowerCase() == d.key.toLowerCase()) ?? false,
        batterySeries: page.battery?.series ?? const [],
        days: f.days.isNotEmpty ? [for (final x in f.days) x.relayed] : const [],
      ),
      NodeActionBar(node: ref, first: NodeActionId.admin),
      // App 1.0: the owner's block (alert for this one) on a repeater they claimed or starred.
      MyRepeaterOwnerCard(nodeKey: d.key, name: d.label, role: d.role),
      RepeaterMaps(page: page, baseUrl: baseUrl, regionSlug: regionSlug, tiles: mapTiles ? null : false, showPaths: false),
      if (line.isNotEmpty) HeardHours(line, facts: f.days),
      if (relays && !f.trafficShared) ...[
        TrafficBars(line),
        if (regionBase != null) CarriesSection(activity: page.activity!, baseUrl: regionBase),
        ShareByDay(f),
      ],
      const SizedBox(height: Gap.s),
      if (d.batteryMv != null || !(page.battery?.isEmpty ?? true)) _battery(context, d, page.battery, f),
      if (links.isNotEmpty || (page.reach?.directObservers.isNotEmpty ?? false)) _neighbours(context, links),
      if (page.heardBy != null && page.heardBy!.isNotEmpty) _heardBy(context, page),
      if (page.paths != null)
        NodeSection(id: 'paths', title: paths == 0 ? 'Paths through' : 'Paths through (${groupInt(paths)})', collapsible: true, summary: 'The ways packets took through it, on a map', children: [
        RepeaterMaps(page: page, baseUrl: baseUrl, regionSlug: regionSlug, tiles: mapTiles ? null : false, showNeighbours: false, pathsTitle: false),
      ]),
      if (page.activity != null) ..._activity(context, page.activity!, timeline: !relays, types: false),
      if (d.recentAdverts.isNotEmpty) _adverts(context, d),
      _about(context, d, facts: f),
      _WithYourRadio(node: ref),
    ];
  }

  /// The host that answers for the region the repeater is in; null when nothing says which.
  String? _regionBase(RepeaterFacts f) {
    final slug = f.regionSlug;
    if (slug == null) return regionSlug == 'hub' ? null : baseUrl;
    return slug == regionSlugOfBase(baseUrl) ? baseUrl : 'https://$slug.$networkApexHost';
  }

  /// A companion, a sensor, or a node whose role is not known.
  List<Widget> _other(BuildContext context, NodeDetail d, NodeRef ref, List<NodeLink> links, bool hidden) => [
        if (MapPreview.presetOf('node') != null && !hidden && d.position != null)
          Padding(
            key: const Key('node-map'),
            padding: const EdgeInsets.only(top: Gap.s),
            child: StillPlaceMap(page: 'node', role: d.role, name: d.label, lat: d.position!.lat, lon: d.position!.lon, tiles: mapTiles ? null : false, nodeKey: d.key, repeaters: stillRepeatersOf(context, regionSlug: regionSlug)),
          ),
        const SizedBox(height: Gap.s),
        NodeActionBar(node: ref),
        NodeKeyRow(d.key),
        if (d.health != null) _heard(context, d),
        if (page.activity != null) ..._activity(context, page.activity!),
        if (page.heardBy != null && page.heardBy!.isNotEmpty) _heardBy(context, page),
        if (links.isNotEmpty || (page.reach?.directObservers.isNotEmpty ?? false)) _neighbours(context, links),
        if (d.batteryMv != null || !(page.battery?.isEmpty ?? true)) _battery(context, d, page.battery, null),
        if (page.clock != null || (d.clockSeverity != null && d.clockSeverity != 'no_clock')) _clock(context, d, page.clock),
        if (d.radio != null) _radio(context, d.radio!),
        if (d.recentAdverts.isNotEmpty) _adverts(context, d),
        _about(context, d),
      ];

  Widget _identity(BuildContext context, NodeDetail d, bool hidden, {required bool relay}) {
    final t = Theme.of(context);
    final status = d.health?.status;
    final heard = d.lastHeardAt ?? d.health?.lastHeardAt;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: Gap.xs),
      // The whole name (the app bar cuts a long one short).
      Semantics(header: true, child: Text(nameToWrap(context, d.label), key: const Key('node-name'), maxLines: 3, overflow: TextOverflow.ellipsis, style: t.textTheme.headlineSmall)),
      const SizedBox(height: Gap.xs),
      Row(children: [
        if (status != null) ...[StatusDot(status, size: 12), const SizedBox(width: Gap.s)],
        Expanded(child: Text([nodeRoleLabel(d.role), if (status != null) nodeStatusLabel(status, label: d.health?.statusLabel)].join(' · '), style: t.textTheme.titleMedium)),
      ]),
      if (!relay) Text(heard == null ? 'Not heard yet' : 'Last heard ${relativeTime(heard)}',
          key: const Key('node-heard'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      if (d.aka.isNotEmpty) Text('Also seen as ${d.aka.join(', ')}', style: t.textTheme.bodySmall),
      if (!relay) ...[const SizedBox(height: Gap.xs), KvRow('Position', _positionText(d, hidden), valueKey: const Key('node-position'))],
    ]);
  }

  static String _positionText(NodeDetail d, bool hidden) {
    final pos = d.position;
    return hidden
        ? 'Position hidden by the owner'
        : pos != null
            ? '${pos.lat.toStringAsFixed(4)}, ${pos.lon.toStringAsFixed(4)}${pos.precision.startsWith('rounded') ? ' (rounded)' : ''}'
            : switch (d.positionReason) {
                'hidden_by_owner' => 'Position hidden by the owner',
                'off_map' => offMapLine(d.offMap),
                'invalid' => 'The position in its advert is not valid',
                _ => 'No advert with a position yet',
              };
  }

  /// The rarely needed identity facts, closed by default: the short IDs packets carry, first seen, last advert, claim,
  /// and how many relays share its short ID.
  Widget _about(BuildContext context, NodeDetail d, {RepeaterFacts? facts}) {
    final col = d.hashSize == null ? null : d.collisions[(d.hashSize ?? 1).toString()];
    // The ID this node uses on air: its own size when known, else the one-byte one.
    final shortId = d.prefixes['${d.hashSize ?? 1}'] ?? d.prefixes['1'] ?? d.prefix;
    final what = switch (d.role) { 'repeater' => 'repeater', 'room' => 'room server', _ => 'node' };
    final h = d.health, skew = facts?.clockSkewS;
    return NodeSection(id: 'hash', title: 'More about this $what', collapsible: true, summary: facts == null ? 'Short ID, first seen, last advert' : 'Short ID, regions, clock, position, key', children: [
      if (facts != null) ...[
        NodeKeyRow(d.key),
        KvRow('Position', _positionText(d, d.label.contains('\u{1F6AB}')), valueKey: const Key('node-position')),
        // The region scopes it carries, from the anonymous regions request drivers' apps send (server answer, no airtime here).
        if (d.role == 'repeater' && d.key.length == 64) RepeaterRegionsLine(repeaterKey: d.key),
        if (skew != null) KvRow('Clock', clockText(skew), valueKey: const Key('node-clock')) else if (page.clock?.severity == 'no_clock') const KvRow('Clock', 'Not set', valueKey: Key('node-clock')),
        if (h?.avgSnr != null) KvRow('Average SNR', snrText(h!.avgSnr)),
        if (h?.avgHops != null) KvRow('Average hops', h!.avgHops!.toStringAsFixed(1)),
      ],
      KvRow('Short ID in packets', [d.prefixes['1'] ?? d.prefix, ?d.prefixes['2'], ?d.prefixes['3']].join(' · ')),
      if (shortId.isNotEmpty)
        PageLink(
          id: 'node-shares-id',
          label: 'See who shares this ID',
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/tools/prefix'), builder: (_) => PrefixToolScreen(baseUrl: baseUrl, regionSlug: regionSlug, initialPrefix: shortId))),
        ),
      if (d.hashSize != null)
        KvRow('Short ID size', '${d.hashSize} byte${d.hashSize == 1 ? '' : 's'}${d.hashInconsistent ? ' (changes between packets)' : ''}'),
      if (col != null) KvRow('Shares its Short ID with', col == 0 ? 'no other relay' : '$col other relay${col == 1 ? '' : 's'}'),
      if (d.firstSeen != null) KvRow('First seen', relativeTime(d.firstSeen)),
      if (d.lastAdvertAt != null) KvRow('Last advert', relativeTime(d.lastAdvertAt)),
      if (d.claimed == true) const KvRow('Claimed', 'Claimed by its owner'),
      if (facts != null && d.radio != null) ..._radioRows(d.radio!),
    ]);
  }

  Widget _heard(BuildContext context, NodeDetail d) {
    final h = d.health!;
    final how = switch (h.lastHeardHow) {
      'own_packet' => 'its own packet',
      'relay_unique_prefix' => 'a packet it relayed',
      'relay_likely' => 'a packet it likely relayed',
      _ => null,
    };
    return NodeSection(id: 'heard', title: 'When it is heard', children: [
      if (how != null) KvRow('Heard through', how),
      if (h.offlineAfterH != null) KvRow('Silent after', '${h.offlineAfterH!.round()} h${h.thresholdKind == 'adaptive' ? ' (learned from this node)' : ''}'),
      if (h.packetsToday != null) KvRow('Packets today', groupInt(h.packetsToday!)),
      if (h.relayed1h != null) KvRow('Relayed last hour', groupInt(h.relayed1h!)),
      if (h.relayed24h != null) KvRow('Relayed in 24 h', groupInt(h.relayed24h!)),
      if (h.avgSnr != null) KvRow('Average SNR', snrText(h.avgSnr)),
      if (h.avgHops != null) KvRow('Average hops', h.avgHops!.toStringAsFixed(1)),
      if (h.heard24h != null) KvRow('Heard (24 h)', shareText(h.heard24h!)),
      if (h.heard7d != null) KvRow('Heard (7 d)', shareText(h.heard7d!), valueKey: const Key('node-heard-7d')),
      if (h.heard30d != null) KvRow('Heard (30 d)', shareText(h.heard30d!)),
      if (h.heard7d != null || h.heard24h != null || h.heard30d != null)
        Text('Heard = the share of busy hours in which someone heard this node.', style: Theme.of(context).textTheme.bodySmall),
    ]);
  }

  /// An hour of the activity chart, in the zone the app is showing ("Nov 10, 6:00 PM").
  String _hour(DateTime t) => shortDateTime(t);

  static String _packets(int n) => '${groupInt(n)} ${n == 1 ? 'packet' : 'packets'}';

  List<Widget> _activity(BuildContext context, NodeActivity a, {bool timeline = true, bool types = true}) {
    final pal = chartPalette(context);
    final out = <Widget>[];
    if (timeline && a.timeline.isNotEmpty) {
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
    if (types && a.types.isNotEmpty) {
      final sorted = a.types.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
      out.add(NodeSection(id: 'types', title: 'Packet types', collapsible: true, summary: 'Mostly ${packetTypeLabel(sorted.first.key)} · ${_packets(sorted.fold<int>(0, (n, e) => n + e.value))}', children: [
        for (final e in sorted) KvRow(packetTypeLabel(e.key), groupInt(e.value)),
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
    return NodeSection(id: 'heard-by', title: 'Heard by (${p.heardBy!.length})', collapsible: true, summary: 'Observers that heard it · ${p.heardBy!.where((h) => h.direct).length} directly · tap one to open it', children: [
      NodeMoreList(id: 'heard-by', children: [
      for (final h in p.heardBy!)
        AppListTile(
          key: Key('heard-by-${h.observer.id}'),
          contentPadding: EdgeInsets.zero,
          title: Text(readableName(h.observer.name), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          subtitle: Text([
            ?h.observer.region?.name,
            observerKindLabel(h.observer.kind),
            h.direct ? 'heard directly' : 'heard through relays',
            '${groupInt(h.packets)} ${h.packets == 1 ? 'packet' : 'packets'}',
            if (h.avgSnr != null) 'average ${snrText(h.avgSnr)}',
            if (h.bestSnr != null) 'best ${snrText(h.bestSnr)}',
            if (h.lastAt != null) 'last ${relativeTime(h.lastAt)}',
          ].join(' · ')),
          onTap: () {
            final at = homeOf(h.observer.region, baseUrl: baseUrl, regionSlug: regionSlug);
            openNetworkObserver(context, baseUrl: at.baseUrl, regionSlug: at.regionSlug, observerId: h.observer.id);
          },
        ),
      ]),
      if (p.relayOnlyObservers != null && p.relayOnlyObservers! > 0)
        Text('${p.relayOnlyObservers} more observers heard it only as a relay.', style: t.textTheme.bodySmall),
    ]);
  }

  Widget _neighbours(BuildContext context, List<NodeLink> links) {
    // The list holds as many as the page's own number says; the others stand under a line of their own.
    final known = page.neighbours != null;
    bool seen(NodeLink l) => !known || (l.row != null && seenLately(l.row!));
    final now = [for (final l in links) if (seen(l)) l], before = [for (final l in links) if (!seen(l)) l];
    Widget tile(NodeLink l) => AppListTile(
          key: Key('neighbour-${l.onMap.key ?? l.row?.prefix}'),
          contentPadding: EdgeInsets.zero,
          title: Text(l.onMap.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text([
            ?l.region?.name,
            if (l.row?.avgSnr != null) snrText(l.row!.avgSnr),
            if (l.row?.distanceKm ?? l.reach?.distanceKm case final km?) distanceText(context, km),
            if (l.reach != null) l.reach!.bidirectional ? 'both ways' : 'one way',
            if (l.row?.count case final n?) '${groupInt(n)} ${n == 1 ? 'packet' : 'packets'}',
          ].join(' · ')),
          trailing: l.row == null ? null : HopConfidenceBadge(hopConfidenceOf(l.row!.confidence)),
          onTap: l.onMap.key == null
              ? null
              : () {
                  final at = homeOf(l.region, baseUrl: baseUrl, regionSlug: regionSlug);
                  openNetworkNode(context, baseUrl: at.baseUrl, regionSlug: at.regionSlug, nodeKey: l.onMap.key!);
                },
        );
    final t = Theme.of(context);
    return NodeSection(
        id: 'neighbours',
        title: 'Neighbor list (${groupInt(now.length)})',
        collapsible: true,
        summary: now.isEmpty
            ? (before.isEmpty ? 'Observers in direct range' : '${groupInt(before.length)} not seen lately')
            : '${now.take(3).map((l) => l.onMap.name).join(', ')}${now.length > 3 ? ' and ${groupInt(now.length - 3)} more' : ''}',
        children: [
          NodeMoreList(id: 'neighbours', children: [for (final l in now) tile(l)]),
          if (before.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: Gap.m),
              child: Semantics(header: true, child: Text('Not seen lately', key: const Key('node-neighbours-before'), style: t.textTheme.labelLarge)),
            ),
            NodeMoreList(id: 'neighbours-before', children: [for (final l in before) tile(l)]),
          ],
          if (page.reach?.directObservers.isNotEmpty ?? false)
            KvRow('Observers in direct range', page.reach!.directObservers.map((o) => readableName(o.name)).join(', ')),
        ]);
  }

  Widget _clock(BuildContext context, NodeDetail d, NodeClock? c) {
    final skew = c?.skewRecentS ?? c?.skewS ?? d.clockSkewS;
    final drift = c?.driftSPerDay ?? d.clockDriftSPerDay;
    return NodeSection(id: 'clock', title: 'Clock', collapsible: true, summary: skew == null ? 'Not set' : clockText(skew), children: [
      KvRow('Clock', skew == null ? 'Not set' : clockText(skew), valueKey: const Key('node-clock')),
      if (drift != null) KvRow('Drift', driftText(drift)),
      if (c?.bimodal == true) const KvRow('Note', 'It jumps between two times'),
    ]);
  }

  Widget _battery(BuildContext context, NodeDetail d, NodeBattery? b, RepeaterFacts? facts) {
    final mv = b?.latestMv ?? d.batteryMv;
    final pal = chartPalette(context);
    // A repeater's readings carry their own time; an observer's are one per UTC day.
    final read = b?.source == 'telemetry';
    String day(DateTime t) => read ? relativeTime(t) : utcDayLabel(t, label: false);
    final units = AppScope.unitsOf(context);
    final temps = b?.tempSeries ?? const <(DateTime, double)>[];
    String Function(DateTime) axis(DateTime from, DateTime to) => (t) => read && to.difference(from).inDays.abs() < 4 ? timeOfDay(t, showZone: false) : utcDayLabel(t, label: false);
    final temp = b?.latestTempC == null ? null : units.temperature(b!.latestTempC!);
    // The temperature is not always from the same answer as the battery: then it carries its own time.
    final tempApart = temp != null && b?.latestAt != null && b?.latestTempAt != null && b!.latestAt!.difference(b.latestTempAt!).inMinutes.abs() >= 1;
    return NodeSection(id: 'battery', title: temp == null || facts != null ? 'Battery' : 'Battery and temperature', collapsible: true, summary: facts != null && facts.batteryMv != null ? batteryReadText(facts) : [if (mv != null) voltsText(mv), ?temp].join(' · '), children: [
      if (mv != null) KvRow('Battery', voltsText(mv), valueKey: const Key('node-battery')),
      if (b?.latestTempC != null) KvRow('Temperature', tempApart ? '$temp, ${relativeTime(b.latestTempAt)}' : temp!, valueKey: const Key('node-temperature')),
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
            // days alone repeat under the chart while the readings cover less than a few of them
            xFormat: axis(b.series.first.$1, b.series.last.$1),
          ),
        ),
      if (temps.length > 1)
        ChartFrame(
          id: 'node-temperature',
          title: 'Temperature',
          summary: 'From ${units.temperature(temps.first.$2)} to ${units.temperature(temps.last.$2)}. Usually the board itself, which runs warmer than the air.',
          table: ChartTable(head: ['Read', 'Temperature'], rows: [for (final s in temps.reversed) [day(s.$1), units.temperature(s.$2)]]),
          chart: TimeLineChart(
            series: [ChartSeries(name: 'Temperature', points: [for (final s in temps) (s.$1, units.temperatureValue(s.$2))], color: pal[0])],
            yLabel: units.temperatureUnit,
            xFormat: axis(temps.first.$1, temps.last.$1),
          ),
        ),
    ]);
  }

  Widget _radio(BuildContext context, NodeRadio r) => NodeSection(id: 'radio', title: 'Radio', collapsible: true, summary: [?r.model, ?r.preset, if (r.model == null && r.preset == null && r.freqMhz != null) '${trimNumber(r.freqMhz!, 3)} MHz'].join(' · '), children: _radioRows(r));

  static List<Widget> _radioRows(NodeRadio r) => [
        if (r.model != null) KvRow('Model', r.model!),
        if (r.firmware != null) KvRow('Firmware', r.firmware!),
        if (r.preset != null) KvRow('Preset', r.preset!),
        if (r.freqMhz != null) KvRow('Frequency', '${trimNumber(r.freqMhz!, 3)} MHz'),
        if (r.bwKhz != null || r.sf != null)
          KvRow('Settings', [if (r.bwKhz != null) 'BW ${trimNumber(r.bwKhz!, 2)} kHz', if (r.sf != null) 'SF ${r.sf}', if (r.cr != null) 'CR ${r.cr}'].join(' · ')),
        if (r.differsFromNearby) const KvRow('Note', 'Its radio settings differ from nearby nodes'),
      ];

  Widget _adverts(BuildContext context, NodeDetail d) => NodeSection(id: 'adverts', title: 'Recent adverts', collapsible: true, summary: 'Its last ${d.recentAdverts.take(10).length} "I am here" broadcasts · tap one for the packet', children: [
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

/// "With your radio" on a repeater or room page (Round 2 N-U3): the radio tool that answers "what is its battery?",
/// opened for this node ("can I reach it?" is Trace path, among the actions). Shown only while a radio is connected: with none there is nothing to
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
              id: 'node-radio-telemetry',
              label: 'Read its battery',
              detail: 'Asks it for its battery and sensor readings',
              onTap: () => open(TelemetryScreen(contact: ContactRef.fromNode(node)), '/tools/telemetry')),
        ]);
      },
    );
  }
}
